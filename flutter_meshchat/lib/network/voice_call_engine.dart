import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:flutter/foundation.dart';

import '../models/mesh_models.dart';
import '../services/permission_service.dart';
import 'platform_bridge.dart';

class _TimedVoiceFrame {
  final Uint8List pcm;
  final int receivedAtMs;

  const _TimedVoiceFrame(this.pcm, this.receivedAtMs);
}

class VoiceCallEngine extends ChangeNotifier {
  static const int defaultVoiceUdpPort = 45456;
  static const int legacyVoiceUdpPort = 45457;
  static const List<int> voiceUdpFallbackPorts = [45457, 45462, 45463, 0];
  static const int sampleRate = 16000;
  static const int pcmFrameBytes = 1280; // 40ms @ 16kHz 16-bit mono (25 pkt/s)
  static const int _voiceMagic = 0x4D435631; // "MCV1"
  static const int _videoMagic = 0x4D435632; // "MCV2"
  static const int _headerBytes = 8;
  // 80ms target buffer (2 x 40ms PCM frames), capped at 160ms; drop frames > 250ms old
  static const int _jitterPrebufferFrames = 2;
  static const int _maxJitterFrames = 4;
  static const int _maxFrameAgeMs = 250;

  VoiceCallState _state = const VoiceCallState();
  VoiceCallState get state => _state;
  bool get isAudioUdpActive => _udpSocket != null;

  final ValueNotifier<Uint8List?> localVideoFrame = ValueNotifier<Uint8List?>(null);
  final ValueNotifier<Uint8List?> remoteVideoFrame = ValueNotifier<Uint8List?>(null);

  void Function(
    String targetPeerUsername,
    String callId,
    bool isVideoFrame,
    int seq,
    Uint8List payload,
  )? onSendRoutedMediaFrame;

  bool Function(Uint8List datagram, String targetIp, int targetPort)?
      onSendUdpDatagram;

  void Function(
    String targetPeerUsername,
    String callId,
    int seq,
    Uint8List compressedUlawBytes,
  )? onSendBleAudioFrame;

  RawDatagramSocket? _udpSocket;
  StreamSubscription<RawSocketEvent>? _udpSub;
  StreamSubscription<Uint8List>? _micSub;
  StreamSubscription<Uint8List>? _camSub;
  StreamSubscription<bool>? _gsmCallSub;
  final BytesBuilder _pcmAccumBuf = BytesBuilder(copy: false);
  final BytesBuilder _bleAudioBatchBuf = BytesBuilder(copy: false);
  int _bleBatchStartSeq = 0;
  Timer? _durationTimer;
  Timer? _punchTimer;
  Timer? _toneTimer;
  Timer? _jitterPlayoutTimer;
  final SplayTreeMap<int, _TimedVoiceFrame> _voiceJitterBuffer = SplayTreeMap();
  int? _nextExpectedVoiceSeq;
  bool _jitterPrebuffered = false;
  int _missingSeqWaitTicks = 0;
  int _idlePlayoutTicks = 0;
  bool _tonePlayerActive = false;
  int _toneSampleIdx = 0;
  DateTime? _lastVideoReceivedAt;
  int _seq = 0;
  bool _dirtyCounters = false;
  final Set<String> _handledCallIds = {};

  Future<int> ensureSocketBound() async {
    if (_udpSocket != null) return _udpSocket!.port;
    for (final candidatePort in voiceUdpFallbackPorts) {
      try {
        _udpSocket = await RawDatagramSocket.bind(
          InternetAddress.anyIPv4,
          candidatePort,
          reuseAddress: true,
        );
        break;
      } catch (_) {}
    }
    _attachUdpListener();
    return _udpSocket?.port ?? defaultVoiceUdpPort;
  }

  Future<bool> ensureMicrophonePermission() {
    return PlatformBridge.requestMicrophonePermission();
  }

  Future<bool> ensureVideoPermissions() {
    return PermissionService.requestVideoCallPermissions();
  }

  void setOutgoingRinging({
    required String callId,
    required String peerUsername,
    required String peerDisplayName,
    String peerAvatarBase64 = '',
    required String? peerIp,
    int peerUdpPort = defaultVoiceUdpPort,
    bool isVideoCall = false,
    bool isMultiHopRelay = false,
    int hopCount = 1,
    bool isBleFallback = false,
  }) {
    localVideoFrame.value = null;
    remoteVideoFrame.value = null;
    final resolvedUdpPort =
        peerUdpPort > 0 ? peerUdpPort : defaultVoiceUdpPort;
    final hasWifi = peerIp != null && peerIp.isNotEmpty;
    _state = VoiceCallState(
      phase: VoiceCallPhase.outgoingRinging,
      callId: callId,
      peerUsername: peerUsername,
      peerDisplayName: peerDisplayName,
      peerAvatarBase64: peerAvatarBase64,
      peerIp: peerIp,
      peerUdpPort: resolvedUdpPort,
      isVideoCall: isVideoCall,
      isCameraOn: isVideoCall,
      isFrontCamera: true,
      isMultiHopRelay: isMultiHopRelay,
      hopCount: hopCount < 1 ? 1 : hopCount,
      isBleFallback: isBleFallback && !hasWifi && !isMultiHopRelay,
      statusNote: isVideoCall
          ? (isMultiHopRelay
              ? 'Video calling @$peerUsername via Mesh Relay ($hopCount hops)...'
              : hasWifi
                  ? 'Video calling @$peerUsername over Wi-Fi...'
                  : 'Video calling @$peerUsername via BLE (Wi-Fi Auto-Handoff)...')
          : (isMultiHopRelay
              ? 'Calling @$peerUsername via Mesh Relay ($hopCount hops)...'
              : hasWifi
                  ? 'Calling @$peerUsername over Wi-Fi...'
                  : 'Calling @$peerUsername via BLE...'),
    );
    unawaited(_startRingOrDialTone(isIncoming: false));
    notifyListeners();
  }

