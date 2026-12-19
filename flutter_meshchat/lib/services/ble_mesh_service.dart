import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:ble_peripheral/ble_peripheral.dart' as ble_p;
import 'package:flutter/foundation.dart';
import 'package:universal_ble/universal_ble.dart';

class BleDiscoveredPeer {
  final String deviceId;
  final String username;
  final String displayName;
  final int rssi;
  final DateTime lastSeen;

  const BleDiscoveredPeer({
    required this.deviceId,
    required this.username,
    required this.displayName,
    required this.rssi,
    required this.lastSeen,
  });
}

class BleIncomingFrame {
  final String deviceId;
  final Map<String, dynamic> json;

  const BleIncomingFrame({required this.deviceId, required this.json});
}

/// Cross-platform Bluetooth Low Energy beacon & GATT chat bridge for Android, Windows, and Linux.
///
/// Uses valid 128-bit hex UUID `6d657368-0000-1000-8000-00805f9b34fb` (`6d657368` = ASCII "mesh")
/// because non-hex characters like `'m','e','s','h'` throw IllegalArgumentException in Android/BlueZ/WinRT.
class BleMeshService {
  static const String bleServiceUuid = '6d657368-0000-1000-8000-00805f9b34fb';
  static const String bleCharUuid = '6d657368-0001-1000-8000-00805f9b34fb';
  static const int meshCompanyId = 0x4D43; // "MC"

  final void Function(String message)? onTelemetry;
  final void Function(BleDiscoveredPeer peer)? onPeerDiscovered;
  final void Function(BleIncomingFrame frame)? onFrameReceived;
  final bool Function(String username)? hasWifiRouteForPeer;

  BleMeshService({
    this.onTelemetry,
    this.onPeerDiscovered,
    this.onFrameReceived,
    this.hasWifiRouteForPeer,
  });

  StreamSubscription<BleDevice>? _scanSub;
  final Map<String, BleDiscoveredPeer> _peersByDeviceId = {};
  final Map<String, String> _deviceIdByUsername = {};
  final Map<String, String> _usernameByDeviceId = {};
  final Map<String, StreamSubscription<Uint8List>> _notifySubs = {};
  final Map<String, StringBuffer> _rxBuffers = {};
  final Set<String> _connectedCentralIds = {};
  final Set<String> _incomingPeripheralCentrals = {};
  final Map<String, Future<bool>> _inFlightConnects = {};
  final Map<String, int> _lastConnectAttemptMs = {};
  final Map<String, int> _lastDiscoveredNotifyMs = {};

  bool _peripheralInitialized = false;
  bool _advertising = false;
  bool _scanning = false;
  bool _pausedForVoiceCall = false;
  bool _wasScanningBeforeCall = false;
  bool _linuxBtPrompted = false;
  int _linuxBleAdvBackoffUntilMs = 0;
  int _linuxBleScanBackoffUntilMs = 0;
  bool _linuxBleAdvErrorLogged = false;
  bool _linuxBleScanErrorLogged = false;
  static const int _linuxBleErrorBackoffMs = 60000;
  String _selfUsername = '';
  String _selfDisplayName = '';
  String _selfPublicKey = '';
  String _selfAvatarBase64 = '';
  String _selfDeviceId = '';
  String? _selfWifiIp;
  List<String> _selfWifiIps = const [];

  bool get isScanning => _scanning;
  bool get isAdvertising => _advertising;

  String? deviceIdForUsername(String username) =>
      _deviceIdByUsername[username.toLowerCase()];

  int rssiForDevice(String deviceId) =>
      _peersByDeviceId[deviceId]?.rssi ?? -72;

  int rssiForUsername(String username) {
    final devId = deviceIdForUsername(username);
    if (devId == null) return -72;
    return rssiForDevice(devId);
  }

  List<String> get activeBleOnlyDeviceIds {
    final ids = <String>{
      ..._connectedCentralIds,
      ..._incomingPeripheralCentrals,
      ..._peersByDeviceId.keys,
    };
    return ids.where((id) => !_hasWifiRouteForDevice(id)).toList();
  }

  bool get hasOpenBleOnlyLink {
    final openIds = <String>{
      ..._connectedCentralIds,
      ..._incomingPeripheralCentrals,
    };
    return openIds.any((id) => !_hasWifiRouteForDevice(id));
  }

