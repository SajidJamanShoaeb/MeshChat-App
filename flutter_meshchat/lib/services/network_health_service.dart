import 'dart:io';

import '../models/mesh_models.dart';
import '../network/platform_bridge.dart';
import '../state/app_controller.dart';
import 'permission_service.dart';

enum HealthCheckId {
  bluetooth,
  wifiDirect,
  gpsLock,
  notifications,
  socketPorts,
  batteryOptimization,
}

class HealthCheckItem {
  final HealthCheckId id;
  final String title;
  final String detail;
  final bool isOk;
  final bool canFix;
  final String fixLabel;

  const HealthCheckItem({
    required this.id,
    required this.title,
    required this.detail,
    required this.isOk,
    this.canFix = false,
    this.fixLabel = 'Fix',
  });
}

class NetworkHealthReport {
  final List<HealthCheckItem> items;
  final int checkedAtMs;

  const NetworkHealthReport({
    required this.items,
    required this.checkedAtMs,
  });

  int get passedCount => items.where((i) => i.isOk).length;
  int get totalCount => items.length;
  bool get allHealthy => items.every((i) => i.isOk);
}

class NetworkHealthService {
  static Future<NetworkHealthReport> runDiagnostics(
    AppController controller,
  ) async {
    final items = <HealthCheckItem>[];
    final engine = controller.meshEngine;
    final native = await PlatformBridge.getHealthDiagnostics();

    if (Platform.isAndroid) {
      final btSupported = (native['bluetoothSupported'] as bool?) ?? true;
      final btEnabled = (native['bluetoothEnabled'] as bool?) ?? false;
      final btPermOk = (native['bluetoothPermOk'] as bool?) ??
          await PermissionService.hasBluetoothPermissions();
      items.add(
        HealthCheckItem(
          id: HealthCheckId.bluetooth,
          title: 'Bluetooth & BLE Mesh',
          detail: !btSupported
              ? 'No Bluetooth hardware detected on this device'
              : !btPermOk
                  ? 'Missing Bluetooth scan/connect permissions'
                  : !btEnabled
                      ? 'Bluetooth adapter is turned OFF'
                      : 'Adapter ON • ${engine.blePhyLabel}',
          isOk: !btSupported || (btPermOk && btEnabled),
          canFix: btSupported && (!btPermOk || !btEnabled),
          fixLabel: !btPermOk ? 'Grant BT' : 'Enable BT',
        ),
      );

      final wifiEnabled = (native['wifiEnabled'] as bool?) ?? false;
      final wifiPermOk = (native['wifiPermOk'] as bool?) ??
          await PermissionService.hasWifiDiscoveryPermissions();
      final localIp = engine.localIp;
      items.add(
        HealthCheckItem(
          id: HealthCheckId.wifiDirect,
          title: 'Wi-Fi Direct / Hotspot',
          detail: !wifiPermOk
              ? 'Missing Nearby Wi-Fi / Location discovery permission'
              : !wifiEnabled
                  ? 'Wi-Fi radio is turned OFF'
                  : localIp != null
                      ? 'Active on $localIp${engine.isWifiGroupOwner ? " (Group Owner)" : ""}'
                      : 'Wi-Fi ON • Ready for Wi-Fi Direct / Hotspot',
          isOk: wifiPermOk && wifiEnabled,
          canFix: !wifiPermOk || !wifiEnabled,
          fixLabel: !wifiPermOk ? 'Grant Wi-Fi' : 'Enable Wi-Fi',
        ),
      );

      final locEnabled = (native['locationEnabled'] as bool?) ?? false;
      final locPermOk = (native['locationPermOk'] as bool?) ??
          await PermissionService.hasLocationPermission();
      final GpsFix? fix = controller.latestOwnGps;
      final gpsLockOk = locPermOk &&
          locEnabled &&
          (fix != null || !controller.settings.offlineGpsEnabled);
      items.add(
        HealthCheckItem(
          id: HealthCheckId.gpsLock,
          title: 'GPS Lock & GNSS',
          detail: !locPermOk
              ? 'Missing Location permission for offline GPS & radar'
              : !locEnabled
                  ? 'Device GPS / Location service is OFF'
                  : !controller.settings.offlineGpsEnabled
                      ? 'Paused in Emergency & Radar Controls'
                      : fix != null
                          ? 'Locked (±${fix.accuracy.round()}m • ${fix.satellites} sats)'
                          : 'Acquiring satellite fix — step near window/open sky',
          isOk: gpsLockOk,
          canFix: !locPermOk || !locEnabled || fix == null,
          fixLabel: !locPermOk
              ? 'Grant GPS'
              : !locEnabled
                  ? 'Turn On'
                  : 'Lock Now',
        ),
      );

      final notifOk = (native['notificationPermOk'] as bool?) ??
          await PermissionService.hasNotificationPermission();
      items.add(
        HealthCheckItem(
          id: HealthCheckId.notifications,
          title: 'Notification Permission',
          detail: notifOk
              ? 'Allowed for SOS alerts, calls & foreground mesh status'
              : 'Blocked — background service & SOS notifications hidden',
          isOk: notifOk,
          canFix: !notifOk,
          fixLabel: 'Allow',
        ),
      );
    } else {
      // Windows / Linux desktop checks
      final hasBtAdapter = await _hasDesktopBluetoothAdapter();
      items.add(
        HealthCheckItem(
          id: HealthCheckId.bluetooth,
          title: 'Bluetooth & BLE Adapter',
          detail: hasBtAdapter
              ? 'Desktop Bluetooth adapter detected'
              : 'No active HCI adapter found (Wi-Fi LAN mesh active)',
          isOk: hasBtAdapter,
          canFix: false,
        ),
      );

      final lanIps = await _listDesktopIpv4Addresses();
      items.add(
        HealthCheckItem(
          id: HealthCheckId.wifiDirect,
          title: 'Wi-Fi / Hotspot LAN Interface',
          detail: lanIps.isNotEmpty
              ? 'Active IPv4: ${lanIps.take(2).join(", ")}'
              : 'No active Wi-Fi or Hotspot IPv4 interface detected',
          isOk: lanIps.isNotEmpty,
          canFix: lanIps.isEmpty,
          fixLabel: 'Rescan',
        ),
      );

      final fix = controller.bestAvailableGps;
      items.add(
        HealthCheckItem(
          id: HealthCheckId.gpsLock,
          title: 'GPS Position / Phone Relay',
          detail: fix != null
              ? 'Fix available (±${fix.accuracy.round()}m • ${fix.isRelayed ? "relayed" : "local"})'
              : 'Waiting for paired phone GPS relay or manual radar pin',
          isOk: fix != null,
          canFix: false,
        ),
      );

      items.add(
        const HealthCheckItem(
          id: HealthCheckId.notifications,
          title: 'Notification Permission',
          detail: 'Native desktop alerts & SOS audio siren ready',
          isOk: true,
        ),
      );
    }

    // Cross-platform Local Socket Port Availability check (TCP 45455, UDP 45456, UDP Voice 45457)
    final portCheck = await _checkLocalMeshPorts(controller);
    items.add(portCheck);

    if (Platform.isAndroid) {
      final batteryOk = (native['isIgnoringBatteryOptimizations'] as bool?) ??
          await PlatformBridge.isIgnoringBatteryOptimizations();
      items.add(
        HealthCheckItem(
          id: HealthCheckId.batteryOptimization,
          title: 'Battery Optimization Exemption',
          detail: batteryOk
              ? 'Unrestricted background mesh allowed by Android OS'
              : 'Battery saver may kill mesh relay when screen locks',
          isOk: batteryOk,
          canFix: !batteryOk,
          fixLabel: 'Exempt',
        ),
      );
    }

    return NetworkHealthReport(
      items: items,
      checkedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
  }

  static Future<bool> _hasDesktopBluetoothAdapter() async {
    if (Platform.isLinux) {
      try {
        final dir = Directory('/sys/class/bluetooth');
        if (await dir.exists()) {
          final entries = await dir.list().toList();
          if (entries.isNotEmpty) return true;
        }
      } catch (_) {}
      return false;
    }
    // On Windows, BLE relies on system Bluetooth radio; assume available unless proven otherwise.
    return true;
  }

  static Future<List<String>> _listDesktopIpv4Addresses() async {
    final ips = <String>[];
    try {
      final ifaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLinkLocal: false,
      );
      for (final iface in ifaces) {
        for (final addr in iface.addresses) {
          if (!addr.isLoopback && addr.address.isNotEmpty) {
            ips.add(addr.address);
          }
        }
      }
    } catch (_) {}
    return ips;
  }