  void setIncomingRinging({
    required String callId,
    required String peerUsername,
    required String peerDisplayName,
    String peerAvatarBase64 = '',
    required String? peerIp,
    required int peerUdpPort,
    bool isVideoCall = false,
    bool isMultiHopRelay = false,
    int hopCount = 1,
    bool isBleFallback = false,
  }) {
    if (_state.phase != VoiceCallPhase.idle) return;
    if (callId.isNotEmpty && _handledCallIds.contains(callId)) return;
    if (callId.isNotEmpty) {
      _handledCallIds.add(callId);
      if (_handledCallIds.length > 64) {
        _handledCallIds.remove(_handledCallIds.first);
      }
    }
    localVideoFrame.value = null;
    remoteVideoFrame.value = null;
    final hasWifi = peerIp != null && peerIp.isNotEmpty;
    _state = VoiceCallState(
      phase: VoiceCallPhase.incomingRinging,
      callId: callId,
      peerUsername: peerUsername,
      peerDisplayName: peerDisplayName,
      peerAvatarBase64: peerAvatarBase64,
      peerIp: peerIp,
      peerUdpPort: peerUdpPort > 0 ? peerUdpPort : defaultVoiceUdpPort,
      isVideoCall: isVideoCall,
      isCameraOn: isVideoCall,
      isFrontCamera: true,
      isMultiHopRelay: isMultiHopRelay,
      hopCount: hopCount < 1 ? 1 : hopCount,
      isBleFallback: isBleFallback && !hasWifi && !isMultiHopRelay,
      statusNote: isVideoCall
          ? (isMultiHopRelay
              ? 'Incoming Mesh Video Call ($hopCount Hops)'
              : hasWifi
                  ? 'Incoming Wi-Fi Video Call'
                  : 'Incoming BLE Video Call')
          : (isMultiHopRelay
              ? 'Incoming Mesh Voice Call ($hopCount Hops)'
              : hasWifi
                  ? 'Incoming Wi-Fi Voice Call'
                  : 'Incoming BLE Voice Call'),
    );
    unawaited(_startRingOrDialTone(isIncoming: true));
    notifyListeners();
  }

  Future<void> _startRingOrDialTone({required bool isIncoming}) async {
    await _stopAllTones();
    if (_state.phase == VoiceCallPhase.idle ||
        _state.phase == VoiceCallPhase.active) {
      return;
    }
    if (Platform.isAndroid) {
      if (isIncoming) {
        await PlatformBridge.startIncomingRingtone();
      } else {
        await PlatformBridge.startOutgoingDialTone();
      }
      return;
    }
    if (Platform.isLinux || Platform.isWindows) {
      _toneSampleIdx = 0;
      _tonePlayerActive = true;
      await PlatformBridge.startAudioPlayer(sampleRate: sampleRate);
      if (_state.phase == VoiceCallPhase.idle ||
          _state.phase == VoiceCallPhase.active) {
        await _stopAllTones();
        return;
      }
      const chunkSamples = 320; // 20ms @ 16kHz
      final cycleSamples = isIncoming ? sampleRate * 2 : (sampleRate * 3.5).round();
      final activeSamples = isIncoming ? (sampleRate * 0.9).round() : sampleRate;
      _toneTimer = Timer.periodic(const Duration(milliseconds: 20), (_) {
        final phase = _state.phase;
        if (phase != VoiceCallPhase.incomingRinging &&
            phase != VoiceCallPhase.outgoingRinging) {
          unawaited(_stopAllTones());
          return;
        }
        final buf = ByteData(chunkSamples * 2);
        for (var i = 0; i < chunkSamples; i++) {
          final pos = _toneSampleIdx % cycleSamples;
          var sample = 0;
          if (pos < activeSamples) {
            final t = _toneSampleIdx / sampleRate;
            final env = pos < 400
                ? pos / 400.0
                : (activeSamples - pos < 400
                    ? (activeSamples - pos) / 400.0
                    : 1.0);
            final wave = isIncoming
                ? (math.sin(2.0 * math.pi * 659.25 * t) * 0.45 +
                    math.sin(2.0 * math.pi * 880.0 * t) * 0.35)
                : (math.sin(2.0 * math.pi * 440.0 * t) * 0.25 +
                    math.sin(2.0 * math.pi * 480.0 * t) * 0.25);
            sample = (wave * env * 12000).round().clamp(-32767, 32767);
          }
          buf.setInt16(i * 2, sample, Endian.little);
          _toneSampleIdx++;
        }
        unawaited(PlatformBridge.writeAudioPcm(buf.buffer.asUint8List()));
      });
    }
  }

