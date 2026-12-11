import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:bonsoir/bonsoir.dart';
import 'package:flutter/foundation.dart';

class DiscoveredPeerInfo {
  final String username;
  final String displayName;
  final String ipAddress;
  String? wifiIp;
  String? bleDeviceId;
  final int tcpPort;
  final String transport;
  DateTime lastSeen;
  bool isOnline;

  DiscoveredPeerInfo({
    required this.username,
    required this.displayName,
    required this.ipAddress,
    this.wifiIp,
    this.bleDeviceId,
    required this.tcpPort,
    required this.transport,
    required this.lastSeen,
    this.isOnline = true,
  });

  void markOffline() {
    isOnline = false;
    wifiIp = null;
    bleDeviceId = null;
  }
}

class MeshTextFrame {
  final String packetId;
  final String senderId;
  final String senderName;
  final String receiverId;
  final String body;
  final int hopCount;
  final int timestampMs;

  const MeshTextFrame({
    required this.packetId,
    required this.senderId,
    required this.senderName,
    required this.receiverId,
    required this.body,
    this.hopCount = 5,
    required this.timestampMs,
  });

  Map<String, dynamic> toJson() => {
        'packetId': packetId,
        'senderId': senderId,
        'senderName': senderName,
        'receiverId': receiverId,
        'body': body,
        'hopCount': hopCount,
        'timestampMs': timestampMs,
      };

  factory MeshTextFrame.fromJson(Map<String, dynamic> json) => MeshTextFrame(
        packetId: json['packetId'] as String? ?? '',
        senderId: json['senderId'] as String? ?? '',
        senderName: json['senderName'] as String? ?? '',
        receiverId: json['receiverId'] as String? ?? '',
        body: json['body'] as String? ?? '',
        hopCount: json['hopCount'] as int? ?? 1,
        timestampMs: json['timestampMs'] as int? ?? 0,
      );
}

/// Cross-platform offline discovery & messaging service (Android, Windows, Linux).
/// Combines pure-Dart UDP subnet broadcast + UDP multicast (239.255.77.77),
/// Bonsoir mDNS (_meshchat._tcp), and length-prefixed JSON TCP sockets.
class MeshNetworkService extends ChangeNotifier {
  static const int tcpPort = 45454;
  static const int udpDiscoveryPort = 45454;
  static const String multicastAddress = '239.255.77.77';
  static const String mdnsServiceType = '_meshchat._tcp';

  ServerSocket? _tcpServer;
  RawDatagramSocket? _udpSocket;
  BonsoirBroadcast? _mdnsBroadcast;
  BonsoirDiscovery? _mdnsDiscovery;
  Timer? _beaconTimer;
  Timer? _heartbeatTimer;

  final Map<String, DiscoveredPeerInfo> _peersByIp = {};
  final Map<String, Socket> _tcpClients = {};
  final Set<String> _seenPacketIds = {};
  final _incomingController = StreamController<MeshTextFrame>.broadcast();

  String? _localIp;
  Set<String> _localIps = {};
  String _username = '';
  String _displayName = '';
  bool _running = false;
  bool _disposed = false;

  bool get isRunning => _running;
  String? get localIp => _localIp;
  List<DiscoveredPeerInfo> get discoveredPeers =>
      _peersByIp.values.where((p) => p.isOnline).toList();
  List<DiscoveredPeerInfo> get allKnownPeers => _peersByIp.values.toList();
  Stream<MeshTextFrame> get incomingMessages => _incomingController.stream;

  Future<void> start({
    required String username,
    required String displayName,
  }) async {
    _username = username;
    _displayName = displayName;
    if (_running) return;

    await _refreshLocalIps();
    await _startTcpServer();
    await _startUdpDiscoverySocket();
    await _startMdnsSafe();

    _running = true;
    _beaconTimer?.cancel();
    _beaconTimer = Timer.periodic(
      const Duration(seconds: 3),
      (_) => _broadcastUdpPresence(),
    );
    _heartbeatTimer?.cancel();
    _heartbeatTimer = Timer.periodic(
      const Duration(seconds: 3),
      (_) => _pruneStalePeers(),
    );
    await _broadcastUdpPresence();
    _probeSubnetGatewaysTcp();
    if (!_disposed) {
      notifyListeners();
    }
  }

