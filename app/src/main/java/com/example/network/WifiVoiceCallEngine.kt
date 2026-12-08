package com.example.network

import android.annotation.SuppressLint
import android.content.Context
import android.media.AudioAttributes
import android.media.AudioDeviceInfo
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioRecord
import android.media.AudioTrack
import android.media.MediaRecorder
import android.os.Build
import android.util.Log
import com.example.permissions.PermissionHelper
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.InetAddress
import java.nio.ByteBuffer

enum class VoiceCallPhase {
    IDLE,
    OUTGOING_RINGING,
    INCOMING_RINGING,
    ACTIVE
}

data class VoiceCallUiState(
    val phase: VoiceCallPhase = VoiceCallPhase.IDLE,
    val callId: String = "",
    val peerUsername: String = "",
    val peerDisplayName: String = "",
    val peerIp: String? = null,
    val peerUdpPort: Int = WifiVoiceCallEngine.DEFAULT_VOICE_UDP_PORT,
    val isMuted: Boolean = false,
    val isSpeakerOn: Boolean = false,
    val durationSeconds: Long = 0L,
    val packetsSent: Long = 0L,
    val packetsReceived: Long = 0L,
    val statusNote: String = ""
)

/**
 * Real-time peer-to-peer Wi-Fi UDP Voice Call engine using AudioRecord + AudioTrack.
 * Streams 16 kHz mono 16-bit PCM in 20ms frames (640 bytes) over local UDP sockets.
 */
class WifiVoiceCallEngine(context: Context) {

    private val appContext = context.applicationContext
    private val audioManager = appContext.getSystemService(Context.AUDIO_SERVICE) as AudioManager
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    private val _callState = MutableStateFlow(VoiceCallUiState())
    val callState: StateFlow<VoiceCallUiState> = _callState.asStateFlow()

    @Volatile
    private var udpSocket: DatagramSocket? = null
    private var sendJob: Job? = null
    private var receiveJob: Job? = null
    private var timerJob: Job? = null

    fun ensureSocketBound(): Int {
        val existing = udpSocket
        if (existing != null && !existing.isClosed) {
            return existing.localPort
        }
        val bound = runCatching { DatagramSocket(DEFAULT_VOICE_UDP_PORT) }
            .getOrElse { DatagramSocket(0) }
        udpSocket = bound
        return bound.localPort
    }

    fun setOutgoingRinging(
        callId: String,
        peerUsername: String,
        peerDisplayName: String,
        peerIp: String?
    ) {
        _callState.value = VoiceCallUiState(
            phase = VoiceCallPhase.OUTGOING_RINGING,
            callId = callId,
            peerUsername = peerUsername,
            peerDisplayName = peerDisplayName,
            peerIp = peerIp,
            statusNote = "Calling @$peerUsername over Wi-Fi…"
        )
    }

    fun setIncomingRinging(
        callId: String,
        peerUsername: String,
        peerDisplayName: String,
        peerIp: String?,
        peerUdpPort: Int
    ) {
        if (_callState.value.phase != VoiceCallPhase.IDLE) return
        _callState.value = VoiceCallUiState(
            phase = VoiceCallPhase.INCOMING_RINGING,
            callId = callId,
            peerUsername = peerUsername,
            peerDisplayName = peerDisplayName,
            peerIp = peerIp,
            peerUdpPort = if (peerUdpPort > 0) peerUdpPort else DEFAULT_VOICE_UDP_PORT,
            statusNote = "Incoming Wi-Fi Voice Call"
        )
    }

    fun startActiveCall(remoteIp: String?, remotePort: Int) {
        val current = _callState.value
        val resolvedIp = remoteIp ?: current.peerIp
        val resolvedPort = if (remotePort > 0) remotePort else current.peerUdpPort

        _callState.value = current.copy(
            phase = VoiceCallPhase.ACTIVE,
            peerIp = resolvedIp,
            peerUdpPort = resolvedPort,
            durationSeconds = 0L,
            packetsSent = 0L,
            packetsReceived = 0L,
            statusNote = if (resolvedIp != null) "Connected ($resolvedIp)" else "Connected (Awaiting UDP peer IP)"
        )

        configureAudioRoute(speakerOn = current.isSpeakerOn)
        val socket = runCatching {
            val existing = udpSocket
            if (existing != null && !existing.isClosed) existing else DatagramSocket(DEFAULT_VOICE_UDP_PORT)
        }.getOrElse {
            DatagramSocket(0)
        }
        udpSocket = socket

        startTimer()
        startUdpReceiver(socket)
        if (resolvedIp != null) {
            startUdpSender(socket, resolvedIp, resolvedPort)
        }
    }