  Future<void> _stopAllTones() async {
    _toneTimer?.cancel();
    _toneTimer = null;
    if (Platform.isAndroid) {
      await PlatformBridge.stopRingAndDialTones();
    }
    if (_tonePlayerActive && (Platform.isLinux || Platform.isWindows)) {
      _tonePlayerActive = false;
      await PlatformBridge.stopAudioPlayer();
    }
  }

  void upgradeToWifiEndpoint(String ip, {int? udpPort}) {
    if (_state.phase == VoiceCallPhase.idle || ip.isEmpty) return;
    final nextPort = (udpPort != null && udpPort > 0)
        ? udpPort
        : _state.peerUdpPort;
    final ipChanged = _state.peerIp != ip;
    final portChanged = nextPort != _state.peerUdpPort;
    if (!ipChanged && !portChanged && !_state.isBleFallback) return;
    _state = _state.copyWith(
      peerIp: ip,
      peerUdpPort: nextPort,
      isBleFallback: false,
      isMultiHopRelay: false,
      statusNote: _state.phase == VoiceCallPhase.active
          ? 'Connected (Wi-Fi UDP • $ip:$nextPort)'
          : _state.statusNote,
    );
    if (_state.phase == VoiceCallPhase.active) {
      _startUdpHolePunch();
    }
    notifyListeners();
  }

  Future<void> startActiveCall({
    required String? remoteIp,
    required int remotePort,
    bool? isVideoCall,
    bool? isMultiHopRelay,
    int? hopCount,
    bool? isBleFallback,
  }) async {
    if (_state.phase == VoiceCallPhase.active) {
      final hasNewIp = remoteIp != null && remoteIp.isNotEmpty;
      final hasNewPort = remotePort > 0 && remotePort != _state.peerUdpPort;
      if ((hasNewIp && (_state.peerIp == null || _state.peerIp!.isEmpty)) ||
          hasNewPort) {
        final nextIp = hasNewIp ? remoteIp : _state.peerIp;
        final nextPort = remotePort > 0 ? remotePort : _state.peerUdpPort;
        _state = _state.copyWith(
          peerIp: nextIp,
          peerUdpPort: nextPort,
          isBleFallback: (nextIp != null && nextIp.isNotEmpty)
              ? false
              : _state.isBleFallback,
          statusNote: (nextIp != null && nextIp.isNotEmpty)
              ? 'Connected (Wi-Fi UDP • $nextIp:$nextPort)'
              : _state.statusNote,
        );
        if (nextIp != null && nextIp.isNotEmpty && !_state.isMultiHopRelay) {
          _startUdpHolePunch();
        }
        notifyListeners();
      }
      return;
    }

    final resolvedMultiHop = isMultiHopRelay ?? _state.isMultiHopRelay;
    final resolvedHops = hopCount ?? _state.hopCount;
    final resolvedIp = (remoteIp != null && remoteIp.isNotEmpty)
        ? remoteIp
        : _state.peerIp;
    final hasWifiIp = resolvedIp != null && resolvedIp.isNotEmpty;
    final resolvedBle =
        (isBleFallback ?? _state.isBleFallback) || (!resolvedMultiHop && !hasWifiIp);
    final resolvedPort = remotePort > 0 ? remotePort : _state.peerUdpPort;
    final videoMode = isVideoCall ?? _state.isVideoCall;

    _lastVideoReceivedAt = null;
    _seq = 0;
    _pcmAccumBuf.clear();
    _bleAudioBatchBuf.clear();
    _bleBatchStartSeq = 0;
    _resetJitterBuffer();
    // Transition phase synchronously before awaiting tone/audio setup so duplicate
    // CALL_ACCEPT / VOICE_FRAME events never race or leave ringing active.
    _state = _state.copyWith(
      phase: VoiceCallPhase.active,
      peerIp: resolvedIp,
      peerUdpPort: resolvedPort,
      isVideoCall: videoMode,
      isCameraOn: videoMode,
      isLowBandwidthAudioOnly: videoMode && !hasWifiIp && !resolvedMultiHop,
      isMultiHopRelay: resolvedMultiHop,
      hopCount: resolvedHops < 1 ? 1 : resolvedHops,
      isBleFallback: !hasWifiIp && !resolvedMultiHop && resolvedBle,
      isPausedForGsmCall: false,
      durationSeconds: 0,
      packetsSent: 0,
      packetsReceived: 0,
      videoFramesSent: 0,
      videoFramesReceived: 0,
      statusNote: resolvedMultiHop
          ? 'Connected (Mesh Relay • ${resolvedHops < 2 ? 2 : resolvedHops} Hops)'
          : hasWifiIp
              ? 'Connected (Wi-Fi UDP • $resolvedIp:$resolvedPort)'
              : 'Connected (BLE Audio Fallback)',
    );
    notifyListeners();

    await _stopAllTones();
    if (_state.phase != VoiceCallPhase.active) return;

    await ensureSocketBound();
    await PlatformBridge.startAudioPlayer(sampleRate: sampleRate);
    await PlatformBridge.setSpeakerphone(_state.isSpeakerOn);

    _startGsmCallListener();
    _startDurationTimer();
    _startJitterPlayoutLoop();
    if (!resolvedMultiHop && hasWifiIp) {
      _startUdpHolePunch();
    }
    await _startMicrophoneCapture();
    if (videoMode && _state.isCameraOn) {
      await _startVideoCapture();
    }
  }

