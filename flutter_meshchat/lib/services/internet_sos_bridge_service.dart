import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import '../models/mesh_models.dart';

/// Emergency-Only Internet SOS Gateway Bridge.
///
/// Strictly bridges signed [MeshPacketType.sosAlert] and [MeshPacketType.sosStop]
/// packets across disconnected offline meshes whenever any cluster phone has
/// mobile data or Wi-Fi internet access. Normal chats, media, and peer lists
/// are NEVER transmitted over the internet.
class InternetSosBridgeService {
  static const String emergencyMqttTopic = 'meshchat/v1/emergency/sos_alert';
  static const List<String> _brokerEndpoints = [
    'wss://broker.hivemq.com:8884/mqtt',
    'wss://broker.emqx.io:8084/mqtt',
  ];

  final void Function(MeshPacket packet) onRemoteSosPacket;
  final void Function(String message)? onTelemetry;

  InternetSosBridgeService({
    required this.onRemoteSosPacket,
    this.onTelemetry,
  });

  bool _enabled = false;
  bool _connected = false;
  bool _connecting = false;
  String _clientId = '';
  int _brokerIndex = 0;
  int _nextMsgId = 1;
  int _backoffSec = 6;
  WebSocket? _ws;
  StreamSubscription<dynamic>? _wsSub;
  Timer? _pingTimer;
  Timer? _reconnectTimer;
  final BytesBuilder _rxBuffer = BytesBuilder(copy: false);
  final ListQueue<MeshPacket> _pendingPublishQueue = ListQueue();
  final Set<String> _publishedPacketIds = {};

  bool get isEnabled => _enabled;
  bool get isConnected => _connected;