  static Future<HealthCheckItem> _checkLocalMeshPorts(
    AppController controller,
  ) async {
    final engine = controller.meshEngine;
    if (engine.isRunning &&
        engine.hasTcpServerBound &&
        engine.hasUdpSocketBound) {
      return const HealthCheckItem(
        id: HealthCheckId.socketPorts,
        title: 'Local Socket Ports (45455 / 45456 / 45457)',
        detail: 'TCP 45455, UDP 45456 & Voice UDP 45457 bound and active',
        isOk: true,
      );
    }

    final blocked = <String>[];
    var tcpOk = engine.hasTcpServerBound;
    if (!tcpOk) {
      try {
        final srv = await ServerSocket.bind(
          InternetAddress.anyIPv4,
          45455,
          shared: true,
        );
        await srv.close();
        tcpOk = true;
      } catch (_) {
        blocked.add('TCP 45455');
      }
    }

    var udpOk = engine.hasUdpSocketBound;
    if (!udpOk) {
      try {
        final sock = await RawDatagramSocket.bind(
          InternetAddress.anyIPv4,
          45456,
          reuseAddress: true,
        );
        sock.close();
        udpOk = true;
      } catch (_) {
        blocked.add('UDP 45456');
      }
    }

    var voiceOk = controller.voiceCallEngine.isAudioUdpActive;
    if (!voiceOk) {
      try {
        final sock = await RawDatagramSocket.bind(
          InternetAddress.anyIPv4,
          45457,
          reuseAddress: true,
        );
        sock.close();
        voiceOk = true;
      } catch (_) {
        blocked.add('UDP 45457');
      }
    }

    final allOk = tcpOk && udpOk && voiceOk;
    return HealthCheckItem(
      id: HealthCheckId.socketPorts,
      title: 'Local Socket Ports (45455 / 45456 / 45457)',
      detail: allOk
          ? 'Ports TCP 45455, UDP 45456 & Voice 45457 available'
          : 'Port conflict or bind blocked: ${blocked.join(", ")}',
      isOk: allOk,
      canFix: true,
      fixLabel: 'Rebind',
    );
  }

