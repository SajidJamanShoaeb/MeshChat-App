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
  static const int defaultVoiceUdpPort = 45460;
  static const int legacyVoiceUdpPort = 45457;
  static const List<int> voiceUdpFallbackPorts = [45460, 0];
  static const int sampleRate = 16000;
  static const int pcmFrameBytes = 640; // 20ms @ 16kHz 16-bit mono (50 pkt/s)
  static const int _voiceMagic = 0x4D564331; // "MVC1"
  static const int _videoMagic = 0x4D435632; // "MCV2"
  static const int _headerBytes = 12; // magic(4) + seq(4) + timestampMs(4)
  static const int _videoHeaderBytes = 8; // magic(4) + seq(4)
  // Hard 2-frame (40ms) drop-oldest ring buffer so delay can never build up.
  static const int _maxJitterFrames = 2;
  static const int _targetAfterOverflow = 1;
  static const int maxGroupCallHops = 2;

  VoiceCallState _state = const VoiceCallState();
  VoiceCallState get state => _state;
  bool get isAudioUdpActive => _nativeVoiceActive || _udpSocket != null;
  int get boundVoicePort => _nativeVoiceActive
      ? _nativeVoicePort
      : (_udpSocket?.port ?? defaultVoiceUdpPort);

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

  void Function(bool isActive)? onCallActiveChanged;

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
  int _lastPlayedSeq = -1;
  int _droppedPackets = 0;
  bool _nativeVoiceActive = false;
  int _nativeVoicePort = defaultVoiceUdpPort;
  bool _tonePlayerActive = false;
  int _toneSampleIdx = 0;
  DateTime? _lastVideoReceivedAt;
  int _seq = 0;
  bool _dirtyCounters = false;
  final Set<String> _handledCallIds = {};
  final List<({String ip, int port})> _groupEndpoints = [];
  final LinkedHashSet<String> _seenGroupAudioKeys = LinkedHashSet<String>();

  Uint8List _buildMvc1Packet(int seq, Uint8List? pcm) {
    final payloadLen = pcm?.length ?? 0;
    final packet = Uint8List(_headerBytes + payloadLen);
    final bd = ByteData.sublistView(packet, 0, _headerBytes);
    final tsMs = DateTime.now().millisecondsSinceEpoch & 0xFFFFFFFF;
    bd.setUint32(0, _voiceMagic, Endian.big);
    bd.setUint32(4, seq & 0xFFFFFFFF, Endian.big);
    bd.setUint32(8, tsMs, Endian.big);
    if (pcm != null && payloadLen > 0) {
      packet.setRange(_headerBytes, packet.length, pcm);
    }
    return packet;
  }

  Future<int> ensureSocketBound() async {
    if (Platform.isAndroid) {
      // On Android, NativeVoiceUdpEngine exclusively binds port 45460.
      return _nativeVoicePort;
    }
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

  void setGroupCallActive({
    required String callId,
    required String groupId,
    required String groupName,
    required List<({String ip, int port})> endpoints,
    String statusNote = '',
  }) {
    _groupEndpoints
      ..clear()
      ..addAll(endpoints);
    _seenGroupAudioKeys.clear();
    final primary = endpoints.isNotEmpty ? endpoints.first : null;
    _state = VoiceCallState(
      phase: VoiceCallPhase.outgoingRinging,
      callId: callId,
      peerUsername: 'group:$groupId',
      peerDisplayName: groupName,
      peerIp: primary?.ip,
      peerUdpPort: primary?.port ?? defaultVoiceUdpPort,
      isGroupCall: true,
      groupId: groupId,
      maxGroupCallHops: maxGroupCallHops,
      hopCount: 1,
      queueDepth: 0,
      queueCapacity: _maxJitterFrames,
      droppedPackets: 0,
      statusNote: statusNote.isNotEmpty
          ? statusNote
          : 'Group call active (max $maxGroupCallHops hops)',
    );
    notifyListeners();
    unawaited(
      startActiveCall(
        remoteIp: primary?.ip,
        remotePort: primary?.port ?? defaultVoiceUdpPort,
        isVideoCall: false,
        isBleFallback: false,
      ),
    );
  }

  void updateGroupEndpoints(List<({String ip, int port})> endpoints) {
    _groupEndpoints
      ..clear()
      ..addAll(endpoints);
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
      queueDepth: 0,
      queueCapacity: _maxJitterFrames,
      droppedPackets: 0,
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
      queueDepth: 0,
      queueCapacity: _maxJitterFrames,
      droppedPackets: 0,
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
          ? 'Connected (UDP:$defaultVoiceUdpPort • $ip:$nextPort)'
          : _state.statusNote,
    );
    if (_state.phase == VoiceCallPhase.active) {
      if (_nativeVoiceActive) {
        unawaited(
          PlatformBridge.updateNativeVoiceEndpoint(
            targetIp: ip,
            targetPort: nextPort,
          ),
        );
      } else {
        _startUdpHolePunch();
      }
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
              ? 'Connected (UDP:$defaultVoiceUdpPort • $nextIp:$nextPort)'
              : _state.statusNote,
        );
        if (nextIp != null && nextIp.isNotEmpty && !_state.isMultiHopRelay) {
          if (_nativeVoiceActive) {
            unawaited(
              PlatformBridge.updateNativeVoiceEndpoint(
                targetIp: nextIp,
                targetPort: nextPort,
              ),
            );
          } else {
            _startUdpHolePunch();
          }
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
    final resolvedPort = remotePort > 0
        ? remotePort
        : (_state.peerUdpPort > 0 ? _state.peerUdpPort : defaultVoiceUdpPort);
    final videoMode = isVideoCall ?? _state.isVideoCall;

    _lastVideoReceivedAt = null;
    _seq = 0;
    _pcmAccumBuf.clear();
    _bleAudioBatchBuf.clear();
    _bleBatchStartSeq = 0;
    _resetJitterBuffer();
    // Transition phase synchronously before awaiting tone/audio setup so duplicate
    // CALL_ACCEPT events never race or leave ringing active.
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
      queueDepth: 0,
      queueCapacity: _maxJitterFrames,
      droppedPackets: 0,
      statusNote: hasWifiIp
          ? 'Connected (UDP:$defaultVoiceUdpPort • $resolvedIp:$resolvedPort)'
          : resolvedMultiHop
              ? 'Waiting for direct UDP:$defaultVoiceUdpPort route...'
              : 'Waiting for Wi-Fi UDP:$defaultVoiceUdpPort path...',
    );
    onCallActiveChanged?.call(true);
    notifyListeners();

    await _stopAllTones();
    if (_state.phase != VoiceCallPhase.active) return;

    if (Platform.isAndroid) {
      // Zero-lag Kotlin URGENT_AUDIO engine owns port 45460, ring buffer, AudioRecord & AudioTrack.
      final boundPort = await PlatformBridge.startNativeVoiceUdp(
        targetIp: resolvedIp,
        targetPort: resolvedPort,
        sampleRate: sampleRate,
        isSpeakerOn: _state.isSpeakerOn,
        isMuted: _state.isMuted,
      );
      _nativeVoiceActive = boundPort > 0;
      if (boundPort > 0) {
        _nativeVoicePort = boundPort;
      }
      _startGsmCallListener();
      _startDurationTimer();
      if (videoMode && _state.isCameraOn) {
        await _startVideoCapture();
      }
      return;
    }

    // Desktop (Linux / Windows): dedicated RawDatagramSocket on 45460 + persistent player.
    await ensureSocketBound();
    await PlatformBridge.startAudioPlayer(sampleRate: sampleRate);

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
                  ? 'Connected (UDP:$defaultVoiceUdpPort • ${_state.peerIp}:${_state.peerUdpPort})'
                  : 'Waiting for Wi-Fi UDP:$defaultVoiceUdpPort path...'),
    );
    if (_nativeVoiceActive) {
      unawaited(PlatformBridge.setNativeVoicePaused(paused));
      if (!paused) {
        unawaited(PlatformBridge.setNativeVoiceSpeaker(_state.isSpeakerOn));
      }
    } else if (!paused && Platform.isAndroid) {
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
    // Live voice strictly uses dedicated binary UDP port 45460 — never JSON/BLE relay.
    if (!isVideoFrame || payload.isEmpty) return;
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
          isVideoCall: true,
          isMultiHopRelay: true,
          hopCount: _state.hopCount,
        ),
      );
    } else if (_state.phase != VoiceCallPhase.active) {
      return;
    }
    _lastVideoReceivedAt = DateTime.now();
    remoteVideoFrame.value = Uint8List.fromList(payload);
    _state = _state.copyWith(
      videoFramesReceived: _state.videoFramesReceived + 1,
      isLowBandwidthAudioOnly: false,
    );
    _dirtyCounters = true;
  }

  void _resetJitterBuffer() {
    _jitterPlayoutTimer?.cancel();
    _jitterPlayoutTimer = null;
    _voiceJitterBuffer.clear();
    _lastPlayedSeq = -1;
    _droppedPackets = 0;
  }

  void _enqueueVoiceJitterFrame(int seq, Uint8List payload) {
    if (payload.isEmpty) return;
    final uSeq = seq & 0xFFFFFFFF;
    // Drop late / out-of-order / already-played frames immediately.
    if (_lastPlayedSeq >= 0 && uSeq <= _lastPlayedSeq) {
      _droppedPackets++;
      return;
    }
    if (_voiceJitterBuffer.containsKey(uSeq)) {
      _droppedPackets++;
      return;
    }
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    _voiceJitterBuffer[uSeq] =
        _TimedVoiceFrame(Uint8List.fromList(payload), nowMs);
    // Hard drop-oldest cap: if queue exceeds 3 frames (60ms), immediately discard
    // oldest frames down to the newest 2 frames so latency can never grow.
    if (_voiceJitterBuffer.length > _maxJitterFrames) {
      while (_voiceJitterBuffer.length > _targetAfterOverflow) {
        final oldestSeq = _voiceJitterBuffer.firstKey();
        if (oldestSeq == null) break;
        _voiceJitterBuffer.remove(oldestSeq);
        _droppedPackets++;
      }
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
      if (_state.isPausedForGsmCall) {
        _voiceJitterBuffer.clear();
        _lastPlayedSeq = -1;
        return;
      }
      if (_voiceJitterBuffer.isEmpty) return;
      if (_voiceJitterBuffer.length > _maxJitterFrames) {
        while (_voiceJitterBuffer.length > _targetAfterOverflow) {
          final oldestSeq = _voiceJitterBuffer.firstKey();
          if (oldestSeq == null) break;
          _voiceJitterBuffer.remove(oldestSeq);
          _droppedPackets++;
        }
      }
      final playSeq = _voiceJitterBuffer.firstKey()!;
      final frame = _voiceJitterBuffer.remove(playSeq)!;
      _lastPlayedSeq = playSeq;
      unawaited(PlatformBridge.writeAudioPcm(frame.pcm));
    });
  }

  void toggleMute() {
    final next = !_state.isMuted;
    _state = _state.copyWith(isMuted: next);
    if (_nativeVoiceActive) {
      unawaited(PlatformBridge.setNativeVoiceMuted(next));
    }
    notifyListeners();
  }

  Future<void> toggleSpeaker() async {
    final next = !_state.isSpeakerOn;
    _state = _state.copyWith(isSpeakerOn: next);
    notifyListeners();
    if (_nativeVoiceActive) {
      await PlatformBridge.setNativeVoiceSpeaker(next);
    } else {
      await PlatformBridge.setSpeakerphone(next);
    }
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
    _groupEndpoints.clear();
    _seenGroupAudioKeys.clear();
    _resetJitterBuffer();
    _lastVideoReceivedAt = null;

    if (_nativeVoiceActive || Platform.isAndroid) {
      _nativeVoiceActive = false;
      _nativeVoicePort = defaultVoiceUdpPort;
      await PlatformBridge.stopNativeVoiceUdp();
    }

    await _micSub?.cancel();
    _micSub = null;
    if (!Platform.isAndroid) {
      await PlatformBridge.stopMic();
      await PlatformBridge.stopAudioPlayer();
    }

    await _udpSub?.cancel();
    _udpSub = null;
    _udpSocket?.close();
    _udpSocket = null;

    _state = VoiceCallState(statusNote: reason);
    onCallActiveChanged?.call(false);
    notifyListeners();
  }

  void _startDurationTimer() {
    _durationTimer?.cancel();
    _durationTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_state.phase != VoiceCallPhase.active) return;
      _dirtyCounters = false;

      if (_nativeVoiceActive) {
        unawaited(() async {
          final stats = await PlatformBridge.getNativeVoiceStats();
          if (_state.phase != VoiceCallPhase.active || !_nativeVoiceActive) {
            return;
          }
          final tx = (stats['packetsSent'] as num?)?.toInt() ?? _state.packetsSent;
          final rx = (stats['packetsReceived'] as num?)?.toInt() ?? _state.packetsReceived;
          final qDepth = (stats['queueDepth'] as num?)?.toInt() ?? 0;
          final qCap = (stats['queueCapacity'] as num?)?.toInt() ?? _maxJitterFrames;
          final dropped = (stats['droppedPackets'] as num?)?.toInt() ?? 0;
          _state = _state.copyWith(
            durationSeconds: _state.durationSeconds + 1,
            packetsSent: tx,
            packetsReceived: rx,
            queueDepth: qDepth,
            queueCapacity: qCap,
            droppedPackets: dropped,
            isLowBandwidthAudioOnly: _computeLowBandwidthFlag(),
          );
          notifyListeners();
        }());
        return;
      }

      _state = _state.copyWith(
        durationSeconds: _state.durationSeconds + 1,
        queueDepth: _voiceJitterBuffer.length,
        queueCapacity: _maxJitterFrames,
        droppedPackets: _droppedPackets,
        isLowBandwidthAudioOnly: _computeLowBandwidthFlag(),
      );
      notifyListeners();
    });
  }

  bool _computeLowBandwidthFlag() {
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
    return lowBw;
  }

  void _startUdpHolePunch() {
    if (_nativeVoiceActive) return;
    _punchTimer?.cancel();
    _sendUdpKeepalive();
    _punchTimer = Timer.periodic(const Duration(milliseconds: 500), (_) {
      if (_state.phase != VoiceCallPhase.active || _nativeVoiceActive) {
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
    final targetPort = _state.peerUdpPort > 0
        ? _state.peerUdpPort
        : defaultVoiceUdpPort;
    final header = _buildMvc1Packet(0, null);
    try {
      _udpSocket?.send(header, InternetAddress(targetIp), targetPort);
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
        tryIngestUdpDatagram(
          dg.data,
          dg.address.address,
          dg.port,
          fromDedicatedSocket: true,
        );
      }
    });
  }

  bool tryIngestUdpDatagram(
    Uint8List data,
    String remoteAddr,
    int remotePort, {
    bool fromDedicatedSocket = false,
  }) {
    if (data.length < _videoHeaderBytes) return false;
    final magic = ByteData.sublistView(data, 0, 4).getUint32(0, Endian.big);
    if (magic == _voiceMagic) {
      // Strictly keep MVC1 voice audio isolated on dedicated port 45460.
      if (!fromDedicatedSocket || data.length < _headerBytes) return true;
      final packetSeq =
          ByteData.sublistView(data, 4, 8).getUint32(0, Endian.big);
      if (_state.phase == VoiceCallPhase.outgoingRinging) {
        unawaited(
          startActiveCall(
            remoteIp: remoteAddr,
            remotePort: remotePort > 0 ? remotePort : _state.peerUdpPort,
            isBleFallback: false,
          ),
        );
      } else if (_state.phase != VoiceCallPhase.active) {
        return true;
      }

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
          statusNote: 'Connected (UDP:$defaultVoiceUdpPort • $resolvedIp:$resolvedPort)',
        );
      }

      if (data.length > _headerBytes) {
        if (_state.isGroupCall) {
          final frameKey = '$remoteAddr:$packetSeq';
          if (!_seenGroupAudioKeys.add(frameKey)) {
            _droppedPackets++;
            return true;
          }
          if (_seenGroupAudioKeys.length > 256) {
            _seenGroupAudioKeys.remove(_seenGroupAudioKeys.first);
          }
        }
        final payload = Uint8List.sublistView(data, _headerBytes);
        if (!_state.isPausedForGsmCall) {
          _enqueueVoiceJitterFrame(packetSeq, payload);
        }
      }
      _state = _state.copyWith(packetsReceived: _state.packetsReceived + 1);
      _dirtyCounters = true;
      return true;
    }

    if (magic != _videoMagic) return false;
    if (_state.phase == VoiceCallPhase.outgoingRinging) {
      unawaited(
        startActiveCall(
          remoteIp: remoteAddr,
          remotePort: remotePort > 0 ? remotePort : _state.peerUdpPort,
          isVideoCall: true,
          isBleFallback: false,
        ),
      );
    } else if (_state.phase != VoiceCallPhase.active) {
      return true;
    }

    if (data.length > _videoHeaderBytes) {
      final payload = Uint8List.sublistView(data, _videoHeaderBytes);
      _lastVideoReceivedAt = DateTime.now();
      remoteVideoFrame.value = Uint8List.fromList(payload);
      _state = _state.copyWith(
        videoFramesReceived: _state.videoFramesReceived + 1,
        isLowBandwidthAudioOnly: false,
      );
      _dirtyCounters = true;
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

        final targetIp = _state.peerIp;
        // Strict dedicated raw binary UDP on port 45460 — zero JSON, zero Base64, zero fallback.
        if (_state.isGroupCall && _groupEndpoints.isNotEmpty) {
          final frame = _buildMvc1Packet(seqNum, payload);
          var anySent = false;
          for (final ep in _groupEndpoints.toList()) {
            try {
              final sentBytes = _udpSocket?.send(
                    frame,
                    InternetAddress(ep.ip),
                    ep.port > 0 ? ep.port : defaultVoiceUdpPort,
                  ) ??
                  0;
              if (sentBytes > 0) anySent = true;
            } catch (_) {}
          }
          if (anySent) {
            _state = _state.copyWith(
              packetsSent: _state.packetsSent + 1,
              isBleFallback: false,
            );
            _dirtyCounters = true;
          }
        } else if (targetIp != null && targetIp.isNotEmpty) {
          final targetPort = _state.peerUdpPort > 0
              ? _state.peerUdpPort
              : defaultVoiceUdpPort;
          final frame = _buildMvc1Packet(seqNum, payload);
          try {
            final sentBytes = _udpSocket?.send(
                  frame,
                  InternetAddress(targetIp),
                  targetPort,
                ) ??
                0;
            if (sentBytes > 0) {
              _state = _state.copyWith(
                packetsSent: _state.packetsSent + 1,
                isBleFallback: false,
              );
              _dirtyCounters = true;
            }
          } catch (_) {}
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
          final frame = Uint8List(_videoHeaderBytes + jpegBytes.length);
          final bd = ByteData.sublistView(frame, 0, _videoHeaderBytes);
          bd.setUint32(0, _videoMagic, Endian.big);
          bd.setUint32(4, _seq++, Endian.big);
          frame.setRange(_videoHeaderBytes, frame.length, jpegBytes);
          // Send MCV2 video on signaling socket (port 45456) so voice UDP 45460 stays isolated.
          final sentViaMeshUdp =
              onSendUdpDatagram?.call(frame, targetIp, 45456) ?? false;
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