  void bindUsernameToDevice(String username, String deviceId) {
    final norm = username.trim().toLowerCase();
    if (norm.isEmpty || deviceId.isEmpty) return;
    _deviceIdByUsername[norm] = deviceId;
    _usernameByDeviceId[deviceId] = norm;
  }

  bool _hasWifiRouteForDevice(String deviceId) {
    final user = _usernameByDeviceId[deviceId];
    if (user == null || user.isEmpty) return false;
    return hasWifiRouteForPeer?.call(user) ?? false;
  }

  Future<void> disconnectPeerBleGatt(String username) async {
    final deviceId = _deviceIdByUsername[username.trim().toLowerCase()];
    if (deviceId == null || deviceId.isEmpty) return;
    _incomingPeripheralCentrals.remove(deviceId);
    if (_connectedCentralIds.remove(deviceId)) {
      await _notifySubs.remove(deviceId)?.cancel();
      try {
        await UniversalBle.disconnect(deviceId);
      } catch (_) {}
    }
  }

  Future<void> clearPeerRoute(String username) async {
    final norm = username.trim().toLowerCase();
    if (norm.isEmpty) return;
    await disconnectPeerBleGatt(norm);
    final removedIds = <String>{};
    final mapped = _deviceIdByUsername.remove(norm);
    if (mapped != null && mapped.isNotEmpty) {
      removedIds.add(mapped);
    }
    _usernameByDeviceId.removeWhere((deviceId, user) {
      if (user == norm) {
        removedIds.add(deviceId);
        return true;
      }
      return false;
    });
    for (final id in removedIds) {
      _peersByDeviceId.remove(id);
      _lastDiscoveredNotifyMs.remove(id);
      _incomingPeripheralCentrals.remove(id);
      _lastConnectAttemptMs.remove(id);
    }
  }

  Future<void> broadcastPeerOffline([String? username]) async {
    final user = (username ?? _selfUsername).trim().toLowerCase();
    if (user.isEmpty) return;
    final targets = <String>{
      ..._connectedCentralIds,
      ..._incomingPeripheralCentrals,
    };
    for (final deviceId in targets) {
      try {
        await sendJsonFrame(
          deviceId,
          {
            't': 'peer_offline',
            'u': user,
          },
          allowConnect: false,
          bypassWifiCheck: true,
        ).timeout(const Duration(milliseconds: 250));
      } catch (_) {}
    }
  }

  Future<void> updateSelfWifiIp(String? wifiIp, List<String> wifiIps) async {
    final changed = _selfWifiIp != wifiIp ||
        _selfWifiIps.join(',') != wifiIps.join(',');
    _selfWifiIp = wifiIp;
    _selfWifiIps = List<String>.from(wifiIps);
    if (changed && (wifiIp != null && wifiIp.isNotEmpty)) {
      await broadcastWifiIpSync();
    }
  }

  Future<void> broadcastWifiIpSync() async {
    if (_selfUsername.isEmpty) return;
    final targets = <String>{
      ..._connectedCentralIds,
      ..._incomingPeripheralCentrals,
    };
    for (final deviceId in targets) {
      if (_hasWifiRouteForDevice(deviceId)) continue;
      await _sendHelloFrame(deviceId, allowConnect: false);
    }
  }

  Future<void> updateSelfProfile({
    required String displayName,
    required String avatarBase64,
  }) async {
    _selfDisplayName = displayName;
    _selfAvatarBase64 = avatarBase64;
    await broadcastWifiIpSync();
  }

  Future<void> start({
    required String username,
    required String displayName,
    required String publicKeyBase64,
    String avatarBase64 = '',
    String localDeviceId = '',
    String? wifiIp,
    List<String> wifiIps = const [],
    bool forceLinuxBtEnable = false,
  }) async {
    _selfUsername = username;
    _selfDisplayName = displayName;
    _selfPublicKey = publicKeyBase64;
    _selfAvatarBase64 = avatarBase64;
    if (localDeviceId.isNotEmpty) {
      _selfDeviceId = localDeviceId;
    }
    if (wifiIp != null && wifiIp.isNotEmpty) {
      _selfWifiIp = wifiIp;
    }
    if (wifiIps.isNotEmpty) {
      _selfWifiIps = List<String>.from(wifiIps);
    }

    if (Platform.isLinux) {
      unawaited(_startLinuxBleBackground(forceLinuxBtEnable: forceLinuxBtEnable));
      return;
    }
    await startAdvertising();
    if (!_scanning) {
      await startScan();
    }
  }