  /// Re-binds the UDP discovery socket onto 0.0.0.0 for newly connected interfaces
  /// (e.g. Android connecting to MeshChat-Node 10.42.0.1), restarts mDNS, and sends
  /// an immediate unicast gateway + subnet broadcast discovery burst.
  Future<void> rebindAndDiscover() async {
    await _refreshLocalIps();
    if (_tcpServer == null) {
      await _startTcpServer();
    }
    try {
      _udpSocket?.close();
    } catch (_) {}
    _udpSocket = null;
    await _startUdpDiscoverySocket();

    try {
      await _mdnsBroadcast?.stop();
      await _mdnsDiscovery?.stop();
    } catch (_) {}
    _mdnsBroadcast = null;
    _mdnsDiscovery = null;
    await _startMdnsSafe();

    await _broadcastUdpPresence();
    _probeSubnetGatewaysTcp();
    if (!_disposed) {
      notifyListeners();
    }
  }

  /// Zero-touch Linux Bluetooth daemon check/start before BLE operations.
  Future<bool> ensureLinuxBluetoothService() async {
    if (!Platform.isLinux) return true;
    try {
      final check = await Process.run('systemctl', ['is-active', 'bluetooth'])
          .timeout(const Duration(seconds: 3));
      if (check.exitCode == 0 && check.stdout.toString().trim() == 'active') {
        return true;
      }
      var res = await Process.run(
        'pkexec',
        ['systemctl', 'enable', '--now', 'bluetooth'],
      ).timeout(const Duration(seconds: 25));
      if (res.exitCode != 0) {
        res = await Process.run('service', ['bluetooth', 'start'])
            .timeout(const Duration(seconds: 5));
      }
      return res.exitCode == 0;
    } catch (_) {
      return false;
    }
  }

  /// Spins up a 2.4 GHz (band bg) MeshChat-Node Wi-Fi hotspot on Linux and rebinds discovery.
  Future<String> startLinuxHotspot() async {
    if (!Platform.isLinux) return 'Skipped (non-Linux)';
    const args = [
      'device',
      'wifi',
      'hotspot',
      'ifname',
      'wlan0',
      'ssid',
      'MeshChat-Node',
      'band',
      'bg',
      'password',
      'meshchat1234',
    ];
    try {
      var res =
          await Process.run('nmcli', args).timeout(const Duration(seconds: 12));
      var out = '${res.stdout}\n${res.stderr}'.trim();
      if (res.exitCode != 0 &&
          (out.toLowerCase().contains('not authorized') ||
              out.toLowerCase().contains('permission') ||
              out.toLowerCase().contains('insufficient') ||
              out.toLowerCase().contains('root'))) {
        res = await Process.run('pkexec', ['nmcli', ...args])
            .timeout(const Duration(seconds: 25));
        out = '${res.stdout}\n${res.stderr}'.trim();
      }
      if (res.exitCode == 0) {
        await rebindAndDiscover();
      }
      return 'exit=${res.exitCode} $out'.trim();
    } catch (e) {
      return 'error: $e';
    }
  }

  Future<void> stop() async {
    _running = false;
    _beaconTimer?.cancel();
    _beaconTimer = null;
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;

    _broadcastUdpPeerOffline();

    for (final socket in _tcpClients.values) {
      try {
        socket.destroy();
      } catch (_) {}
    }
    _tcpClients.clear();
    for (final peer in _peersByIp.values) {
      peer.markOffline();
    }

    try {
      await _tcpServer?.close();
    } catch (_) {}
    _tcpServer = null;

    try {
      _udpSocket?.close();
    } catch (_) {}
    _udpSocket = null;

    try {
      await _mdnsBroadcast?.stop();
      await _mdnsDiscovery?.stop();
    } catch (_) {}
    _mdnsBroadcast = null;
    _mdnsDiscovery = null;

    if (!_disposed) {
      notifyListeners();
    }
  }

