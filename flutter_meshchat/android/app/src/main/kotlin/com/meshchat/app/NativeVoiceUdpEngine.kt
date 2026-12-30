package com.meshchat.app

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioDeviceInfo
import android.media.AudioFocusRequest
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioRecord
import android.media.AudioTrack
import android.media.MediaRecorder
import android.media.audiofx.AcousticEchoCanceler
import android.media.audiofx.NoiseSuppressor
import android.os.Build
import android.os.Process
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.Inet4Address
import java.net.InetAddress
import java.net.InetSocketAddress
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicLong

/**
 * Dedicated zero-lag raw binary UDP voice engine on port 45460.
 *
 * Runs socket TX/RX, a strict 3-frame (60ms) drop-oldest ring buffer, AudioRecord,
 * and AudioTrack on URGENT_AUDIO Kotlin threads—completely bypassing the Flutter UI isolate.
 *
 * Wire format (big-endian 12-byte header + raw 16kHz mono PCM16 LE payload):
 *   Bytes  0..3 : Magic tag 0x4D564331 ("MVC1")
 *   Bytes  4..7 : uint32 monotonic sequence number
 *   Bytes  8..11: uint32 sender timestamp in milliseconds
 *   Bytes 12..651: 640 bytes raw PCM16 LE (20ms @ 16kHz mono), or 0 bytes for keepalive
 */
class NativeVoiceUdpEngine(private val context: Context) {

    companion object {
        const val VOICE_PORT = 45460
        const val HEADER_BYTES = 12
        const val SAMPLE_RATE_DEFAULT = 16000
        const val PCM_FRAME_BYTES = 640 // 20ms @ 16kHz 16-bit mono
        const val PACKET_BYTES = HEADER_BYTES + PCM_FRAME_BYTES // 652 bytes
        const val MAGIC_MVC1 = 0x4D564331 // "MVC1"
        const val MAX_QUEUE_FRAMES = 2 // 40ms hard cap
        private const val TARGET_AFTER_OVERFLOW = 1 // drop oldest down to newest 1 frame
        private const val SOCKET_BUFFER_BYTES = 16 * 1024
        private const val SOCKET_TIMEOUT_MS = 200
        private const val KEEPALIVE_INTERVAL_MS = 500L
        private const val DSCP_EF_TRAFFIC_CLASS = 0xB8
    }

    private class RingSlot {
        var seq: Long = -1L
        var length: Int = 0
        val data = ByteArray(PCM_FRAME_BYTES)
    }

    private val running = AtomicBoolean(false)
    private val muted = AtomicBoolean(false)
    private val paused = AtomicBoolean(false)
    private val speakerOn = AtomicBoolean(true)

    private val packetsSent = AtomicLong(0L)
    private val packetsReceived = AtomicLong(0L)
    private val droppedPackets = AtomicLong(0L)
    private val boundPort = AtomicInteger(VOICE_PORT)

    @Volatile private var targetAddress: InetAddress? = null
    @Volatile private var targetPort: Int = VOICE_PORT
    @Volatile private var sampleRate: Int = SAMPLE_RATE_DEFAULT

    private var socket: DatagramSocket? = null
    private var txThread: Thread? = null
    private var rxThread: Thread? = null
    private var playThread: Thread? = null

    private var audioRecord: AudioRecord? = null
    private var audioTrack: AudioTrack? = null
    private var echoCanceler: AcousticEchoCanceler? = null
    private var noiseSuppressor: NoiseSuppressor? = null

    private var previousAudioMode: Int = AudioManager.MODE_NORMAL
    private var audioFocusRequest: AudioFocusRequest? = null
    private var hasAudioFocus = false

    // Fixed-size, zero-allocation drop-oldest jitter ring buffer (sorted by seq ascending).
    private val queueLock = Object()
    private val queueSlots = Array(MAX_QUEUE_FRAMES) { RingSlot() }
    private var queueCount = 0
    private var lastPlayedSeq = -1L

    fun isActive(): Boolean = running.get()