  void _startGsmCallListener() {
    _gsmCallSub?.cancel();
    if (!Platform.isAndroid) return;
    _gsmCallSub = PlatformBridge.gsmCallStateStream().listen((inGsmCall) {
      setPausedForGsmCall(inGsmCall);
    });
  }

  void setPausedForGsmCall(bool paused) {
    if (_state.phase != VoiceCallPhase.active) return;
    if (_state.isPausedForGsmCall == paused) return;
    _state = _state.copyWith(
      isPausedForGsmCall: paused,
      statusNote: paused
          ? 'Paused • Phone call in progress'
          : (_state.isMultiHopRelay
              ? 'Connected (Mesh Relay • ${_state.hopCount} Hops)'
              : (_state.peerIp != null && _state.peerIp!.isNotEmpty)
                  ? 'Connected (Wi-Fi UDP • ${_state.peerIp}:${_state.peerUdpPort})'
                  : 'Connected (BLE Audio Fallback)'),
    );
    if (!paused && Platform.isAndroid) {
      unawaited(PlatformBridge.setSpeakerphone(_state.isSpeakerOn));
    }
    notifyListeners();
  }

  void feedRelayedCallFrame({
    required String callId,
    String? senderUsername,
    required bool isVideoFrame,
    required int seq,
    required Uint8List payload,
  }) {
    if (payload.isEmpty) return;
    if (senderUsername != null &&
        senderUsername.trim().isNotEmpty &&
        _state.peerUsername.trim().isNotEmpty &&
        senderUsername.trim().toLowerCase() !=
            _state.peerUsername.trim().toLowerCase()) {
      return;
    }
    if (callId.isNotEmpty &&
        _state.callId.isNotEmpty &&
        callId != _state.callId) {
      return;
    }
    if (_state.phase == VoiceCallPhase.outgoingRinging) {
      unawaited(
        startActiveCall(
          remoteIp: _state.peerIp,
          remotePort: _state.peerUdpPort,
          isVideoCall: isVideoFrame ? true : null,
          isMultiHopRelay: true,
          hopCount: _state.hopCount,
        ),
      );
    } else if (_state.phase != VoiceCallPhase.active) {
      return;
    }
    if (isVideoFrame) {
      _lastVideoReceivedAt = DateTime.now();
      remoteVideoFrame.value = Uint8List.fromList(payload);
      _state = _state.copyWith(
        videoFramesReceived: _state.videoFramesReceived + 1,
        isLowBandwidthAudioOnly: false,
      );
    } else {
      if (!_state.isPausedForGsmCall) {
        _enqueueVoiceJitterFrame(seq, payload);
      }
      _state = _state.copyWith(packetsReceived: _state.packetsReceived + 1);
    }
    _dirtyCounters = true;
  }

  void _resetJitterBuffer() {
    _jitterPlayoutTimer?.cancel();
    _jitterPlayoutTimer = null;
    _voiceJitterBuffer.clear();
    _nextExpectedVoiceSeq = null;
    _jitterPrebuffered = false;
    _missingSeqWaitTicks = 0;
    _idlePlayoutTicks = 0;
  }

  void _purgeExpiredJitterFrames(int nowMs) {
    while (_voiceJitterBuffer.isNotEmpty) {
      final oldestSeq = _voiceJitterBuffer.firstKey()!;
      final entry = _voiceJitterBuffer[oldestSeq]!;
      if (nowMs - entry.receivedAtMs <= _maxFrameAgeMs) break;
      _voiceJitterBuffer.remove(oldestSeq);
      if (_nextExpectedVoiceSeq != null && oldestSeq >= _nextExpectedVoiceSeq!) {
        _nextExpectedVoiceSeq = oldestSeq + 1;
      }
    }
  }