  Future<void> _startLinuxBleBackground({bool forceLinuxBtEnable = false}) async {
    if (forceLinuxBtEnable) {
      _linuxBleAdvBackoffUntilMs = 0;
      _linuxBleScanBackoffUntilMs = 0;
      await ensureLinuxBluetoothServiceActive(force: true);
    }
    await startAdvertising();
    if (!_scanning) {
      await startScan();
    }
  }

  Future<void> ensureScanningAlive() async {
    if (_selfUsername.isEmpty) return;
    if (_pausedForVoiceCall) return;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    if (!_advertising &&
        (!Platform.isLinux || nowMs >= _linuxBleAdvBackoffUntilMs)) {
      unawaited(startAdvertising());
    }
    if (!_scanning &&
        (!Platform.isLinux || nowMs >= _linuxBleScanBackoffUntilMs)) {
      unawaited(startScan());
    }
  }

  /// Pauses continuous active BLE scanning when Normal Everyday Background Mode
  /// relies on hardware-offloaded PendingIntent scan filters.
  Future<void> enterStandby() async {
    if (_scanning) {
      await stopScan();
    }
  }

  Future<void> resumeActive() async {
    await ensureScanningAlive();
  }

  /// Immediately pauses BLE scanning during live voice calls to eliminate radio
  /// contention and audio stuttering, then resumes as soon as the call ends.
  Future<void> setVoiceCallActive(bool active) async {
    if (active) {
      if (_pausedForVoiceCall) return;
      _pausedForVoiceCall = true;
      _wasScanningBeforeCall = _scanning;
      if (_scanning) {
        await stopScan();
        onTelemetry?.call('BLE Scan paused during live voice call');
      }
      return;
    }
    if (!_pausedForVoiceCall) return;
    _pausedForVoiceCall = false;
    final shouldResume = _wasScanningBeforeCall || _selfUsername.isNotEmpty;
    _wasScanningBeforeCall = false;
    if (shouldResume) {
      onTelemetry?.call('BLE Scan resumed after voice call ended');
      unawaited(ensureScanningAlive());
    }
  }

  void injectExternalBlePeer({
    required String deviceId,
    required String username,
    int rssi = -65,
    String phy = 'LE_CODED',
  }) {
    final norm = username.trim().toLowerCase();
    if (norm.isEmpty || norm == _selfUsername.toLowerCase()) return;
    final effectiveId = deviceId.isNotEmpty ? deviceId : 'coded_$norm';
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final isFirst = !_peersByDeviceId.containsKey(effectiveId);
    final peer = BleDiscoveredPeer(
      deviceId: effectiveId,
      username: norm,
      displayName: norm,
      rssi: rssi,
      lastSeen: DateTime.now(),
    );
    _peersByDeviceId[effectiveId] = peer;
    bindUsernameToDevice(norm, effectiveId);
    if (isFirst) {
      onTelemetry?.call(
        'BLE $phy peer spotted: @$norm ($effectiveId, RSSI $rssi)',
      );
    }
    final lastNotified = _lastDiscoveredNotifyMs[effectiveId] ?? 0;
    if (isFirst || nowMs - lastNotified > 4000) {
      _lastDiscoveredNotifyMs[effectiveId] = nowMs;
      onPeerDiscovered?.call(peer);
    }
  }