  void _pruneStalePeers() {
    final now = DateTime.now();
    var changed = false;
    for (final entry in _peersByIp.entries.toList()) {
      final peer = entry.value;
      if (now.difference(peer.lastSeen).inSeconds > 12) {
        if (peer.isOnline || peer.wifiIp != null || peer.bleDeviceId != null) {
          peer.markOffline();
          changed = true;
        }
        final sock = _tcpClients.remove(entry.key);
        try {
          sock?.destroy();
        } catch (_) {}
      }
    }
    if (changed && !_disposed) {
      notifyListeners();
    }
  }

  void _markUsernameOffline(String username) {
    final norm = username.trim().toLowerCase();
    if (norm.isEmpty) return;
    var changed = false;
    for (final entry in _peersByIp.entries.toList()) {
      final peer = entry.value;
      if (peer.username.trim().toLowerCase() == norm) {
        if (peer.isOnline || peer.wifiIp != null || peer.bleDeviceId != null) {
          peer.markOffline();
          changed = true;
        }
        final sock = _tcpClients.remove(entry.key);
        try {
          sock?.destroy();
        } catch (_) {}
      }
    }
    if (changed && !_disposed) {
      notifyListeners();
    }
  }

  void touchPeerHeartbeat({
    required String username,
    String? displayName,
    String? wifiIp,
    String? bleDeviceId,
    String transport = 'BLE / UDP',
  }) {
    final norm = username.trim().toLowerCase();
    if (norm.isEmpty || norm == _username.toLowerCase()) return;
    final key = (wifiIp != null && wifiIp.isNotEmpty)
        ? wifiIp
        : (bleDeviceId != null && bleDeviceId.isNotEmpty)
            ? 'ble:$bleDeviceId'
            : norm;
    final existing = _peersByIp[key];
    if (existing != null) {
      existing.lastSeen = DateTime.now();
      existing.isOnline = true;
      if (wifiIp != null && wifiIp.isNotEmpty) existing.wifiIp = wifiIp;
      if (bleDeviceId != null && bleDeviceId.isNotEmpty) {
        existing.bleDeviceId = bleDeviceId;
      }
    } else {
      _peersByIp[key] = DiscoveredPeerInfo(
        username: norm,
        displayName: (displayName != null && displayName.isNotEmpty)
            ? displayName
            : norm,
        ipAddress: key,
        wifiIp: wifiIp,
        bleDeviceId: bleDeviceId,
        tcpPort: tcpPort,
        transport: transport,
        lastSeen: DateTime.now(),
        isOnline: true,
      );
    }
    if (!_disposed) {
      notifyListeners();
    }
  }

  void _broadcastUdpPeerOffline() {
    final sock = _udpSocket;
    if (sock == null || _username.isEmpty) return;
    final bytes = utf8.encode('PEER_OFFLINE|$_username|$_displayName');
    final targets = <String>{
      multicastAddress,
      '255.255.255.255',
      '10.42.0.1',
      '10.42.0.255',
      '192.168.43.1',
      '192.168.43.255',
      '192.168.49.1',
      '192.168.49.255',
      '192.168.137.1',
      '192.168.137.255',
      for (final p in _peersByIp.values)
        if (p.wifiIp != null && p.wifiIp!.isNotEmpty) p.wifiIp!,
      for (final ip in _tcpClients.keys) ip,
    };
    for (final ip in _localIps) {
      if (!ip.contains('.')) continue;
      final subnet = ip.substring(0, ip.lastIndexOf('.'));
      targets.add('$subnet.1');
      targets.add('$subnet.255');
    }
    for (final host in targets) {
      if (_localIps.contains(host)) continue;
      try {
        sock.send(bytes, InternetAddress(host), udpDiscoveryPort);
      } catch (_) {}
    }
  }