  void _enqueueVoiceJitterFrame(int seq, Uint8List payload) {
    if (seq < 0 || payload.isEmpty) return;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    _purgeExpiredJitterFrames(nowMs);
    final expected = _nextExpectedVoiceSeq;
    if (expected != null && seq < expected - 2) {
      return;
    }
    if (_nextExpectedVoiceSeq == null && _voiceJitterBuffer.isEmpty) {
      _nextExpectedVoiceSeq = seq;
    }
    _voiceJitterBuffer[seq] = _TimedVoiceFrame(Uint8List.fromList(payload), nowMs);
    while (_voiceJitterBuffer.length > _maxJitterFrames) {
      final droppedSeq = _voiceJitterBuffer.firstKey();
      if (droppedSeq == null) break;
      _voiceJitterBuffer.remove(droppedSeq);
      if (_nextExpectedVoiceSeq != null && droppedSeq >= _nextExpectedVoiceSeq!) {
        _nextExpectedVoiceSeq = droppedSeq + 1;
      }
    }
    if (!_jitterPrebuffered &&
        _voiceJitterBuffer.length >= _jitterPrebufferFrames) {
      _jitterPrebuffered = true;
    }
  }

  void _startJitterPlayoutLoop() {
    _jitterPlayoutTimer?.cancel();
    _jitterPlayoutTimer = Timer.periodic(const Duration(milliseconds: 40), (_) {
      if (_state.phase != VoiceCallPhase.active) {
        _jitterPlayoutTimer?.cancel();
        _jitterPlayoutTimer = null;
        return;
      }
      if (_state.isPausedForGsmCall) {
        _voiceJitterBuffer.clear();
        _jitterPrebuffered = false;
        return;
      }
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      _purgeExpiredJitterFrames(nowMs);
      if (!_jitterPrebuffered) {
        if (_voiceJitterBuffer.length >= _jitterPrebufferFrames) {
          _jitterPrebuffered = true;
        } else {
          return;
        }
      }
      if (_voiceJitterBuffer.isEmpty) {
        _idlePlayoutTicks++;
        if (_idlePlayoutTicks >= 6) {
          _jitterPrebuffered = false;
          _nextExpectedVoiceSeq = null;
          _missingSeqWaitTicks = 0;
        }
        return;
      }
      // Trim excess buffered backlog down toward 80ms (2 frames) so lag never builds up.
      while (_voiceJitterBuffer.length > _jitterPrebufferFrames + 1) {
        final oldestSeq = _voiceJitterBuffer.firstKey()!;
        _voiceJitterBuffer.remove(oldestSeq);
        _nextExpectedVoiceSeq = oldestSeq + 1;
        _missingSeqWaitTicks = 0;
      }
      _idlePlayoutTicks = 0;
      final firstSeq = _voiceJitterBuffer.firstKey()!;
      final expected = _nextExpectedVoiceSeq ?? firstSeq;
      if (_voiceJitterBuffer.containsKey(expected)) {
        final frame = _voiceJitterBuffer.remove(expected)!;
        _nextExpectedVoiceSeq = expected + 1;
        _missingSeqWaitTicks = 0;
        if (nowMs - frame.receivedAtMs <= _maxFrameAgeMs) {
          unawaited(PlatformBridge.writeAudioPcm(frame.pcm));
        }
      } else if (firstSeq - expected <= 1 && _missingSeqWaitTicks == 0) {
        // Wait at most 1 tick (40ms) for an out-of-order UDP packet
        _missingSeqWaitTicks = 1;
      } else {
        final frame = _voiceJitterBuffer.remove(firstSeq)!;
        _nextExpectedVoiceSeq = firstSeq + 1;
        _missingSeqWaitTicks = 0;
        if (nowMs - frame.receivedAtMs <= _maxFrameAgeMs) {
          unawaited(PlatformBridge.writeAudioPcm(frame.pcm));
        }
      }
    });
  }

  void toggleMute() {
    _state = _state.copyWith(isMuted: !_state.isMuted);
    notifyListeners();
  }

  Future<void> toggleSpeaker() async {
    final next = !_state.isSpeakerOn;
    _state = _state.copyWith(isSpeakerOn: next);
    notifyListeners();
    await PlatformBridge.setSpeakerphone(next);
  }

  Future<void> toggleCamera() async {
    if (!_state.isVideoCall || _state.phase != VoiceCallPhase.active) return;
    final next = !_state.isCameraOn;
    _state = _state.copyWith(
      isCameraOn: next,
      isLowBandwidthAudioOnly: false,
    );
    notifyListeners();
    if (next) {
      await _startVideoCapture();
    } else {
      await _stopVideoCapture();
      localVideoFrame.value = null;
    }
  }

  Future<void> flipCamera() async {
    if (!_state.isVideoCall || !_state.isCameraOn) return;
    final nextFront = !_state.isFrontCamera;
    _state = _state.copyWith(isFrontCamera: nextFront);
    notifyListeners();
    if (Platform.isAndroid) {
      await PlatformBridge.switchVideoCamera(front: nextFront);
    }
  }

