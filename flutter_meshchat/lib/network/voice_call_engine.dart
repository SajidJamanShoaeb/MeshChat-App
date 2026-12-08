import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:record/record.dart';

import '../models/mesh_models.dart';
import 'platform_bridge.dart';

class VoiceCallEngine extends ChangeNotifier {
  static const int defaultVoiceUdpPort = 48212;
  static const int sampleRate = 16000;
  static const int _voiceMagic = 0x4D435631; // "MCV1"
  static const int _headerBytes = 8;

  VoiceCallState _state = const VoiceCallState();
  VoiceCallState get state => _state;

  RawDatagramSocket? _udpSocket;
  AudioRecorder? _recorder;
  StreamSubscription<Uint8List>? _micSub;
  Timer? _durationTimer;
  int _seq = 0;

  Future<int> ensureSocketBound() async {
    if (_udpSocket != null) return _udpSocket!.port;
    try {
      _udpSocket = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        defaultVoiceUdpPort,
      );
    } catch (_) {
      _udpSocket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    }
    return _udpSocket!.port;
  }

  void setOutgoingRinging({
    required String callId,
    required String peerUsername,
    required String peerDisplayName,
    required String? peerIp,
  }) {
    _state = VoiceCallState(
      phase: VoiceCallPhase.outgoingRinging,
      callId: callId,
      peerUsername: peerUsername,
      peerDisplayName: peerDisplayName,
      peerIp: peerIp,
      statusNote: 'Calling @$peerUsername over Wi-Fi...',
    );
    notifyListeners();
  }

  void setIncomingRinging({
    required String callId,
    required String peerUsername,
    required String peerDisplayName,
    required String? peerIp,
    required int peerUdpPort,
  }) {
    if (_state.phase != VoiceCallPhase.idle) return;
    _state = VoiceCallState(
      phase: VoiceCallPhase.incomingRinging,
      callId: callId,
      peerUsername: peerUsername,
      peerDisplayName: peerDisplayName,
      peerIp: peerIp,
      peerUdpPort: peerUdpPort > 0 ? peerUdpPort : defaultVoiceUdpPort,
      statusNote: 'Incoming Wi-Fi Voice Call',
    );
    notifyListeners();
  }

  Future<void> startActiveCall({
    required String? remoteIp,
    required int remotePort,
  }) async {
    final resolvedIp = remoteIp ?? _state.peerIp;
    final resolvedPort = remotePort > 0 ? remotePort : _state.peerUdpPort;

    _state = _state.copyWith(
      phase: VoiceCallPhase.active,
      peerIp: resolvedIp,
      peerUdpPort: resolvedPort,
      durationSeconds: 0,
      packetsSent: 0,
      packetsReceived: 0,
      statusNote: resolvedIp != null
          ? 'Connected ($resolvedIp)'
          : 'Connected (awaiting UDP packet)',
    );
    notifyListeners();

    await ensureSocketBound();
    await PlatformBridge.startAudioPlayer(sampleRate: sampleRate);
    await PlatformBridge.setSpeakerphone(_state.isSpeakerOn);

    _startDurationTimer();
    _listenUdpAudio();
    await _startMicrophoneCapture();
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
    _durationTimer?.cancel();
    _durationTimer = null;
    await _micSub?.cancel();
    _micSub = null;
    await _recorder?.stop();
    await _recorder?.dispose();
    _recorder = null;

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
      _state = _state.copyWith(durationSeconds: _state.durationSeconds + 1);
      notifyListeners();
    });
  }

  void _listenUdpAudio() {
    final socket = _udpSocket;
    if (socket == null) return;
    socket.listen((event) {
      if (event != RawSocketEvent.read || _state.phase != VoiceCallPhase.active) {
        return;
      }
      final dg = socket.receive();
      if (dg == null || dg.data.length <= _headerBytes) return;
      final bd = ByteData.sublistView(dg.data, 0, _headerBytes);
      if (bd.getInt32(0, Endian.big) != _voiceMagic) return;

      final pcm = Uint8List.sublistView(dg.data, _headerBytes);
      PlatformBridge.writeAudioPcm(pcm);
      _state = _state.copyWith(
        packetsReceived: _state.packetsReceived + 1,
        peerIp: _state.peerIp ?? dg.address.address,
        peerUdpPort: _state.peerIp == null ? dg.port : _state.peerUdpPort,
      );
      notifyListeners();
    });
  }

  Future<void> _startMicrophoneCapture() async {
    final hasMic = await PlatformBridge.requestMicrophonePermission();
    if (!hasMic) {
      _state = _state.copyWith(statusNote: 'Microphone permission needed');
      notifyListeners();
      return;
    }

    _recorder = AudioRecorder();
    final stream = await _recorder!.startStream(
      const RecordConfig(
        encoder: AudioEncoder.pcm16bits,
        sampleRate: sampleRate,
        numChannels: 1,
      ),
    );

    _micSub = stream.listen((pcmBytes) {
      if (_state.phase != VoiceCallPhase.active) return;
      final targetIp = _state.peerIp;
      final socket = _udpSocket;
      if (targetIp == null || socket == null) return;

      final payload = _state.isMuted
          ? Uint8List(pcmBytes.length)
          : pcmBytes;
      final frame = Uint8List(_headerBytes + payload.length);
      final bd = ByteData.sublistView(frame, 0, _headerBytes);
      bd.setInt32(0, _voiceMagic, Endian.big);
      bd.setInt32(4, _seq++, Endian.big);
      frame.setRange(_headerBytes, frame.length, payload);

      try {
        socket.send(frame, InternetAddress(targetIp), _state.peerUdpPort);
        _state = _state.copyWith(packetsSent: _state.packetsSent + 1);
      } catch (_) {
        // Ignore transient UDP socket errors
      }
    });
  }
}