  Future<void> broadcastRawFrameToBleOnlyPeers(
    Map<String, dynamic> frame, {
    Set<String> excludeUsernames = const {},
    Set<String> excludeDeviceIds = const {},
    bool includeWifiPeers = false,
  }) async {
    if (_selfUsername.isEmpty) return;
    final normExclUsers =
        excludeUsernames.map((e) => e.trim().toLowerCase()).toSet();
    final targets = <String>{
      ..._connectedCentralIds,
      ..._incomingPeripheralCentrals,
      ..._peersByDeviceId.keys,
    };
    for (final deviceId in targets) {
      if (excludeDeviceIds.contains(deviceId)) {
        continue;
      }
      final mappedUser = _usernameByDeviceId[deviceId];
      if (mappedUser != null && normExclUsers.contains(mappedUser)) {
        continue;
      }
      if (!includeWifiPeers && _hasWifiRouteForDevice(deviceId)) {
        continue;
      }
      final alreadyLinked = _connectedCentralIds.contains(deviceId) ||
          _incomingPeripheralCentrals.contains(deviceId);
      await sendJsonFrame(
        deviceId,
        frame,
        allowConnect: alreadyLinked,
        bypassWifiCheck: includeWifiPeers,
      );
    }
  }

  Future<bool> sendJsonFrameToPeer(
    String username,
    Map<String, dynamic> frame, {
    bool allowConnect = true,
    bool bypassWifiCheck = false,
  }) async {
    final deviceId = _deviceIdByUsername[username.trim().toLowerCase()];
    if (deviceId == null || deviceId.isEmpty) return false;
    return sendJsonFrame(
      deviceId,
      frame,
      allowConnect: allowConnect,
      bypassWifiCheck: bypassWifiCheck,
    );
  }

  Future<void> ensureLinuxBluetoothServiceActive({bool force = false}) async {
    if (!Platform.isLinux) return;
    try {
      final check = await Process.run('systemctl', ['is-active', 'bluetooth'])
          .timeout(const Duration(seconds: 2));
      final status = check.stdout.toString().trim();
      if (check.exitCode == 0 && status == 'active') {
        return;
      }
      if (!force) {
        if (!_linuxBtPrompted) {
          _linuxBtPrompted = true;
          _linuxBleAdvBackoffUntilMs =
              DateTime.now().millisecondsSinceEpoch + _linuxBleErrorBackoffMs;
          _linuxBleScanBackoffUntilMs = _linuxBleAdvBackoffUntilMs;
          onTelemetry?.call(
            'BLE Linux: bluetooth service is "$status" — continuing at full speed on Wi-Fi mesh',
          );
        }
        return;
      }
      _linuxBtPrompted = true;

      onTelemetry?.call('BLE Linux: enabling bluetooth service...');
      var startRes = await Process.run(
        'pkexec',
        ['systemctl', 'enable', '--now', 'bluetooth'],
      ).timeout(const Duration(seconds: 25));

      if (startRes.exitCode != 0) {
        startRes = await Process.run('service', ['bluetooth', 'start'])
            .timeout(const Duration(seconds: 5));
      }

      if (startRes.exitCode == 0) {
        onTelemetry?.call('BLE Linux: bluetooth daemon enabled & running');
      } else {
        _linuxBleAdvBackoffUntilMs =
            DateTime.now().millisecondsSinceEpoch + _linuxBleErrorBackoffMs;
        _linuxBleScanBackoffUntilMs = _linuxBleAdvBackoffUntilMs;
      }
    } catch (_) {
      _linuxBleAdvBackoffUntilMs =
          DateTime.now().millisecondsSinceEpoch + _linuxBleErrorBackoffMs;
      _linuxBleScanBackoffUntilMs = _linuxBleAdvBackoffUntilMs;
    }
  }

  Future<void> stop() async {
    await broadcastPeerOffline();
    await stopScan();
    await stopAdvertising();
    for (final sub in _notifySubs.values) {
      await sub.cancel();
    }
    _notifySubs.clear();
    for (final id in _connectedCentralIds.toList()) {
      try {
        await UniversalBle.disconnect(id);
      } catch (_) {}
    }
    _connectedCentralIds.clear();
    _incomingPeripheralCentrals.clear();
    _inFlightConnects.clear();
    _lastConnectAttemptMs.clear();
    _lastDiscoveredNotifyMs.clear();
    _rxBuffers.clear();
    _peersByDeviceId.clear();
    _deviceIdByUsername.clear();
    _usernameByDeviceId.clear();
  }

  Future<void> startAdvertising() async {
    if (_selfUsername.isEmpty || _advertising) return;
    final cleanTag = _selfUsername.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '');
    final localName =
        'MC_${cleanTag.length > 18 ? cleanTag.substring(0, 18) : cleanTag}';