  Future<void> endCall([String reason = '']) async {
    await _stopAllTones();
    await _stopVideoCapture();
    localVideoFrame.value = null;
    remoteVideoFrame.value = null;
    _durationTimer?.cancel();
    _durationTimer = null;
    _punchTimer?.cancel();
    _punchTimer = null;
    _gsmCallSub?.cancel();
    _gsmCallSub = null;
    _pcmAccumBuf.clear();
    _bleAudioBatchBuf.clear();
    _bleBatchStartSeq = 0;
    _resetJitterBuffer();
    _lastVideoReceivedAt = null;
    await _micSub?.cancel();
    _micSub = null;
    await PlatformBridge.stopMic();

    await _udpSub?.cancel();
    _udpSub = null;
    _udpSocket?.close();
    _udpSocket = null;
    await PlatformBridge.stopAudioPlayer();

    _state = VoiceCallState(statusNote: reason);
    notifyListeners();
  }

  void _startDurationTimer() {
    _durationTimer?.cancel();
    _durationTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_state.phase != VoiceCallPhase.active) return;
      _dirtyCounters = false;

      // Adaptive bandwidth check if video frames stall on congested direct Wi-Fi
      var lowBw = _state.isLowBandwidthAudioOnly;
      if (_state.isVideoCall && _state.durationSeconds >= 5) {
        final hasDirectIp = _state.peerIp != null && _state.peerIp!.isNotEmpty;
        final lastRx = _lastVideoReceivedAt;
        final noRecentRemoteVideo = lastRx == null ||
            DateTime.now().difference(lastRx).inSeconds >= 8;
        if (!hasDirectIp && noRecentRemoteVideo && _state.packetsSent > 10) {
          lowBw = true;
        }
      }