  void configure({
    required bool enabled,
    required String localDeviceId,
  }) {
    if (_clientId.isEmpty) {
      final cleanId = localDeviceId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '');
      _clientId = cleanId.isNotEmpty
          ? 'mc_${cleanId.toLowerCase()}'
          : 'mc_${DateTime.now().millisecondsSinceEpoch}';
    }
    if (_enabled == enabled) {
      if (enabled && !_connected && !_connecting && _reconnectTimer == null) {
        _scheduleConnect(delaySec: 1);
      }
      return;
    }
    _enabled = enabled;
    if (enabled) {
      _backoffSec = 5;
      _scheduleConnect(delaySec: 1);
    } else {
      unawaited(disconnect());
    }
  }

  Future<void> disconnect() async {
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _pingTimer?.cancel();
    _pingTimer = null;
    _connected = false;
    _connecting = false;
    _rxBuffer.clear();
    await _wsSub?.cancel();
    _wsSub = null;
    try {
      await _ws?.close();
    } catch (_) {}
    _ws = null;
  }

  Future<void> publishSosPacket(MeshPacket packet) async {
    if (!_enabled) return;
    // Strict security gate: ONLY SOS_ALERT and SOS_STOP may cross the internet bridge.
    if (packet.type != MeshPacketType.sosAlert &&
        packet.type != MeshPacketType.sosStop) {
      return;
    }
    if (_publishedPacketIds.contains(packet.packetId)) return;
    _rememberPublished(packet.packetId);

    if (!_connected || _ws == null) {
      if (_pendingPublishQueue.length >= 24) {
        _pendingPublishQueue.removeFirst();
      }
      _pendingPublishQueue.addLast(packet);
      if (!_connecting && _reconnectTimer == null) {
        _scheduleConnect(delaySec: 1);
      }
      return;
    }
    _sendMqttPublish(packet);
  }

  void _rememberPublished(String id) {
    _publishedPacketIds.add(id);
    if (_publishedPacketIds.length > 400) {
      _publishedPacketIds.remove(_publishedPacketIds.first);
    }
  }

  void _scheduleConnect({int? delaySec}) {
    _reconnectTimer?.cancel();
    if (!_enabled) return;
    final waitSec = delaySec ?? _backoffSec;
    _reconnectTimer = Timer(Duration(seconds: waitSec), () {
      _reconnectTimer = null;
      unawaited(_connectNow());
    });
  }

  Future<void> _connectNow() async {
    if (!_enabled || _connecting || _connected) return;
    _connecting = true;
    try {
      final url = _brokerEndpoints[_brokerIndex % _brokerEndpoints.length];
      final ws = await WebSocket.connect(
        url,
        protocols: const ['mqtt'],
      ).timeout(const Duration(seconds: 7));
      if (!_enabled) {
        await ws.close();
        return;
      }
      ws.pingInterval = const Duration(seconds: 30);
      _ws = ws;
      _rxBuffer.clear();

      _wsSub = ws.listen(
        _onWebSocketData,
        onDone: _handleSocketClosed,
        onError: (_) => _handleSocketClosed(),
        cancelOnError: true,
      );

      ws.add(_encodeMqttConnect(_clientId));
    } catch (_) {
      _brokerIndex = (_brokerIndex + 1) % _brokerEndpoints.length;
      _backoffSec = math.min(_backoffSec * 2, 90);
      _connected = false;
      _scheduleConnect(delaySec: _backoffSec);
    } finally {
      _connecting = false;
    }
  }

  void _handleSocketClosed() {
    _connected = false;
    _pingTimer?.cancel();
    _pingTimer = null;
    _ws = null;
    _rxBuffer.clear();
    if (_enabled) {
      _brokerIndex = (_brokerIndex + 1) % _brokerEndpoints.length;
      _backoffSec = math.min(_backoffSec * 2, 90);
      _scheduleConnect(delaySec: _backoffSec);
    }
  }

  void _onWebSocketData(dynamic raw) {
    if (raw is List<int>) {
      _rxBuffer.add(raw);
      _parseIncomingMqttPackets();
    }
  }

  void _parseIncomingMqttPackets() {
    while (true) {
      final data = _rxBuffer.toBytes();
      if (data.length < 2) break;
      final firstByte = data[0];
      final packetType = (firstByte >> 4) & 0x0F;

      var multiplier = 1;
      var remainingLen = 0;
      var headerIdx = 1;
      var completeVarint = false;
      while (headerIdx < data.length && headerIdx <= 4) {
        final encodedByte = data[headerIdx++];
        remainingLen += (encodedByte & 0x7F) * multiplier;
        if ((encodedByte & 0x80) == 0) {
          completeVarint = true;
          break;
        }
        multiplier *= 128;
      }
      if (!completeVarint) break;
      final totalLen = headerIdx + remainingLen;
      if (data.length < totalLen) break;

      final payload = Uint8List.sublistView(data, headerIdx, totalLen);
      final remainder = data.length > totalLen
          ? Uint8List.sublistView(data, totalLen)
          : Uint8List(0);
      _rxBuffer.clear();
      if (remainder.isNotEmpty) {
        _rxBuffer.add(remainder);
      }

      if (packetType == 2 && payload.length >= 2) {
        // CONNACK
        final returnCode = payload[1];
        if (returnCode == 0) {
          _connected = true;
          _backoffSec = 6;
          _ws?.add(_encodeMqttSubscribe(emergencyMqttTopic));
          _startPingTimer();
          onTelemetry?.call('Emergency Internet SOS Bridge connected');
          while (_pendingPublishQueue.isNotEmpty && _connected) {
            _sendMqttPublish(_pendingPublishQueue.removeFirst());
          }
        } else {
          _handleSocketClosed();
        }
      } else if (packetType == 3) {
        // PUBLISH
        final qos = (firstByte >> 1) & 0x03;
        _handleMqttPublishPayload(payload, qos);
      } else if (packetType == 13) {
        // PINGRESP
      }
    }
  }

  void _handleMqttPublishPayload(Uint8List payload, int qos) {
    if (payload.length < 2) return;
    final topicLen = (payload[0] << 8) | payload[1];
    var idx = 2 + topicLen;
    if (idx > payload.length) return;
    final topic = utf8.decode(
      Uint8List.sublistView(payload, 2, idx),
      allowMalformed: true,
    );
    if (topic != emergencyMqttTopic) return;
    if (qos > 0) {
      idx += 2;
      if (idx > payload.length) return;
    }
    final jsonStr = utf8.decode(
      Uint8List.sublistView(payload, idx),
      allowMalformed: true,
    );
    try {
      final decoded = jsonDecode(jsonStr);
      if (decoded is! Map) return;
      final rawPkt = decoded['pkt'] is Map
          ? (decoded['pkt'] as Map).cast<String, dynamic>()
          : decoded.cast<String, dynamic>();
      final pkt = MeshPacket.fromJson(rawPkt);
      if (pkt == null) return;
      // Strict privacy guard: NEVER accept non-SOS packets from internet bridge.
      if (pkt.type != MeshPacketType.sosAlert &&
          pkt.type != MeshPacketType.sosStop) {
        return;
      }
      _rememberPublished(pkt.packetId);
      onRemoteSosPacket(pkt);
    } catch (_) {}
  }

  void _startPingTimer() {
    _pingTimer?.cancel();
    _pingTimer = Timer.periodic(const Duration(seconds: 40), (_) {
      try {
        _ws?.add(Uint8List.fromList([0xC0, 0x00])); // PINGREQ
      } catch (_) {}
    });
  }

  void _sendMqttPublish(MeshPacket packet) {
    try {
      final envelope = jsonEncode({
        'bridge': 'meshchat_sos_v1',
        'pkt': packet.toJson(),
      });
      _ws?.add(_encodeMqttPublish(emergencyMqttTopic, utf8.encode(envelope)));
    } catch (_) {}
  }

  Uint8List _encodeMqttConnect(String clientId) {
    final varHeaderAndPayload = BytesBuilder()
      // Protocol Name "MQTT", Level 4 (3.1.1), Flags 0x02 (CleanSession), KeepAlive 60s
      ..add([0x00, 0x04, 0x4D, 0x51, 0x54, 0x54, 0x04, 0x02, 0x00, 0x3C]);
    _writeMqttString(varHeaderAndPayload, clientId);
    final body = varHeaderAndPayload.toBytes();
    final out = BytesBuilder()..addByte(0x10);
    _writeRemainingLength(out, body.length);
    out.add(body);
    return out.toBytes();
  }

  Uint8List _encodeMqttSubscribe(String topic) {
    final msgId = _nextMsgId++;
    if (_nextMsgId > 65535) _nextMsgId = 1;
    final bodyBuilder = BytesBuilder()
      ..addByte((msgId >> 8) & 0xFF)
      ..addByte(msgId & 0xFF);
    _writeMqttString(bodyBuilder, topic);
    bodyBuilder.addByte(0x00); // QoS 0
    final body = bodyBuilder.toBytes();
    final out = BytesBuilder()..addByte(0x82);
    _writeRemainingLength(out, body.length);
    out.add(body);
    return out.toBytes();
  }

  Uint8List _encodeMqttPublish(String topic, List<int> messageBytes) {
    final bodyBuilder = BytesBuilder();
    _writeMqttString(bodyBuilder, topic);
    bodyBuilder.add(messageBytes);
    final body = bodyBuilder.toBytes();
    final out = BytesBuilder()..addByte(0x30); // PUBLISH QoS 0
    _writeRemainingLength(out, body.length);
    out.add(body);
    return out.toBytes();
  }

  void _writeMqttString(BytesBuilder out, String value) {
    final bytes = utf8.encode(value);
    out.addByte((bytes.length >> 8) & 0xFF);
    out.addByte(bytes.length & 0xFF);
    out.add(bytes);
  }

  void _writeRemainingLength(BytesBuilder out, int length) {
    var x = length;
    do {
      var encodedByte = x % 128;
      x = x ~/ 128;
      if (x > 0) {
        encodedByte |= 0x80;
      }
      out.addByte(encodedByte);
    } while (x > 0);
  }
}