  static Future<void> fixItem(
    AppController controller,
    HealthCheckId id,
  ) async {
    switch (id) {
      case HealthCheckId.bluetooth:
        await PermissionService.requestBluetoothPermissions();
        await PlatformBridge.ensureBluetoothEnabled();
        break;
      case HealthCheckId.wifiDirect:
        await PermissionService.requestMeshPermissions();
        await PlatformBridge.ensureWifiEnabled();
        await controller.scanMeshNow();
        break;
      case HealthCheckId.gpsLock:
        await PermissionService.requestLocationPermission();
        await PlatformBridge.ensureLocationEnabled();
        if (!controller.settings.offlineGpsEnabled) {
          await controller.updateSettings(
            controller.settings.copyWith(offlineGpsEnabled: true),
          );
        }
        if (Platform.isAndroid) {
          await PlatformBridge.startGpsPolling();
          final fix = await PlatformBridge.getCurrentGpsFix();
          if (fix != null) {
            controller.meshEngine.updateOwnGpsFix(fix);
          }
        }
        break;
      case HealthCheckId.notifications:
        await PlatformBridge.requestNotificationPermission();
        break;
      case HealthCheckId.socketPorts:
        await controller.scanMeshNow();
        break;
      case HealthCheckId.batteryOptimization:
        await PlatformBridge.requestIgnoreBatteryOptimizations();
        break;
    }
  }
}