      _state = _state.copyWith(
        durationSeconds: _state.durationSeconds + 1,
        isLowBandwidthAudioOnly: lowBw,
      );
      notifyListeners();
    });
  }

  void _startUdpHolePunch() {
    _punchTimer?.cancel();
    _sendUdpKeepalive();
    _punchTimer = Timer.periodic(const Duration(milliseconds: 500), (_) {
      if (_state.phase != VoiceCallPhase.active) {
        _punchTimer?.cancel();
        return;
      }
      if (_state.packetsReceived > 0) {
        _punchTimer?.cancel();
        return;
      }
      _sendUdpKeepalive();
    });
  }

  void _sendUdpKeepalive() {
    final targetIp = _state.peerIp;
    if (targetIp == null || targetIp.isEmpty) return;
    final header = Uint8List(_headerBytes);
    final bd = ByteData.sublistView(header, 0, _headerBytes);
    bd.setInt32(0, _voiceMagic, Endian.big);
    bd.setInt32(4, -1, Endian.big);
    try {
      final sentPrimary =
          onSendUdpDatagram?.call(header, targetIp, _state.peerUdpPort) ?? false;
      if (!sentPrimary) {
        _udpSocket?.send(header, InternetAddress(targetIp), _state.peerUdpPort);
      }
    } catch (_) {}
  }

  void _attachUdpListener() {
    final socket = _udpSocket;
    if (socket == null) return;
    _udpSub?.cancel();
    _udpSub = socket.listen((event) {
      if (event != RawSocketEvent.read) return;
      while (true) {
        final dg = socket.receive();
        if (dg == null) break;
        tryIngestUdpDatagram(dg.data, dg.address.address, dg.port);
      }
    });
  }

  bool tryIngestUdpDatagram(
    Uint8List data,
    String remoteAddr,
    int remotePort,
  ) {
    if (data.length < _headerBytes) return false;
    final bd = ByteData.sublistView(data, 0, _headerBytes);
    final magic = bd.getInt32(0, Endian.big);
    if (magic != _voiceMagic && magic != _videoMagic) return false;
    final packetSeq = bd.getInt32(4, Endian.big);

    if (_state.phase == VoiceCallPhase.outgoingRinging) {
      // Implicitly connect caller the instant receiver starts streaming audio/video
      // or sends UDP hole-punch keepalives after accepting.
      unawaited(
        startActiveCall(
          remoteIp: remoteAddr,
          remotePort: remotePort > 0 ? remotePort : _state.peerUdpPort,
          isVideoCall: magic == _videoMagic ? true : null,
          isBleFallback: false,
        ),
      );
    } else if (_state.phase != VoiceCallPhase.active) {
      return true;
    }

    // Learn peer UDP endpoint from incoming voice/video packet when missing or port differs
    if (_state.peerIp == null ||
        _state.peerIp!.isEmpty ||
        _state.isBleFallback ||
        (remotePort > 0 && remotePort != _state.peerUdpPort)) {
      final resolvedIp = (_state.peerIp == null || _state.peerIp!.isEmpty)
          ? remoteAddr
          : _state.peerIp;
      final resolvedPort = remotePort > 0 ? remotePort : _state.peerUdpPort;
      _state = _state.copyWith(
        peerIp: resolvedIp,
        peerUdpPort: resolvedPort,
        isBleFallback: false,
        statusNote: 'Connected (Wi-Fi UDP • $resolvedIp:$resolvedPort)',
      );
    }

    if (data.length > _headerBytes) {
      final payload = Uint8List.sublistView(data, _headerBytes);
      if (magic == _voiceMagic) {
        if (packetSeq >= 0 && !_state.isPausedForGsmCall) {
          _enqueueVoiceJitterFrame(packetSeq, payload);
        }
        _state = _state.copyWith(packetsReceived: _state.packetsReceived + 1);
        _dirtyCounters = true;
      } else if (magic == _videoMagic) {
        _lastVideoReceivedAt = DateTime.now();
        remoteVideoFrame.value = Uint8List.fromList(payload);
        _state = _state.copyWith(
          videoFramesReceived: _state.videoFramesReceived + 1,
          isLowBandwidthAudioOnly: false,
        );
        _dirtyCounters = true;
      }
    }
    return true;
  }

  Future<void> _startMicrophoneCapture() async {
    final hasMic = await PlatformBridge.requestMicrophonePermission();
    if (!hasMic) {
      _state = _state.copyWith(statusNote: 'Microphone permission needed');
      notifyListeners();
      return;
    }

    _pcmAccumBuf.clear();
    _bleAudioBatchBuf.clear();
    _bleBatchStartSeq = 0;
    await _micSub?.cancel();
    _micSub = PlatformBridge.micPcmStream().listen((pcmBytes) {
      if (_state.phase != VoiceCallPhase.active || pcmBytes.isEmpty) return;
      if (_state.isPausedForGsmCall) return;

      _pcmAccumBuf.add(pcmBytes);
      while (_pcmAccumBuf.length >= pcmFrameBytes) {
        final full = _pcmAccumBuf.takeBytes();
        final chunk = Uint8List.sublistView(full, 0, pcmFrameBytes);
        if (full.length > pcmFrameBytes) {
          _pcmAccumBuf.add(Uint8List.sublistView(full, pcmFrameBytes));
        }

        final payload =
            _state.isMuted ? Uint8List(pcmFrameBytes) : chunk;
        final seqNum = _seq++;

        if (_state.isMultiHopRelay &&
            onSendRoutedMediaFrame != null &&
            _state.peerUsername.isNotEmpty) {
          onSendRoutedMediaFrame!.call(
            _state.peerUsername,
            _state.callId,
            false,
            seqNum,
            payload,
          );
          _state = _state.copyWith(packetsSent: _state.packetsSent + 1);
          _dirtyCounters = true;
          continue;
        }

        final targetIp = _state.peerIp;
        if (targetIp != null && targetIp.isNotEmpty) {
          final frame = Uint8List(_headerBytes + payload.length);
          final bd = ByteData.sublistView(frame, 0, _headerBytes);
          bd.setInt32(0, _voiceMagic, Endian.big);
          bd.setInt32(4, seqNum, Endian.big);
          frame.setRange(_headerBytes, frame.length, payload);
          try {
            final sentViaMeshUdp =
                onSendUdpDatagram?.call(frame, targetIp, _state.peerUdpPort) ??
                    false;
            if (!sentViaMeshUdp) {
              _udpSocket?.send(
                frame,
                InternetAddress(targetIp),
                _state.peerUdpPort,
              );
            }
            _state = _state.copyWith(packetsSent: _state.packetsSent + 1);
            _dirtyCounters = true;
          } catch (_) {}
        } else if (onSendBleAudioFrame != null &&
            _state.peerUsername.isNotEmpty) {
          // Automatic compressed 8kHz mu-law BLE fallback when Wi-Fi IP is unavailable
          if (_bleAudioBatchBuf.length == 0) {
            _bleBatchStartSeq = seqNum;
          }
          _bleAudioBatchBuf.add(payload);
          if (_bleAudioBatchBuf.length >= pcmFrameBytes * 2) {
            final raw80ms = _bleAudioBatchBuf.takeBytes();
            final compressed = encodePcm16ToUlaw8k(raw80ms);
            onSendBleAudioFrame!.call(
              _state.peerUsername,
              _state.callId,
              _bleBatchStartSeq,
              compressed,
            );
            _state = _state.copyWith(
              packetsSent: _state.packetsSent + 1,
              isBleFallback: true,
            );
            _dirtyCounters = true;
          }
        }
      }
    });

    await PlatformBridge.startMic(sampleRate: sampleRate);
    if (_dirtyCounters) {
      notifyListeners();
    }
  }

  Future<void> _startVideoCapture() async {
    if (!_state.isVideoCall || !_state.isCameraOn) return;
    if (!Platform.isAndroid) {
      // Desktop receives peer's live video while keeping audio duplex active
      _state = _state.copyWith(
        statusNote: 'Video Call (Desktop Receive Mode • Camera on Android)',
      );
      notifyListeners();
      return;
    }

    final okPerm = await ensureVideoPermissions();
    if (!okPerm) {
      _state = _state.copyWith(
        isCameraOn: false,
        statusNote: 'Camera permission needed',
      );
      notifyListeners();
      return;
    }

    await _camSub?.cancel();
    _camSub = PlatformBridge.videoCameraFramesStream().listen((jpegBytes) {
      if (_state.phase != VoiceCallPhase.active ||
          !_state.isVideoCall ||
          !_state.isCameraOn ||
          _state.isPausedForGsmCall ||
          jpegBytes.isEmpty) {
        return;
      }
      localVideoFrame.value = jpegBytes;

      if (jpegBytes.length > 24000) return;

      if (_state.isMultiHopRelay &&
          onSendRoutedMediaFrame != null &&
          _state.peerUsername.isNotEmpty) {
        onSendRoutedMediaFrame!.call(
          _state.peerUsername,
          _state.callId,
          true,
          _seq++,
          jpegBytes,
        );
        _state = _state.copyWith(videoFramesSent: _state.videoFramesSent + 1);
        _dirtyCounters = true;
        return;
      }

      final targetIp = _state.peerIp;
      if (targetIp != null && targetIp.isNotEmpty) {
        try {
          final frame = Uint8List(_headerBytes + jpegBytes.length);
          final bd = ByteData.sublistView(frame, 0, _headerBytes);
          bd.setInt32(0, _videoMagic, Endian.big);
          bd.setInt32(4, _seq++, Endian.big);
          frame.setRange(_headerBytes, frame.length, jpegBytes);
          final sentViaMeshUdp =
              onSendUdpDatagram?.call(frame, targetIp, _state.peerUdpPort) ??
                  false;
          if (!sentViaMeshUdp) {
            _udpSocket?.send(
              frame,
              InternetAddress(targetIp),
              _state.peerUdpPort,
            );
          }
          _state = _state.copyWith(videoFramesSent: _state.videoFramesSent + 1);
          _dirtyCounters = true;
        } catch (_) {}
      }
    });

    final started = await PlatformBridge.startVideoCamera(
      front: _state.isFrontCamera,
      width: 280,
      height: 210,
      quality: 42,
    );
    if (!started) {
      _state = _state.copyWith(
        isCameraOn: false,
        statusNote: 'Audio Active (Camera busy)',
      );
      notifyListeners();
    }
  }

  Future<void> _stopVideoCapture() async {
    await _camSub?.cancel();
    _camSub = null;
    if (Platform.isAndroid) {
      await PlatformBridge.stopVideoCamera();
    }
  }

  /// Downsamples 16kHz 16-bit LE PCM (2:1 -> 8kHz) and encodes to 8-bit G.711 mu-law (4x compression).
  static Uint8List encodePcm16ToUlaw8k(Uint8List pcm16Bytes) {
    final totalSamples = pcm16Bytes.length ~/ 2;
    if (totalSamples < 2) return Uint8List(0);
    final bd = ByteData.sublistView(pcm16Bytes);
    final outLen = totalSamples ~/ 2;
    final out = Uint8List(outLen);
    for (var i = 0; i < outLen; i++) {
      final s0 = bd.getInt16(i * 4, Endian.little);
      final s1 = bd.getInt16(i * 4 + 2, Endian.little);
      out[i] = _linearToUlaw((s0 + s1) >> 1);
    }
    return out;
  }

  /// Decodes 8-bit G.711 mu-law 8kHz bytes back to 16kHz 16-bit LE PCM with linear interpolation.
  static Uint8List decodeUlaw8kToPcm16(Uint8List ulawBytes) {
    if (ulawBytes.isEmpty) return Uint8List(0);
    final out = Uint8List(ulawBytes.length * 4);
    final bd = ByteData.sublistView(out);
    var prev = _ulawToLinear(ulawBytes[0]);
    for (var i = 0; i < ulawBytes.length; i++) {
      final cur = _ulawToLinear(ulawBytes[i]);
      final mid = (prev + cur) >> 1;
      bd.setInt16(i * 4, mid, Endian.little);
      bd.setInt16(i * 4 + 2, cur, Endian.little);
      prev = cur;
    }
    return out;
  }

  static int _linearToUlaw(int sample) {
    var s = sample;
    var sign = 0;
    if (s < 0) {
      sign = 0x80;
      s = -s;
    }
    if (s > 32635) s = 32635;
    s += 0x84;
    var exp = 7;
    for (var mask = 0x4000; (s & mask) == 0 && exp > 0; exp--, mask >>= 1) {}
    final mantissa = (s >> (exp + 3)) & 0x0F;
    return (~(sign | (exp << 4) | mantissa)) & 0xFF;
  }

  static int _ulawToLinear(int ulawByte) {
    final u = (~ulawByte) & 0xFF;
    final sign = u & 0x80;
    final exp = (u >> 4) & 0x07;
    final mantissa = u & 0x0F;
    var t = ((mantissa << 3) + 0x84) << exp;
    t -= 0x84;
    return sign != 0 ? -t : t;
  }
}