    fun toggleMute() {
        val next = !_callState.value.isMuted
        _callState.value = _callState.value.copy(isMuted = next)
    }

    fun toggleSpeaker() {
        val next = !_callState.value.isSpeakerOn
        _callState.value = _callState.value.copy(isSpeakerOn = next)
        configureAudioRoute(next)
    }

    fun endCall(reason: String = "") {
        sendJob?.cancel()
        receiveJob?.cancel()
        timerJob?.cancel()
        sendJob = null
        receiveJob = null
        timerJob = null

        runCatching { udpSocket?.close() }
        udpSocket = null
        resetAudioRoute()

        _callState.value = VoiceCallUiState(statusNote = reason)
    }

    private fun startTimer() {
        timerJob?.cancel()
        timerJob = scope.launch {
            while (isActive && _callState.value.phase == VoiceCallPhase.ACTIVE) {
                delay(1_000L)
                _callState.value = _callState.value.copy(
                    durationSeconds = _callState.value.durationSeconds + 1L
                )
            }
        }
    }

    @SuppressLint("MissingPermission")
    private fun startUdpSender(socket: DatagramSocket, remoteIp: String, remotePort: Int) {
        sendJob?.cancel()
        if (!PermissionHelper.hasRecordAudioPermission(appContext)) {
            _callState.value = _callState.value.copy(
                statusNote = "Microphone permission needed to transmit audio"
            )
            return
        }

        sendJob = scope.launch {
            val minBuf = AudioRecord.getMinBufferSize(
                SAMPLE_RATE,
                AudioFormat.CHANNEL_IN_MONO,
                AudioFormat.ENCODING_PCM_16BIT
            ).coerceAtLeast(FRAME_BYTES * 2)

            val recorder = runCatching {
                AudioRecord(
                    MediaRecorder.AudioSource.VOICE_COMMUNICATION,
                    SAMPLE_RATE,
                    AudioFormat.CHANNEL_IN_MONO,
                    AudioFormat.ENCODING_PCM_16BIT,
                    minBuf
                )
            }.getOrNull() ?: return@launch

            if (recorder.state != AudioRecord.STATE_INITIALIZED) {
                recorder.release()
                return@launch
            }

            val pcmBuffer = ByteArray(FRAME_BYTES)
            val packetBuffer = ByteArray(HEADER_BYTES + FRAME_BYTES)
            val targetAddr = runCatching { InetAddress.getByName(remoteIp) }.getOrNull()
            if (targetAddr == null) {
                recorder.release()
                return@launch
            }

            var seq = 0
            runCatching {
                recorder.startRecording()
                while (isActive && _callState.value.phase == VoiceCallPhase.ACTIVE) {
                    val read = recorder.read(pcmBuffer, 0, pcmBuffer.size)
                    if (read > 0) {
                        if (_callState.value.isMuted) {
                            pcmBuffer.fill(0)
                        }
                        val header = ByteBuffer.allocate(HEADER_BYTES)
                            .putInt(VOICE_MAGIC)
                            .putInt(seq++)
                            .array()
                        System.arraycopy(header, 0, packetBuffer, 0, HEADER_BYTES)
                        System.arraycopy(pcmBuffer, 0, packetBuffer, HEADER_BYTES, read)

                        val dgram = DatagramPacket(
                            packetBuffer,
                            HEADER_BYTES + read,
                            targetAddr,
                            remotePort
                        )
                        socket.send(dgram)
                        _callState.value = _callState.value.copy(
                            packetsSent = _callState.value.packetsSent + 1L
                        )
                    }
                }
            }.onFailure {
                Log.w(TAG, "UDP voice sender stopped: ${it.message}")
            }
            runCatching { recorder.stop() }
            recorder.release()
        }
    }