    fun start(
        targetIp: String?,
        targetPort: Int,
        sampleRate: Int = SAMPLE_RATE_DEFAULT,
        isSpeakerOn: Boolean = true,
        isMuted: Boolean = false,
    ): Int {
        stop()

        this.sampleRate = if (sampleRate in 8000..48000) sampleRate else SAMPLE_RATE_DEFAULT
        this.targetPort = if (targetPort in 1..65535) targetPort else VOICE_PORT
        this.targetAddress = parseIpv4Literal(targetIp)
        this.speakerOn.set(isSpeakerOn)
        this.muted.set(isMuted)
        this.paused.set(false)

        packetsSent.set(0L)
        packetsReceived.set(0L)
        droppedPackets.set(0L)
        synchronized(queueLock) {
            queueCount = 0
            lastPlayedSeq = -1L
            for (slot in queueSlots) {
                slot.seq = -1L
                slot.length = 0
            }
        }

        val udpSocket = openDedicatedSocket() ?: return 0
        socket = udpSocket
        boundPort.set(udpSocket.localPort)

        acquireAudioFocusAndMode()
        setSpeaker(isSpeakerOn)

        running.set(true)

        rxThread = Thread({ runRxLoop(udpSocket) }, "MeshVoiceUdpRx").apply {
            isDaemon = true
            start()
        }
        playThread = Thread({ runPlaybackLoop() }, "MeshVoiceAudioPlay").apply {
            isDaemon = true
            start()
        }
        txThread = Thread({ runTxLoop(udpSocket) }, "MeshVoiceUdpTx").apply {
            isDaemon = true
            start()
        }

        return boundPort.get()
    }

    fun updateEndpoint(targetIp: String?, targetPort: Int) {
        val parsed = parseIpv4Literal(targetIp)
        if (parsed != null) {
            targetAddress = parsed
        }
        if (targetPort in 1..65535) {
            this.targetPort = targetPort
        }
    }

    fun setMuted(isMuted: Boolean) {
        muted.set(isMuted)
    }

    fun setPaused(isPaused: Boolean) {
        paused.set(isPaused)
        if (isPaused) {
            synchronized(queueLock) {
                queueCount = 0
                lastPlayedSeq = -1L
                queueLock.notifyAll()
            }
        }
    }