  Future<void> sendChatMessage({
    required String receiverUsername,
    required String body,
  }) async {
    final frame = MeshTextFrame(
      packetId: '${_username}_${DateTime.now().microsecondsSinceEpoch}',
      senderId: _username,
      senderName: _displayName,
      receiverId: receiverUsername,
      body: body,
      timestampMs: DateTime.now().millisecondsSinceEpoch,
    );
    _seenPacketIds.add(frame.packetId);

    final jsonBytes = utf8.encode(jsonEncode(frame.toJson()));
    final header = Uint8List(4);
    ByteData.sublistView(header).setInt32(0, jsonBytes.length, Endian.big);

    for (final peer in _peersByIp.values) {
      if (peer.username == receiverUsername || receiverUsername == '*') {
        await _ensureTcpConnected(peer.ipAddress, peer.tcpPort);
      }
    }

    for (final entry in _tcpClients.entries.toList()) {
      try {
        entry.value.add(header);
        entry.value.add(jsonBytes);
      } catch (_) {
        _tcpClients.remove(entry.key);
      }
    }
  }

  Future<void> _startTcpServer() async {
    try {
      _tcpServer = await ServerSocket.bind(
        InternetAddress.anyIPv4,
        tcpPort,
        shared: true,
      );
      _tcpServer!.listen(_attachTcpSocket, onError: (_) {});
    } catch (e) {
      debugPrint('MeshNetworkService TCP bind fallback: $e');
    }
  }

  Future<void> _ensureTcpConnected(String host, int port) async {
    if (_tcpClients.containsKey(host)) return;
    try {
      final socket = await Socket.connect(
        host,
        port,
        timeout: const Duration(seconds: 3),
      );
      _attachTcpSocket(socket);
    } catch (_) {}
  }

  void _attachTcpSocket(Socket socket) {
    final remoteIp = socket.remoteAddress.address;
    _tcpClients[remoteIp] = socket;
    final buffer = BytesBuilder(copy: false);
    int? expectedLength;

    socket.listen(
      (chunk) {
        buffer.add(chunk);
        while (true) {
          final current = buffer.toBytes();
          if (expectedLength == null) {
            if (current.length < 4) break;
            expectedLength = ByteData.sublistView(
              Uint8List.fromList(current.sublist(0, 4)),
            ).getInt32(0, Endian.big);
            if (expectedLength! <= 0 || expectedLength! > 1500000) {
              socket.destroy();
              return;
            }
            buffer.clear();
            buffer.add(current.sublist(4));
          } else {
            if (current.length < expectedLength!) break;
            final payload = current.sublist(0, expectedLength!);
            buffer.clear();
            buffer.add(current.sublist(expectedLength!));
            expectedLength = null;

            _handleIncomingJsonFrame(payload, fromIp: remoteIp);
          }
        }
      },
      onDone: () => _tcpClients.remove(remoteIp),
      onError: (_) => _tcpClients.remove(remoteIp),
      cancelOnError: true,
    );
  }