    private fun startUdpReceiver(socket: DatagramSocket) {
        receiveJob?.cancel()
        receiveJob = scope.launch {
            val minBuf = AudioTrack.getMinBufferSize(
                SAMPLE_RATE,
                AudioFormat.CHANNEL_OUT_MONO,
                AudioFormat.ENCODING_PCM_16BIT
            ).coerceAtLeast(FRAME_BYTES * 2)

            val track = runCatching {
                AudioTrack.Builder()
                    .setAudioAttributes(
                        AudioAttributes.Builder()
                            .setUsage(AudioAttributes.USAGE_VOICE_COMMUNICATION)
                            .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                            .build()
                    )
                    .setAudioFormat(
                        AudioFormat.Builder()
                            .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                            .setSampleRate(SAMPLE_RATE)
                            .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                            .build()
                    )
                    .setBufferSizeInBytes(minBuf)
                    .setTransferMode(AudioTrack.MODE_STREAM)
                    .build()
            }.getOrNull() ?: return@launch

            val recvBuf = ByteArray(HEADER_BYTES + FRAME_BYTES * 2)
            runCatching {
                track.play()
                while (isActive && _callState.value.phase == VoiceCallPhase.ACTIVE && !socket.isClosed) {
                    val packet = DatagramPacket(recvBuf, recvBuf.size)
                    socket.receive(packet)
                    if (packet.length > HEADER_BYTES) {
                        val bb = ByteBuffer.wrap(packet.data, 0, HEADER_BYTES)
                        val magic = bb.int
                        if (magic == VOICE_MAGIC) {
                            val audioLen = packet.length - HEADER_BYTES
                            track.write(packet.data, HEADER_BYTES, audioLen)
                            _callState.value = _callState.value.copy(
                                packetsReceived = _callState.value.packetsReceived + 1L
                            )
                            // Late-bind sender IP/port if initially unknown over multi-hop control
                            if (_callState.value.peerIp == null) {
                                val peerAddr = packet.address?.hostAddress
                                if (peerAddr != null) {
                                    _callState.value = _callState.value.copy(
                                        peerIp = peerAddr,
                                        peerUdpPort = packet.port
                                    )
                                    startUdpSender(socket, peerAddr, packet.port)
                                }
                            }
                        }
                    }
                }
            }.onFailure {
                Log.w(TAG, "UDP voice receiver stopped: ${it.message}")
            }
            runCatching { track.stop() }
            track.release()
        }
    }

    private fun configureAudioRoute(speakerOn: Boolean) {
        runCatching {
            audioManager.mode = AudioManager.MODE_IN_COMMUNICATION
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                val targetType = if (speakerOn) {
                    AudioDeviceInfo.TYPE_BUILTIN_SPEAKER
                } else {
                    AudioDeviceInfo.TYPE_BUILTIN_EARPIECE
                }
                val device = audioManager.availableCommunicationDevices
                    .firstOrNull { it.type == targetType }
                if (device != null) {
                    audioManager.setCommunicationDevice(device)
                }
            } else {
                @Suppress("DEPRECATION")
                audioManager.isSpeakerphoneOn = speakerOn
            }
        }
    }

    private fun resetAudioRoute() {
        runCatching {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                audioManager.clearCommunicationDevice()
            } else {
                @Suppress("DEPRECATION")
                audioManager.isSpeakerphoneOn = false
            }
            audioManager.mode = AudioManager.MODE_NORMAL
        }
    }

    companion object {
        private const val TAG = "WifiVoiceCallEngine"
        const val DEFAULT_VOICE_UDP_PORT = 48212
        private const val SAMPLE_RATE = 16_000
        private const val FRAME_BYTES = 640 // 20ms @ 16kHz 16-bit mono
        private const val HEADER_BYTES = 8  // magic (4) + seq (4)
        private const val VOICE_MAGIC = 0x4D435631 // "MCV1"
    }
}
