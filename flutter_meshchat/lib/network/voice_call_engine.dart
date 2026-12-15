import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:flutter/foundation.dart';

import '../models/mesh_models.dart';
import '../services/permission_service.dart';
import 'platform_bridge.dart';

class VoiceCallEngine extends ChangeNotifier {
  static const int defaultVoiceUdpPort = 45457;
  static const int sampleRate = 16000;
  static const int _voiceMagic = 0x4D435631; // "MCV1"
  static const int _videoMagic = 0x4D435632; // "MCV2"
  static const int _headerBytes = 8;
  // 60ms pre-buffer (3 x 20ms PCM frames), capped at 120ms so total latency < 150ms
  static const int _jitterPrebufferFrames = 3;
  static const int _maxJitterFrames = 6;

  VoiceCallState _state = const VoiceCallState();
  VoiceCallState get state => _state;
  bool get isAudioUdpActive => _udpSocket != null;

  final ValueNotifier<Uint8List?> localVideoFrame = ValueNotifier<Uint8List?>(null);
  final ValueNotifier<Uint8List?> remoteVideoFrame = ValueNotifier<Uint8List?>(null);

  RawDatagramSocket? _udpSocket;
  StreamSubscription<RawSocketEvent>? _udpSub;
  StreamSubscription<Uint8List>? _micSub;
  StreamSubscription<Uint8List>? _camSub;
  Timer? _durationTimer;
  Timer? _punchTimer;
  Timer? _toneTimer;
  Timer? _jitterPlayoutTimer;
  final SplayTreeMap<int, Uint8List> _voiceJitterBuffer = SplayTreeMap();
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
    try {
      _udpSocket = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        defaultVoiceUdpPort,
        reuseAddress: true,
      );
    } catch (_) {
      _udpSocket = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        0,
        reuseAddress: true,
      );
    }
    _attachUdpListener();
    return _udpSocket!.port;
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
    bool isVideoCall = false,
  }) {
    localVideoFrame.value = null;
    remoteVideoFrame.value = null;
    _state = VoiceCallState(
      phase: VoiceCallPhase.outgoingRinging,
      callId: callId,
      peerUsername: peerUsername,
      peerDisplayName: peerDisplayName,
      peerAvatarBase64: peerAvatarBase64,
      peerIp: peerIp,
      peerUdpPort: defaultVoiceUdpPort,
      isVideoCall: isVideoCall,
      isCameraOn: isVideoCall,
      isFrontCamera: true,
      statusNote: isVideoCall
          ? 'Video calling @$peerUsername over Wi-Fi...'
          : 'Calling @$peerUsername over Wi-Fi...',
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
      statusNote: isVideoCall
          ? 'Incoming Wi-Fi Video Call'
          : 'Incoming Wi-Fi Voice Call',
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

  Future<void> startActiveCall({
    required String? remoteIp,
    required int remotePort,
    bool? isVideoCall,
  }) async {
    if (_state.phase == VoiceCallPhase.active) {
      final hasNewIp = remoteIp != null && remoteIp.isNotEmpty;
      final hasNewPort = remotePort > 0 && remotePort != _state.peerUdpPort;
      if (hasNewIp && (_state.peerIp == null || _state.peerIp!.isEmpty) ||
          hasNewPort) {
        _state = _state.copyWith(
          peerIp: hasNewIp && (_state.peerIp == null || _state.peerIp!.isEmpty)
              ? remoteIp
              : _state.peerIp,
          peerUdpPort: remotePort > 0 ? remotePort : _state.peerUdpPort,
        );
        notifyListeners();
      }
      return;
    }

    final resolvedIp = (remoteIp != null && remoteIp.isNotEmpty)
        ? remoteIp
        : _state.peerIp;
    if (resolvedIp == null || resolvedIp.isEmpty) {
      await endCall('Direct 1-hop Wi-Fi IP required for calls');
      return;
    }
    final resolvedPort = remotePort > 0 ? remotePort : _state.peerUdpPort;
    final videoMode = isVideoCall ?? _state.isVideoCall;

    _lastVideoReceivedAt = null;
    _seq = 0;
    _resetJitterBuffer();
    // Transition phase synchronously before awaiting tone/audio setup so duplicate
    // CALL_ACCEPT / VOICE_FRAME events never race or leave ringing active.
    _state = _state.copyWith(
      phase: VoiceCallPhase.active,
      peerIp: resolvedIp,
      peerUdpPort: resolvedPort,
      isVideoCall: videoMode,
      isCameraOn: videoMode,
      isLowBandwidthAudioOnly: false,
      durationSeconds: 0,
      packetsSent: 0,
      packetsReceived: 0,
      videoFramesSent: 0,
      videoFramesReceived: 0,
      statusNote: videoMode
          ? 'Connected (1-Hop Direct UDP • $resolvedIp)'
          : 'Connected (1-Hop Direct UDP • $resolvedIp)',
    );
    notifyListeners();

    await _stopAllTones();
    if (_state.phase != VoiceCallPhase.active) return;

    await ensureSocketBound();
    await PlatformBridge.startAudioPlayer(sampleRate: sampleRate);
    await PlatformBridge.setSpeakerphone(_state.isSpeakerOn);

    _startDurationTimer();
    _startJitterPlayoutLoop();
    _startUdpHolePunch();
    await _startMicrophoneCapture();
    if (videoMode && _state.isCameraOn) {
      await _startVideoCapture();
    }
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

  void _enqueueVoiceJitterFrame(int seq, Uint8List payload) {
    if (seq < 0 || payload.isEmpty) return;
    final expected = _nextExpectedVoiceSeq;
    if (expected != null && seq < expected - 2) {
      return;
    }
    if (_nextExpectedVoiceSeq == null && _voiceJitterBuffer.isEmpty) {
      _nextExpectedVoiceSeq = seq;
    }
    _voiceJitterBuffer[seq] = Uint8List.fromList(payload);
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
    _jitterPlayoutTimer = Timer.periodic(const Duration(milliseconds: 20), (_) {
      if (_state.phase != VoiceCallPhase.active) {
        _jitterPlayoutTimer?.cancel();
        _jitterPlayoutTimer = null;
        return;
      }
      if (!_jitterPrebuffered) {
        if (_voiceJitterBuffer.length >= _jitterPrebufferFrames) {
          _jitterPrebuffered = true;
        } else {
          return;
        }
      }
      if (_voiceJitterBuffer.isEmpty) {
        _idlePlayoutTicks++;
        if (_idlePlayoutTicks >= 8) {
          _jitterPrebuffered = false;
          _nextExpectedVoiceSeq = null;
          _missingSeqWaitTicks = 0;
        }
        return;
      }
      _idlePlayoutTicks = 0;
      final firstSeq = _voiceJitterBuffer.firstKey()!;
      final expected = _nextExpectedVoiceSeq ?? firstSeq;
      if (_voiceJitterBuffer.containsKey(expected)) {
        final pcm = _voiceJitterBuffer.remove(expected)!;
        _nextExpectedVoiceSeq = expected + 1;
        _missingSeqWaitTicks = 0;
        unawaited(PlatformBridge.writeAudioPcm(pcm));
      } else if (firstSeq - expected <= 1 && _missingSeqWaitTicks == 0) {
        // Wait at most 1 tick (20ms) for an out-of-order UDP packet
        _missingSeqWaitTicks = 1;
      } else {
        final pcm = _voiceJitterBuffer.remove(firstSeq)!;
        _nextExpectedVoiceSeq = firstSeq + 1;
        _missingSeqWaitTicks = 0;
        unawaited(PlatformBridge.writeAudioPcm(pcm));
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
    final socket = _udpSocket;
    final targetIp = _state.peerIp;
    if (socket == null || targetIp == null || targetIp.isEmpty) return;
    final header = Uint8List(_headerBytes);
    final bd = ByteData.sublistView(header, 0, _headerBytes);
    bd.setInt32(0, _voiceMagic, Endian.big);
    bd.setInt32(4, -1, Endian.big);
    try {
      socket.send(header, InternetAddress(targetIp), _state.peerUdpPort);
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
        if (dg.data.length < _headerBytes) continue;
        final bd = ByteData.sublistView(dg.data, 0, _headerBytes);
        final magic = bd.getInt32(0, Endian.big);
        if (magic != _voiceMagic && magic != _videoMagic) continue;
        final packetSeq = bd.getInt32(4, Endian.big);

        final remoteAddr = dg.address.address;
        if (_state.phase == VoiceCallPhase.outgoingRinging) {
          // Implicitly connect caller the instant receiver starts streaming audio/video
          // or sends UDP hole-punch keepalives after accepting.
          unawaited(
            startActiveCall(
              remoteIp: remoteAddr,
              remotePort: dg.port > 0 ? dg.port : _state.peerUdpPort,
              isVideoCall: magic == _videoMagic ? true : null,
            ),
          );
        } else if (_state.phase != VoiceCallPhase.active) {
          continue;
        }

        // Learn peer UDP endpoint from incoming voice/video packet when missing or port differs
        if (_state.peerIp == null ||
            _state.peerIp!.isEmpty ||
            (dg.port > 0 && dg.port != _state.peerUdpPort)) {
          _state = _state.copyWith(
            peerIp: (_state.peerIp == null || _state.peerIp!.isEmpty)
                ? remoteAddr
                : _state.peerIp,
            peerUdpPort: dg.port > 0 ? dg.port : _state.peerUdpPort,
          );
        }

        if (dg.data.length > _headerBytes) {
          final payload = Uint8List.sublistView(dg.data, _headerBytes);
          if (magic == _voiceMagic) {
            if (packetSeq >= 0) {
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
      }
    });
  }

  Future<void> _startMicrophoneCapture() async {
    final hasMic = await PlatformBridge.requestMicrophonePermission();
    if (!hasMic) {
      _state = _state.copyWith(statusNote: 'Microphone permission needed');
      notifyListeners();
      return;
    }

    await _micSub?.cancel();
    _micSub = PlatformBridge.micPcmStream().listen((pcmBytes) {
      if (_state.phase != VoiceCallPhase.active || pcmBytes.isEmpty) return;

      final payload =
          _state.isMuted ? Uint8List(pcmBytes.length) : pcmBytes;

      final targetIp = _state.peerIp;
      final socket = _udpSocket;
      if (targetIp != null && targetIp.isNotEmpty && socket != null) {
        final frame = Uint8List(_headerBytes + payload.length);
        final bd = ByteData.sublistView(frame, 0, _headerBytes);
        bd.setInt32(0, _voiceMagic, Endian.big);
        bd.setInt32(4, _seq++, Endian.big);
        frame.setRange(_headerBytes, frame.length, payload);
        try {
          socket.send(frame, InternetAddress(targetIp), _state.peerUdpPort);
          _state = _state.copyWith(packetsSent: _state.packetsSent + 1);
          _dirtyCounters = true;
        } catch (_) {}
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
          jpegBytes.isEmpty) {
        return;
      }
      localVideoFrame.value = jpegBytes;

      final targetIp = _state.peerIp;
      final socket = _udpSocket;
      if (targetIp != null &&
          targetIp.isNotEmpty &&
          socket != null &&
          jpegBytes.length <= 24000) {
        try {
          final frame = Uint8List(_headerBytes + jpegBytes.length);
          final bd = ByteData.sublistView(frame, 0, _headerBytes);
          bd.setInt32(0, _videoMagic, Endian.big);
          bd.setInt32(4, _seq++, Endian.big);
          frame.setRange(_headerBytes, frame.length, jpegBytes);
          socket.send(frame, InternetAddress(targetIp), _state.peerUdpPort);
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
}