    if (Platform.isLinux) {
      await _startLinuxBluetoothCtlAdvertise(localName);
      return;
    }

    if (!Platform.isAndroid && !Platform.isWindows && !Platform.isMacOS && !Platform.isIOS) {
      return;
    }

    try {
      if (!_peripheralInitialized) {
        await ble_p.BlePeripheral.initialize();
        ble_p.BlePeripheral.setAdvertisingStatusUpdateCallback(
          (bool advertising, String? error) {
            _advertising = advertising;
            if (error != null && error.isNotEmpty) {
              onTelemetry?.call('BLE Advertise warning: $error');
            } else if (advertising) {
              onTelemetry?.call('BLE Advertising active ($localName • $bleServiceUuid)');
            }
          },
        );
        ble_p.BlePeripheral.setWriteRequestCallback(
          (deviceId, characteristicId, offset, value) {
            if (deviceId.isNotEmpty) {
              _incomingPeripheralCentrals.add(deviceId);
            }
            if (value != null && value.isNotEmpty) {
              _ingestChunk(deviceId, value);
            }
            return null;
          },
        );
        await ble_p.BlePeripheral.addService(
          ble_p.BleService(
            uuid: bleServiceUuid,
            primary: true,
            characteristics: [
              ble_p.BleCharacteristic(
                uuid: bleCharUuid,
                properties: [
                  ble_p.CharacteristicProperties.read.index,
                  ble_p.CharacteristicProperties.write.index,
                  ble_p.CharacteristicProperties.notify.index,
                ],
                permissions: [
                  ble_p.AttributePermissions.readable.index,
                  ble_p.AttributePermissions.writeable.index,
                ],
                value: utf8.encode(localName),
              ),
            ],
          ),
        );
        _peripheralInitialized = true;
      }

      await ble_p.BlePeripheral.startAdvertising(
        services: [bleServiceUuid],
        localName: localName,
      );
      _advertising = true;
      onTelemetry?.call('BLE GATT Server ready ($localName)');
    } catch (e) {
      onTelemetry?.call('BLE Advertise fallback: $e');
    }
  }

  Future<void> stopAdvertising() async {
    if (!_advertising) return;
    _advertising = false;
    if (Platform.isLinux) {
      try {
        await Process.run('bluetoothctl', ['advertise', 'off'])
            .timeout(const Duration(seconds: 2));
      } catch (_) {}
      return;
    }
    try {
      await ble_p.BlePeripheral.stopAdvertising();
    } catch (_) {}
  }

  bool _isLinuxBluezBlockedMessage(String msg) {
    final low = msg.toLowerCase();
    return low.contains('notpermitted') ||
        low.contains('not permitted') ||
        low.contains('org.bluez.error') ||
        low.contains('failed to register') ||
        low.contains('accessdenied') ||
        low.contains('no default controller') ||
        low.contains('connection refused');
  }

  Future<void> _startLinuxBluetoothCtlAdvertise(String localName) async {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    if (nowMs < _linuxBleAdvBackoffUntilMs) return;
    try {
      await Process.run('bluetoothctl', ['power', 'on'])
          .timeout(const Duration(seconds: 2));
      await Process.run('bluetoothctl', ['system-alias', localName])
          .timeout(const Duration(seconds: 2));
      await Process.run('bluetoothctl', ['discoverable', 'on'])
          .timeout(const Duration(seconds: 2));
      final res = await Process.run('bluetoothctl', ['advertise', 'on'])
          .timeout(const Duration(seconds: 2));
      final combined = '${res.stdout}\n${res.stderr}'.trim();
      final failed = res.exitCode != 0 || _isLinuxBluezBlockedMessage(combined);
      if (failed) {
        _advertising = false;
        _linuxBleAdvBackoffUntilMs =
            DateTime.now().millisecondsSinceEpoch + _linuxBleErrorBackoffMs;
        if (!_linuxBleAdvErrorLogged) {
          _linuxBleAdvErrorLogged = true;
          onTelemetry?.call(
            'BLE Linux advertise unavailable (BlueZ permission/controller) — backing off silently for 60s; Wi-Fi mesh active',
          );
        }
        return;
      }
      _advertising = true;
      _linuxBleAdvBackoffUntilMs = 0;
      _linuxBleAdvErrorLogged = false;
      onTelemetry?.call('BLE Linux Advertise active ($localName)');
    } catch (e) {
      _advertising = false;
      _linuxBleAdvBackoffUntilMs =
          DateTime.now().millisecondsSinceEpoch + _linuxBleErrorBackoffMs;
      if (!_linuxBleAdvErrorLogged) {
        _linuxBleAdvErrorLogged = true;
        onTelemetry?.call(
          'BLE Linux advertise unavailable ($e) — backing off silently for 60s; Wi-Fi mesh active',
        );
      }
    }
  }

  Future<void> startScan() async {
    if (_pausedForVoiceCall) return;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    if (Platform.isLinux && nowMs < _linuxBleScanBackoffUntilMs) {
      return;
    }
    try {
      if (Platform.isLinux) {
        await ensureLinuxBluetoothServiceActive();
        if (DateTime.now().millisecondsSinceEpoch < _linuxBleScanBackoffUntilMs) {
          return;
        }
      }
      final state = await UniversalBle.getBluetoothAvailabilityState()
          .timeout(const Duration(seconds: 3));
      if (state != AvailabilityState.poweredOn) {
        _scanning = false;
        if (Platform.isLinux) {
          _linuxBleScanBackoffUntilMs =
              DateTime.now().millisecondsSinceEpoch + _linuxBleErrorBackoffMs;
          if (!_linuxBleScanErrorLogged) {
            _linuxBleScanErrorLogged = true;
            onTelemetry?.call(
              'BLE Scan paused (${state.name}) — retrying quietly in 60s; Wi-Fi mesh active',
            );
          }
        } else {
          onTelemetry?.call('BLE Scan waiting: Bluetooth adapter is ${state.name}');
        }
        return;
      }

      await _scanSub?.cancel();
      _scanSub = UniversalBle.scanStream.listen(
        _handleScanResult,
        onError: (Object e) {
          if (Platform.isLinux) {
            _scanning = false;
            _linuxBleScanBackoffUntilMs =
                DateTime.now().millisecondsSinceEpoch + _linuxBleErrorBackoffMs;
          } else {
            onTelemetry?.call('BLE Scan stream error: $e');
          }
        },
      );

      // Unfiltered cross-platform scan filtered in Dart so Android, Windows, and Linux
      // all spot MeshChat Service UUIDs, MC_* names, and manufacturer tags reliably.
      await UniversalBle.startScan();
      _scanning = true;
      _linuxBleScanBackoffUntilMs = 0;
      _linuxBleScanErrorLogged = false;
      onTelemetry?.call('BLE Scan started ($bleServiceUuid)');
    } catch (e) {
      _scanning = false;
      if (Platform.isLinux) {
        _linuxBleScanBackoffUntilMs =
            DateTime.now().millisecondsSinceEpoch + _linuxBleErrorBackoffMs;
        if (!_linuxBleScanErrorLogged) {
          _linuxBleScanErrorLogged = true;
          onTelemetry?.call(
            'BLE Linux scan unavailable — backing off silently for 60s; Wi-Fi mesh active',
          );
        }
      } else {
        onTelemetry?.call('BLE Scan unavailable: $e');
      }
    }
  }

  Future<void> stopScan() async {
    _scanning = false;
    await _scanSub?.cancel();
    _scanSub = null;
    try {
      await UniversalBle.stopScan();
    } catch (_) {}
  }

  void _handleScanResult(BleDevice device) {
    final name = (device.name ?? '').trim();
    final hasService = device.services.any((s) {
      final low = s.toLowerCase();
      return low == bleServiceUuid ||
          low.contains('6d657368') ||
          low.contains('0000mesh');
    });
    final hasMcName = name.startsWith('MC_') || name.startsWith('MeshChat');
    final hasManuf =
        device.manufacturerDataList.any((m) => m.companyId == meshCompanyId);

    if (!hasService && !hasMcName && !hasManuf) return;

    var peerUser = '';
    if (name.startsWith('MC_')) {
      peerUser = name.substring(3).trim().toLowerCase();
    } else if (name.startsWith('MeshChat:')) {
      peerUser = name.substring(9).trim().toLowerCase();
    } else {
      for (final m in device.manufacturerDataList) {
        if (m.companyId == meshCompanyId && m.payload.isNotEmpty) {
          peerUser = utf8
              .decode(m.payload, allowMalformed: true)
              .trim()
              .toLowerCase();
          break;
        }
      }
    }

    if (peerUser.isEmpty) {
      peerUser = 'ble_${device.deviceId.replaceAll(':', '').toLowerCase()}';
    }
    if (peerUser == _selfUsername.toLowerCase()) return;

    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final isFirstSpot = !_peersByDeviceId.containsKey(device.deviceId);
    final peer = BleDiscoveredPeer(
      deviceId: device.deviceId,
      username: peerUser,
      displayName: peerUser,
      rssi: device.rssi ?? -65,
      lastSeen: DateTime.now(),
    );
    _peersByDeviceId[device.deviceId] = peer;
    bindUsernameToDevice(peerUser, device.deviceId);

    if (isFirstSpot) {
      onTelemetry?.call(
        'BLE Peer found: @$peerUser (${device.deviceId}, RSSI ${peer.rssi})',
      );
    }

    final lastNotified = _lastDiscoveredNotifyMs[device.deviceId] ?? 0;
    if (isFirstSpot || nowMs - lastNotified > 4000) {
      _lastDiscoveredNotifyMs[device.deviceId] = nowMs;
      onPeerDiscovered?.call(peer);
    }
  }

  Future<bool> connectAndHandshake(
    String deviceId, {
    bool force = false,
  }) async {
    if (deviceId.isEmpty) return false;
    if (_hasWifiRouteForDevice(deviceId)) {
      return false;
    }

    // If the peer already connected to our GATT Peripheral, send our hello/IP via notify
    // instead of opening a duplicate reverse Central connection that spams OS popups.
    if (!force &&
        _incomingPeripheralCentrals.contains(deviceId) &&
        !_connectedCentralIds.contains(deviceId) &&
        !Platform.isLinux &&
        _advertising) {
      if (_selfUsername.isNotEmpty) {
        await _sendHelloFrame(deviceId, allowConnect: false);
      }
      return true;
    }

    if (_connectedCentralIds.contains(deviceId)) {
      if (_selfUsername.isNotEmpty) {
        await _sendHelloFrame(deviceId);
      }
      return true;
    }

    final existingInFlight = _inFlightConnects[deviceId];
    if (existingInFlight != null) {
      return existingInFlight;
    }

    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final lastAttempt = _lastConnectAttemptMs[deviceId] ?? 0;
    if (!force && nowMs - lastAttempt < 15000) {
      return false;
    }
    _lastConnectAttemptMs[deviceId] = nowMs;

    final future = _connectAndHandshakeInternal(deviceId);
    _inFlightConnects[deviceId] = future;
    try {
      return await future;
    } finally {
      _inFlightConnects.remove(deviceId);
    }
  }

  Future<bool> _connectAndHandshakeInternal(String deviceId) async {
    try {
      if (!_connectedCentralIds.contains(deviceId)) {
        await UniversalBle.connect(deviceId).timeout(const Duration(seconds: 8));
        _connectedCentralIds.add(deviceId);
        final services = await UniversalBle.discoverServices(deviceId)
            .timeout(const Duration(seconds: 8));
        final hasMeshChar = services.any(
          (s) =>
              s.uuid.toLowerCase() == bleServiceUuid &&
              s.characteristics.any((c) => c.uuid.toLowerCase() == bleCharUuid),
        );

        if (hasMeshChar && !_notifySubs.containsKey(deviceId)) {
          await UniversalBle.subscribeNotifications(
            deviceId,
            bleServiceUuid,
            bleCharUuid,
          );
          _notifySubs[deviceId] = UniversalBle.characteristicValueStream(
            deviceId,
            bleCharUuid,
          ).listen(
            (bytes) => _ingestChunk(deviceId, bytes),
            onError: (_) {},
          );
        }
        onTelemetry?.call('BLE GATT connected to $deviceId');
      }

      if (_selfUsername.isNotEmpty) {
        await _sendHelloFrame(deviceId);
      }
      return true;
    } catch (e) {
      _connectedCentralIds.remove(deviceId);
      onTelemetry?.call('BLE GATT connect failed ($deviceId): $e');
      return false;
    }
  }

  Future<void> _sendHelloFrame(
    String deviceId, {
    bool allowConnect = true,
  }) async {
    if (_selfUsername.isEmpty) return;
    await sendJsonFrame(
      deviceId,
      {
        't': 'hello',
        'u': _selfUsername,
        'n': _selfDisplayName,
        'k': _selfPublicKey,
        if (_selfDeviceId.isNotEmpty) 'did': _selfDeviceId,
        if (_selfWifiIp != null && _selfWifiIp!.isNotEmpty) 'ip': _selfWifiIp,
        if (_selfWifiIps.isNotEmpty) 'ips': _selfWifiIps,
        'p': 45455,
        if (_selfAvatarBase64.isNotEmpty) 'a': _selfAvatarBase64,
      },
      allowConnect: allowConnect,
    );
  }

  Future<bool> sendJsonFrame(
    String deviceId,
    Map<String, dynamic> payload, {
    bool allowConnect = true,
    bool bypassWifiCheck = false,
  }) async {
    if (!bypassWifiCheck && _hasWifiRouteForDevice(deviceId)) return false;
    final encoded = utf8.encode('${jsonEncode(payload)}\n');
    const chunkSize = 160;

    // Prefer Peripheral GATT Notify when this device already wrote to our server as a Central,
    // avoiding a second reverse Central connection that triggers OS connect/disconnect popups.
    if (_incomingPeripheralCentrals.contains(deviceId) &&
        !_connectedCentralIds.contains(deviceId) &&
        !Platform.isLinux &&
        _advertising) {
      final pushed = await _writePeripheralNotify(deviceId, encoded, chunkSize);
      if (pushed) return true;
    }

    // Try Central write using existing or single-flight connection
    try {
      if (!_connectedCentralIds.contains(deviceId)) {
        if (!allowConnect) return false;
        await connectAndHandshake(deviceId);
      }
      if (_connectedCentralIds.contains(deviceId)) {
        for (var i = 0; i < encoded.length; i += chunkSize) {
          final end =
              (i + chunkSize < encoded.length) ? i + chunkSize : encoded.length;
          await UniversalBle.write(
            deviceId,
            bleServiceUuid,
            bleCharUuid,
            Uint8List.fromList(encoded.sublist(i, end)),
            withoutResponse: false,
          ).timeout(const Duration(seconds: 5));
        }
        return true;
      }
    } catch (e) {
      _connectedCentralIds.remove(deviceId);
      debugPrint('BLE Central write fallback to peripheral notify: $e');
    }

    // Fallback: Peripheral GATT Notify push (Android/Windows GATT Server)
    if (!Platform.isLinux && _advertising) {
      return _writePeripheralNotify(deviceId, encoded, chunkSize);
    }
    return false;
  }

  Future<bool> _writePeripheralNotify(
    String deviceId,
    List<int> encoded,
    int chunkSize,
  ) async {
    try {
      for (var i = 0; i < encoded.length; i += chunkSize) {
        final end =
            (i + chunkSize < encoded.length) ? i + chunkSize : encoded.length;
        await ble_p.BlePeripheral.updateCharacteristic(
          characteristicId: bleCharUuid,
          value: Uint8List.fromList(encoded.sublist(i, end)),
          deviceId: deviceId,
        );
      }
      return true;
    } catch (_) {
      _incomingPeripheralCentrals.remove(deviceId);
      return false;
    }
  }

  void _ingestChunk(String deviceId, Uint8List bytes) {
    final text = utf8.decode(bytes, allowMalformed: true);
    final buf = _rxBuffers.putIfAbsent(deviceId, () => StringBuffer());
    buf.write(text);

    var accumulated = buf.toString();
    while (accumulated.contains('\n')) {
      final idx = accumulated.indexOf('\n');
      final line = accumulated.substring(0, idx).trim();
      accumulated = accumulated.substring(idx + 1);
      if (line.isNotEmpty) {
        try {
          final map = jsonDecode(line) as Map<String, dynamic>;
          onFrameReceived?.call(BleIncomingFrame(deviceId: deviceId, json: map));
        } catch (_) {}
      }
    }
    buf
      ..clear()
      ..write(accumulated);
  }
}