  void _handleIncomingJsonFrame(List<int> bytes, {required String fromIp}) {
    try {
      final map = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
      final existingPeer = _peersByIp[fromIp];
      if (existingPeer != null) {
        existingPeer.lastSeen = DateTime.now();
        existingPeer.isOnline = true;
      }
      if ((map['type'] as String?) == 'peer_offline') {
        final offlineUser = (map['senderId'] as String? ?? '').trim();
        if (offlineUser.isNotEmpty) {
          _markUsernameOffline(offlineUser);
        }
        return;
      }
      final frame = MeshTextFrame.fromJson(map);
      if (frame.packetId.isEmpty || _seenPacketIds.contains(frame.packetId)) {
        return;
      }
      _seenPacketIds.add(frame.packetId);

      if (frame.receiverId == _username || frame.receiverId == '*') {
        _incomingController.add(frame);
      } else if (frame.hopCount > 1) {
        // Multi-hop relay forward across other connected sockets
        final relay = MeshTextFrame(
          packetId: frame.packetId,
          senderId: frame.senderId,
          senderName: frame.senderName,
          receiverId: frame.receiverId,
          body: frame.body,
          hopCount: frame.hopCount - 1,
          timestampMs: frame.timestampMs,
        );
        final payload = utf8.encode(jsonEncode(relay.toJson()));
        final header = Uint8List(4);
        ByteData.sublistView(header).setInt32(0, payload.length, Endian.big);
        for (final entry in _tcpClients.entries) {
          if (entry.key == fromIp) continue;
          try {
            entry.value.add(header);
            entry.value.add(payload);
          } catch (_) {}
        }
      }
    } catch (_) {}
  }