    @Suppress("DEPRECATION")
    fun setSpeaker(enabled: Boolean) {
        speakerOn.set(enabled)
        val am = context.getSystemService(Context.AUDIO_SERVICE) as? AudioManager ?: return
        runCatching {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                val targetType = if (enabled) {
                    AudioDeviceInfo.TYPE_BUILTIN_SPEAKER
                } else {
                    AudioDeviceInfo.TYPE_BUILTIN_EARPIECE
                }
                val device = am.availableCommunicationDevices.firstOrNull { it.type == targetType }
                if (device != null) {
                    am.setCommunicationDevice(device)
                } else {
                    am.clearCommunicationDevice()
                }
            } else {
                am.isSpeakerphoneOn = enabled
            }
        }
    }

    fun getStats(): Map<String, Any> {
        val qDepth: Int
        synchronized(queueLock) {
            qDepth = queueCount
        }
        return mapOf(
            "port" to boundPort.get(),
            "queueDepth" to qDepth,
            "queueCapacity" to MAX_QUEUE_FRAMES,
            "droppedPackets" to droppedPackets.get(),
            "packetsSent" to packetsSent.get(),
            "packetsReceived" to packetsReceived.get(),
            "active" to running.get(),
        )
    }

    fun stop() {
        val wasRunning = running.getAndSet(false)
        synchronized(queueLock) {
            queueCount = 0
            lastPlayedSeq = -1L
            queueLock.notifyAll()
        }

        runCatching { socket?.close() }
        socket = null

        val tx = txThread
        val rx = rxThread
        val play = playThread
        txThread = null
        rxThread = null
        playThread = null

        if (wasRunning) {
            runCatching { tx?.join(300) }
            runCatching { rx?.join(300) }
            runCatching { play?.join(300) }
        }

        releaseAudioRecord()
        releaseAudioTrack()
        restoreAudioFocusAndMode()
    }

    private fun openDedicatedSocket(): DatagramSocket? {
        val candidates = intArrayOf(VOICE_PORT, 0)
        for (port in candidates) {
            try {
                val s = DatagramSocket(null)
                s.reuseAddress = true
                s.receiveBufferSize = SOCKET_BUFFER_BYTES
                s.sendBufferSize = SOCKET_BUFFER_BYTES
                s.soTimeout = SOCKET_TIMEOUT_MS
                runCatching { s.trafficClass = DSCP_EF_TRAFFIC_CLASS }
                s.bind(InetSocketAddress(port))
                return s
            } catch (_: Exception) {
                // Fall back to ephemeral port if 45460 is temporarily held.
            }
        }
        return null
    }

    private fun runRxLoop(udpSocket: DatagramSocket) {
        Process.setThreadPriority(Process.THREAD_PRIORITY_URGENT_AUDIO)
        val rxBuf = ByteArray(1024)
        val rxPacket = DatagramPacket(rxBuf, rxBuf.size)

        while (running.get() && !udpSocket.isClosed) {
            try {
                rxPacket.length = rxBuf.size
                udpSocket.receive(rxPacket)
                val len = rxPacket.length
                if (len < HEADER_BYTES) continue
                if (readIntBigEndian(rxBuf, 0) != MAGIC_MVC1) continue

                val remoteAddr = rxPacket.address
                val remotePort = rxPacket.port
                if (remoteAddr is Inet4Address && remotePort in 1..65535) {
                    if (targetAddress == null || targetPort != remotePort) {
                        targetAddress = remoteAddr
                        targetPort = remotePort
                    }
                }

                val seq = readUint32BigEndian(rxBuf, 4)
                packetsReceived.incrementAndGet()

                if (len > HEADER_BYTES && !paused.get()) {
                    val pcmLen = (len - HEADER_BYTES).coerceAtMost(PCM_FRAME_BYTES)
                    enqueueFrame(seq, rxBuf, HEADER_BYTES, pcmLen)
                }
            } catch (_: java.net.SocketTimeoutException) {
                // Expected periodic timeout to check running flag.
            } catch (_: Exception) {
                if (!running.get()) break
            }
        }
    }

    private fun enqueueFrame(seq: Long, src: ByteArray, offset: Int, pcmLen: Int) {
        synchronized(queueLock) {
            if (!running.get()) return
            // Drop late / out-of-order / already-played packets.
            if (lastPlayedSeq >= 0L && seq <= lastPlayedSeq) {
                droppedPackets.incrementAndGet()
                return
            }
            // Drop duplicate sequence numbers already waiting in the buffer.
            for (i in 0 until queueCount) {
                if (queueSlots[i].seq == seq) {
                    droppedPackets.incrementAndGet()
                    return
                }
            }
            // Hard drop-oldest cap: when queue reaches 2 frames (40ms),
            // discard oldest frame so only the newest previous + incoming remain (40ms max).
            if (queueCount >= MAX_QUEUE_FRAMES) {
                val dropCount = (queueCount - TARGET_AFTER_OVERFLOW).coerceAtLeast(1).coerceAtMost(queueCount)
                val remaining = queueCount - dropCount
                for (i in 0 until remaining) {
                    val dst = queueSlots[i]
                    val srcSlot = queueSlots[i + dropCount]
                    dst.seq = srcSlot.seq
                    dst.length = srcSlot.length
                    System.arraycopy(srcSlot.data, 0, dst.data, 0, srcSlot.length)
                }
                queueCount = remaining
                droppedPackets.addAndGet(dropCount.toLong())
            }
            // Insert sorted by ascending seq.
            var insertIdx = queueCount
            while (insertIdx > 0 && queueSlots[insertIdx - 1].seq > seq) {
                insertIdx--
            }
            for (i in queueCount downTo insertIdx + 1) {
                val dst = queueSlots[i]
                val prev = queueSlots[i - 1]
                dst.seq = prev.seq
                dst.length = prev.length
                System.arraycopy(prev.data, 0, dst.data, 0, prev.length)
            }
            val slot = queueSlots[insertIdx]
            slot.seq = seq
            slot.length = pcmLen
            System.arraycopy(src, offset, slot.data, 0, pcmLen)
            queueCount++
            queueLock.notifyAll()
        }
    }

    private fun runPlaybackLoop() {
        Process.setThreadPriority(Process.THREAD_PRIORITY_URGENT_AUDIO)
        val track = createLowLatencyAudioTrack(sampleRate) ?: return
        audioTrack = track
        runCatching { track.play() }

        val playBuf = ByteArray(PCM_FRAME_BYTES)

        while (running.get()) {
            var frameLen = 0
            synchronized(queueLock) {
                if (queueCount == 0 && running.get()) {
                    try {
                        queueLock.wait(50L)
                    } catch (_: InterruptedException) {
                        return
                    }
                }
                if (!running.get()) return
                if (paused.get()) {
                    queueCount = 0
                    continue
                }
                if (queueCount > 0) {
                    val head = queueSlots[0]
                    frameLen = head.length
                    System.arraycopy(head.data, 0, playBuf, 0, frameLen)
                    lastPlayedSeq = head.seq
                    // Shift remaining slots left.
                    val remaining = queueCount - 1
                    for (i in 0 until remaining) {
                        val dst = queueSlots[i]
                        val next = queueSlots[i + 1]
                        dst.seq = next.seq
                        dst.length = next.length
                        System.arraycopy(next.data, 0, dst.data, 0, next.length)
                    }
                    queueCount = remaining
                }
            }

            if (frameLen > 0) {
                try {
                    track.write(playBuf, 0, frameLen, AudioTrack.WRITE_BLOCKING)
                } catch (_: Exception) {
                    if (!running.get()) break
                }
            }
        }
    }

    private fun runTxLoop(udpSocket: DatagramSocket) {
        Process.setThreadPriority(Process.THREAD_PRIORITY_URGENT_AUDIO)

        val record = createVoiceAudioRecord(sampleRate)
        audioRecord = record
        attachVoiceEffects(record)

        val txBuf = ByteArray(PACKET_BYTES)
        val keepaliveBuf = ByteArray(HEADER_BYTES)
        var seq = 0L
        var lastKeepaliveMs = 0L

        if (record == null) {
            // Even if mic init failed, keep sending keepalives so peer audio can arrive.
            while (running.get() && !udpSocket.isClosed) {
                val nowMs = System.currentTimeMillis()
                if (nowMs - lastKeepaliveMs >= KEEPALIVE_INTERVAL_MS && packetsReceived.get() == 0L) {
                    sendKeepalive(udpSocket, keepaliveBuf, nowMs)
                    lastKeepaliveMs = nowMs
                }
                try {
                    Thread.sleep(100L)
                } catch (_: InterruptedException) {
                    break
                }
            }
            return
        }

        runCatching { record.startRecording() }
        // Fire immediate keepalive so NAT/endpoint binds right away.
        sendKeepalive(udpSocket, keepaliveBuf, System.currentTimeMillis())
        lastKeepaliveMs = System.currentTimeMillis()

        while (running.get() && !udpSocket.isClosed) {
            val nowMs = System.currentTimeMillis()
            if (packetsReceived.get() == 0L && nowMs - lastKeepaliveMs >= KEEPALIVE_INTERVAL_MS) {
                sendKeepalive(udpSocket, keepaliveBuf, nowMs)
                lastKeepaliveMs = nowMs
            }

            var filled = 0
            while (filled < PCM_FRAME_BYTES && running.get()) {
                val read = record.read(
                    txBuf,
                    HEADER_BYTES + filled,
                    PCM_FRAME_BYTES - filled,
                    AudioRecord.READ_BLOCKING,
                )
                if (read > 0) {
                    filled += read
                } else {
                    break
                }
            }
            if (!running.get() || filled < PCM_FRAME_BYTES) continue
            if (paused.get()) continue

            val dst = targetAddress ?: continue
            val dstPort = targetPort
            if (dstPort !in 1..65535) continue

            if (muted.get()) {
                java.util.Arrays.fill(txBuf, HEADER_BYTES, PACKET_BYTES, 0.toByte())
            }

            val tsMs = System.currentTimeMillis()
            writeIntBigEndian(txBuf, 0, MAGIC_MVC1)
            writeIntBigEndian(txBuf, 4, (seq and 0xFFFFFFFFL).toInt())
            writeIntBigEndian(txBuf, 8, (tsMs and 0xFFFFFFFFL).toInt())
            seq++

            try {
                val pkt = DatagramPacket(txBuf, PACKET_BYTES, dst, dstPort)
                udpSocket.send(pkt)
                packetsSent.incrementAndGet()
            } catch (_: Exception) {
                if (!running.get()) break
            }
        }
    }

    private fun sendKeepalive(udpSocket: DatagramSocket, buf: ByteArray, nowMs: Long) {
        val dst = targetAddress ?: return
        val dstPort = targetPort
        if (dstPort !in 1..65535) return
        writeIntBigEndian(buf, 0, MAGIC_MVC1)
        writeIntBigEndian(buf, 4, 0)
        writeIntBigEndian(buf, 8, (nowMs and 0xFFFFFFFFL).toInt())
        runCatching {
            udpSocket.send(DatagramPacket(buf, HEADER_BYTES, dst, dstPort))
        }
    }

    private fun createVoiceAudioRecord(rate: Int): AudioRecord? {
        val minBuf = AudioRecord.getMinBufferSize(
            rate,
            AudioFormat.CHANNEL_IN_MONO,
            AudioFormat.ENCODING_PCM_16BIT,
        )
        if (minBuf <= 0) return null
        val bufSize = minBuf.coerceAtLeast(PCM_FRAME_BYTES)
        val sources = intArrayOf(
            MediaRecorder.AudioSource.VOICE_COMMUNICATION,
            MediaRecorder.AudioSource.MIC,
        )
        for (src in sources) {
            try {
                val rec = AudioRecord(
                    src,
                    rate,
                    AudioFormat.CHANNEL_IN_MONO,
                    AudioFormat.ENCODING_PCM_16BIT,
                    bufSize,
                )
                if (rec.state == AudioRecord.STATE_INITIALIZED) {
                    return rec
                }
                rec.release()
            } catch (_: SecurityException) {
                return null
            } catch (_: Exception) {
                // Try fallback source.
            }
        }
        return null
    }

    private fun attachVoiceEffects(record: AudioRecord?) {
        if (record == null) return
        val sessionId = record.audioSessionId
        if (sessionId == AudioManager.ERROR) return
        runCatching {
            if (AcousticEchoCanceler.isAvailable()) {
                echoCanceler = AcousticEchoCanceler.create(sessionId)?.apply { enabled = true }
            }
        }
        runCatching {
            if (NoiseSuppressor.isAvailable()) {
                noiseSuppressor = NoiseSuppressor.create(sessionId)?.apply { enabled = true }
            }
        }
    }

    private fun createLowLatencyAudioTrack(rate: Int): AudioTrack? {
        val minBuf = AudioTrack.getMinBufferSize(
            rate,
            AudioFormat.CHANNEL_OUT_MONO,
            AudioFormat.ENCODING_PCM_16BIT,
        )
        if (minBuf <= 0) return null
        val bufSize = minBuf.coerceAtLeast(PCM_FRAME_BYTES * 2)
        val attrs = AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_VOICE_COMMUNICATION)
            .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
            .build()
        val format = AudioFormat.Builder()
            .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
            .setSampleRate(rate)
            .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
            .build()
        return try {
            val builder = AudioTrack.Builder()
                .setAudioAttributes(attrs)
                .setAudioFormat(format)
                .setBufferSizeInBytes(bufSize)
                .setTransferMode(AudioTrack.MODE_STREAM)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                builder.setPerformanceMode(AudioTrack.PERFORMANCE_MODE_LOW_LATENCY)
            }
            val track = builder.build()
            if (track.state == AudioTrack.STATE_INITIALIZED) track else {
                track.release()
                null
            }
        } catch (_: Exception) {
            null
        }
    }

    private fun releaseAudioRecord() {
        runCatching { echoCanceler?.release() }
        echoCanceler = null
        runCatching { noiseSuppressor?.release() }
        noiseSuppressor = null
        runCatching { audioRecord?.stop() }
        runCatching { audioRecord?.release() }
        audioRecord = null
    }

    private fun releaseAudioTrack() {
        runCatching { audioTrack?.pause() }
        runCatching { audioTrack?.flush() }
        runCatching { audioTrack?.stop() }
        runCatching { audioTrack?.release() }
        audioTrack = null
    }

    @Suppress("DEPRECATION")
    private fun acquireAudioFocusAndMode() {
        val am = context.getSystemService(Context.AUDIO_SERVICE) as? AudioManager ?: return
        previousAudioMode = am.mode
        runCatching {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val req = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT)
                    .setAudioAttributes(
                        AudioAttributes.Builder()
                            .setUsage(AudioAttributes.USAGE_VOICE_COMMUNICATION)
                            .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                            .build()
                    )
                    .setAcceptsDelayedFocusGain(false)
                    .setOnAudioFocusChangeListener { }
                    .build()
                audioFocusRequest = req
                hasAudioFocus = am.requestAudioFocus(req) == AudioManager.AUDIOFOCUS_REQUEST_GRANTED
            } else {
                hasAudioFocus = am.requestAudioFocus(
                    null,
                    AudioManager.STREAM_VOICE_CALL,
                    AudioManager.AUDIOFOCUS_GAIN_TRANSIENT,
                ) == AudioManager.AUDIOFOCUS_REQUEST_GRANTED
            }
            am.mode = AudioManager.MODE_IN_COMMUNICATION
        }
    }

    @Suppress("DEPRECATION")
    private fun restoreAudioFocusAndMode() {
        val am = context.getSystemService(Context.AUDIO_SERVICE) as? AudioManager ?: return
        runCatching {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                am.clearCommunicationDevice()
            } else {
                am.isSpeakerphoneOn = false
            }
            am.mode = previousAudioMode
            if (hasAudioFocus) {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    audioFocusRequest?.let { am.abandonAudioFocusRequest(it) }
                } else {
                    am.abandonAudioFocus(null)
                }
            }
        }
        audioFocusRequest = null
        hasAudioFocus = false
    }

    private fun parseIpv4Literal(raw: String?): InetAddress? {
        if (raw.isNullOrBlank()) return null
        val trimmed = raw.trim()
        val parts = trimmed.split('.')
        if (parts.size != 4) return null
        val bytes = ByteArray(4)
        for (i in 0 until 4) {
            val v = parts[i].toIntOrNull() ?: return null
            if (v !in 0..255) return null
            bytes[i] = v.toByte()
        }
        if (bytes[0].toInt() == 0 && bytes[1].toInt() == 0 &&
            bytes[2].toInt() == 0 && bytes[3].toInt() == 0
        ) {
            return null
        }
        return runCatching { InetAddress.getByAddress(bytes) }.getOrNull()
    }

    private fun writeIntBigEndian(buf: ByteArray, offset: Int, value: Int) {
        buf[offset] = ((value ushr 24) and 0xFF).toByte()
        buf[offset + 1] = ((value ushr 16) and 0xFF).toByte()
        buf[offset + 2] = ((value ushr 8) and 0xFF).toByte()
        buf[offset + 3] = (value and 0xFF).toByte()
    }

    private fun readIntBigEndian(buf: ByteArray, offset: Int): Int {
        return ((buf[offset].toInt() and 0xFF) shl 24) or
            ((buf[offset + 1].toInt() and 0xFF) shl 16) or
            ((buf[offset + 2].toInt() and 0xFF) shl 8) or
            (buf[offset + 3].toInt() and 0xFF)
    }

    private fun readUint32BigEndian(buf: ByteArray, offset: Int): Long {
        return readIntBigEndian(buf, offset).toLong() and 0xFFFFFFFFL
    }
}
