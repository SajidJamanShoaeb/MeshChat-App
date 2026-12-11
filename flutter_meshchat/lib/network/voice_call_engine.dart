import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:flutter/foundation.dart';

import '../models/mesh_models.dart';
import 'platform_bridge.dart';

class VoiceCallEngine extends ChangeNotifier {
  static const int defaultVoiceUdpPort = 45455;
  static const int sampleRate = 16000;
  static const int _voiceMagic = 0x4D435631; // "MCV1"
  static const int _headerBytes = 8;

  VoiceCallState _state = const VoiceCallState();
  VoiceCallState get state => _state;

  RawDatagramSocket? _udpSocket;
  StreamSubscription<RawSocketEvent>? _udpSub;
  StreamSubscription<Uint8List>? _micSub;
  Timer? _durationTimer;
  Timer? _punchTimer;
  Timer? _toneTimer;
  bool _tonePlayerActive = false;
  int _toneSampleIdx = 0;
  DateTime? _callStartedAt;
  int _seq = 0;
  bool _dirtyCounters = false;
  final Set<String> _handledCallIds = {};

  /// Optional Mesh TCP fallback sender when UDP is unreachable or multi-hop.
  Future<void> Function(String peerUsername, Uint8List pcmBytes)?
      onSendTcpVoicePcm;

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

  void setOutgoingRinging({
    required String callId,
    required String peerUsername,
    required String peerDisplayName,
    String peerAvatarBase64 = '',
    required String? peerIp,
  }) {
    _state = VoiceCallState(
      phase: VoiceCallPhase.outgoingRinging,
      callId: callId,
      peerUsername: peerUsername,
      peerDisplayName: peerDisplayName,
      peerAvatarBase64: peerAvatarBase64,
      peerIp: peerIp,
      peerUdpPort: defaultVoiceUdpPort,
      statusNote: 'Calling @$peerUsername over Wi-Fi...',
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
  }) {
    if (_state.phase != VoiceCallPhase.idle) return;
    if (callId.isNotEmpty && _handledCallIds.contains(callId)) return;
    if (callId.isNotEmpty) {
      _handledCallIds.add(callId);
      if (_handledCallIds.length > 64) {
        _handledCallIds.remove(_handledCallIds.first);
      }
    }
    _state = VoiceCallState(
      phase: VoiceCallPhase.incomingRinging,
      callId: callId,
      peerUsername: peerUsername,
      peerDisplayName: peerDisplayName,
      peerAvatarBase64: peerAvatarBase64,
      peerIp: peerIp,
      peerUdpPort: peerUdpPort > 0 ? peerUdpPort : defaultVoiceUdpPort,
      statusNote: 'Incoming Wi-Fi Voice Call',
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
  }) async {
    if (_state.phase == VoiceCallPhase.active) return;
    await _stopAllTones();

    final resolvedIp = (remoteIp != null && remoteIp.isNotEmpty)
        ? remoteIp
        : _state.peerIp;
    final resolvedPort = remotePort > 0 ? remotePort : _state.peerUdpPort;

    _callStartedAt = DateTime.now();
    _seq = 0;
    _state = _state.copyWith(
      phase: VoiceCallPhase.active,
      peerIp: resolvedIp,
      peerUdpPort: resolvedPort,
      durationSeconds: 0,
      packetsSent: 0,
      packetsReceived: 0,
      statusNote: resolvedIp != null
          ? 'Connected ($resolvedIp)'
          : 'Connected (Mesh Voice)',
    );
    notifyListeners();

    await ensureSocketBound();
    await PlatformBridge.startAudioPlayer(sampleRate: sampleRate);
    await PlatformBridge.setSpeakerphone(_state.isSpeakerOn);

    _startDurationTimer();
    _startUdpHolePunch();
    await _startMicrophoneCapture();
  }

  void receiveFallbackVoicePcm(Uint8List pcmBytes) {
    if (_state.phase != VoiceCallPhase.active || pcmBytes.isEmpty) return;
    PlatformBridge.writeAudioPcm(pcmBytes);
    _state = _state.copyWith(packetsReceived: _state.packetsReceived + 1);
    _dirtyCounters = true;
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

  Future<void> endCall([String reason = '']) async {
    await _stopAllTones();
    _durationTimer?.cancel();
    _durationTimer = null;
    _punchTimer?.cancel();
    _punchTimer = null;
    _callStartedAt = null;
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
      _state = _state.copyWith(durationSeconds: _state.durationSeconds + 1);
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
        if (bd.getInt32(0, Endian.big) != _voiceMagic) continue;

        if (_state.phase != VoiceCallPhase.active) continue;

        // Learn peer UDP endpoint from incoming voice packet when missing or port differs
        final remoteAddr = dg.address.address;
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
          final pcm = Uint8List.sublistView(dg.data, _headerBytes);
          PlatformBridge.writeAudioPcm(pcm);
          _state = _state.copyWith(packetsReceived: _state.packetsReceived + 1);
          _dirtyCounters = true;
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
      var udpAttempted = false;
      if (targetIp != null && targetIp.isNotEmpty && socket != null) {
        final frame = Uint8List(_headerBytes + payload.length);
        final bd = ByteData.sublistView(frame, 0, _headerBytes);
        bd.setInt32(0, _voiceMagic, Endian.big);
        bd.setInt32(4, _seq++, Endian.big);
        frame.setRange(_headerBytes, frame.length, payload);
        try {
          socket.send(frame, InternetAddress(targetIp), _state.peerUdpPort);
          udpAttempted = true;
        } catch (_) {}
      }

      // Automatic TCP/Mesh fallback if UDP hasn't received audio yet (e.g. strict Linux firewall or relay)
      final startedAt = _callStartedAt;
      final useTcpFallback = targetIp == null ||
          targetIp.isEmpty ||
          (_state.packetsReceived == 0 &&
              startedAt != null &&
              DateTime.now().difference(startedAt).inMilliseconds > 1200);

      if (useTcpFallback && onSendTcpVoicePcm != null) {
        unawaited(onSendTcpVoicePcm!.call(_state.peerUsername, payload));
      }

      if (udpAttempted || useTcpFallback) {
        _state = _state.copyWith(packetsSent: _state.packetsSent + 1);
        _dirtyCounters = true;
      }
    });

    await PlatformBridge.startMic(sampleRate: sampleRate);
    if (_dirtyCounters) {
      notifyListeners();
    }
  }
}