  Future<void> _startUdpDiscoverySocket() async {
    try {
      final sock = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        udpDiscoveryPort,
        reuseAddress: true,
      );
      sock.broadcastEnabled = true;
      try {
        sock.joinMulticast(InternetAddress(multicastAddress));
      } catch (_) {}
      _udpSocket = sock;

      sock.listen((event) {
        if (event != RawSocketEvent.read) return;
        final datagram = sock.receive();
        if (datagram == null) return;
        final senderIp = datagram.address.address;
        if (_localIps.contains(senderIp)) return;

        final text = utf8.decode(datagram.data, allowMalformed: true);
        if (text.startsWith('PEER_OFFLINE|')) {
          final parts = text.split('|');
          if (parts.length >= 2) {
            _markUsernameOffline(parts[1]);
          }
          return;
        }
        if (!text.startsWith('MESHCHAT_BEACON|')) return;
        final parts = text.split('|');
        if (parts.length < 3) return;
        final peerUser = parts[1].trim();
        final peerName = parts[2].trim();
        if (peerUser.isEmpty || peerUser == _username) return;

        final prev = _peersByIp[senderIp];
        final firstSeen = prev == null || !prev.isOnline;
        _peersByIp[senderIp] = DiscoveredPeerInfo(
          username: peerUser,
          displayName: peerName,
          ipAddress: senderIp,
          wifiIp: senderIp,
          bleDeviceId: prev?.bleDeviceId,
          tcpPort: tcpPort,
          transport: 'UDP Unicast / Hotspot LAN',
          lastSeen: DateTime.now(),
          isOnline: true,
        );
        if (firstSeen && _username.isNotEmpty) {
          // Immediately reply via direct unicast so hotspot host/client see each other fast
          try {
            final reply = utf8.encode('MESHCHAT_BEACON|$_username|$_displayName');
            sock.send(reply, InternetAddress(senderIp), udpDiscoveryPort);
          } catch (_) {}
        }
        if (!_disposed) {
          notifyListeners();
        }
        _ensureTcpConnected(senderIp, tcpPort);
      }, onError: (_) {});
    } catch (e) {
      debugPrint('MeshNetworkService UDP bind error: $e');
    }
  }

  Future<void> _broadcastUdpPresence() async {
    final sock = _udpSocket;
    if (sock == null || _username.isEmpty) return;

    await _refreshLocalIps();
    final bytes = utf8.encode('MESHCHAT_BEACON|$_username|$_displayName');
    final targets = <String>{
      multicastAddress,
      '255.255.255.255',
      '10.42.0.1', // Linux NetworkManager / MeshChat-Node hotspot gateway
      '10.42.0.255',
      '192.168.43.1',
      '192.168.43.255', // Android Hotspot
      '192.168.49.1',
      '192.168.49.255', // Android Wi-Fi Direct
      '192.168.137.1',
      '192.168.137.255', // Windows Mobile Hotspot
    };
    for (final ip in _localIps) {
      if (!ip.contains('.')) continue;
      final subnet = ip.substring(0, ip.lastIndexOf('.'));
      targets.add('$subnet.1');
      targets.add('$subnet.255');
    }

    for (final host in targets) {
      if (_localIps.contains(host)) continue;
      try {
        sock.send(bytes, InternetAddress(host), udpDiscoveryPort);
      } catch (_) {}
    }
  }

  void _probeSubnetGatewaysTcp() {
    for (final ip in _localIps) {
      if (!ip.contains('.')) continue;
      final subnet = ip.substring(0, ip.lastIndexOf('.'));
      final gw = '$subnet.1';
      if (gw != ip && (subnet == '10.42.0' || subnet.startsWith('192.168.'))) {
        _ensureTcpConnected(gw, tcpPort);
      }
    }
  }

  Future<void> _startMdnsSafe() async {
    try {
      final service = BonsoirService(
        name: 'MeshChat-$_username',
        type: mdnsServiceType,
        port: tcpPort,
        attributes: {'u': _username, 'n': _displayName},
      );
      _mdnsBroadcast = BonsoirBroadcast(service: service);
      await _mdnsBroadcast!.ready.timeout(const Duration(seconds: 3));
      await _mdnsBroadcast!.start().timeout(const Duration(seconds: 3));

      _mdnsDiscovery = BonsoirDiscovery(type: mdnsServiceType);
      await _mdnsDiscovery!.ready.timeout(const Duration(seconds: 3));
      _mdnsDiscovery!.eventStream?.listen(
        (event) async {
          try {
            if (event.type == BonsoirDiscoveryEventType.discoveryServiceFound) {
              await event.service?.resolve(_mdnsDiscovery!.serviceResolver);
            } else if (event.type ==
                BonsoirDiscoveryEventType.discoveryServiceResolved) {
              final resolved = event.service as ResolvedBonsoirService?;
              final host = resolved?.host;
              final user = resolved?.attributes['u'] ?? '';
              final name = resolved?.attributes['n'] ?? user;
              if (host != null && user.isNotEmpty && user != _username) {
                final prev = _peersByIp[host];
                _peersByIp[host] = DiscoveredPeerInfo(
                  username: user,
                  displayName: name,
                  ipAddress: host,
                  wifiIp: host,
                  bleDeviceId: prev?.bleDeviceId,
                  tcpPort: resolved?.port ?? tcpPort,
                  transport: 'mDNS (_meshchat._tcp)',
                  lastSeen: DateTime.now(),
                  isOnline: true,
                );
                if (!_disposed) {
                  notifyListeners();
                }
                _ensureTcpConnected(host, resolved?.port ?? tcpPort);
              }
            }
          } catch (_) {}
        },
        onError: (_) {},
      );
      await _mdnsDiscovery!.start().timeout(const Duration(seconds: 3));
    } catch (e) {
      debugPrint('mDNS optional fallback (using UDP broadcast): $e');
    }
  }

  Future<void> _refreshLocalIps() async {
    final collected = <String>{};
    String? preferred;
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
      );
      for (final iface in interfaces) {
        final name = iface.name.toLowerCase();
        if (name.contains('lo') ||
            name.contains('docker') ||
            name.contains('veth') ||
            name.contains('tun')) {
          continue;
        }
        for (final addr in iface.addresses) {
          if (addr.isLoopback) continue;
          final ip = addr.address;
          collected.add(ip);
          if (ip.startsWith('10.42.0.')) {
            preferred = ip;
          } else if (preferred == null &&
              (name.contains('wl') ||
                  name.contains('wifi') ||
                  ip.startsWith('192.168.'))) {
            preferred = ip;
          }
        }
      }
    } catch (_) {}
    _localIps = collected;
    _localIp = preferred ?? (collected.isNotEmpty ? collected.first : null);
  }

  @override
  void dispose() {
    _disposed = true;
    _incomingController.close();
    unawaited(stop());
    super.dispose();
  }
}
