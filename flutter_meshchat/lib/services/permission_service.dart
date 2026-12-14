import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Cross-platform permission helper for MeshChat.
/// - Returns true immediately on Windows, Linux, and macOS.
/// - On Android (API 26 - 35), uses exact OS-level permission checks so the
///   red permission banner hides reliably when NEARBY_WIFI_DEVICES OR
///   ACCESS_FINE_LOCATION (plus Bluetooth permissions on Android 12+) are granted.
class PermissionService {
  static const MethodChannel _nativeChannel = MethodChannel('meshchat/wifi_p2p');
  static const String _permPrefKey = 'meshchat_discovery_perm_granted';

  static final List<Permission> _androidMeshPermissions = <Permission>[
    Permission.location,
    Permission.nearbyWifiDevices,
    Permission.bluetoothScan,
    Permission.bluetoothConnect,
    Permission.bluetoothAdvertise,
  ];

  static final List<Permission> _androidSilentRelayPermissions = <Permission>[
    Permission.bluetoothScan,
    Permission.bluetoothConnect,
    Permission.bluetoothAdvertise,
    Permission.nearbyWifiDevices,
    Permission.location,
    Permission.notification,
  ];

  /// Returns a per-category status snapshot for the first-launch Silent Relay
  /// onboarding checklist (always true on desktop/web).
  static Future<Map<String, bool>> getSilentRelayPermissionSnapshot() async {
    if (kIsWeb || !Platform.isAndroid) {
      return const {
        'bluetooth': true,
        'nearbyWifi': true,
        'location': true,
        'notifications': true,
      };
    }

    final btOk = await hasBluetoothPermissions();
    final locOk = await hasLocationPermission();
    final notifOk = await hasNotificationPermission();
    var nearbyOk = false;
    try {
      nearbyOk = await Permission.nearbyWifiDevices.isGranted
              .timeout(const Duration(seconds: 2)) ||
          locOk;
    } catch (_) {
      nearbyOk = locOk;
    }
    return {
      'bluetooth': btOk,
      'nearbyWifi': nearbyOk,
      'location': locOk,
      'notifications': notifOk,
    };
  }

  /// One-tap request for Bluetooth, Nearby Wi-Fi Devices, Location, and
  /// Notifications when activating Always-On Silent Relay on first launch.
  static Future<bool> requestAllSilentRelayPermissions() async {
    if (kIsWeb || !Platform.isAndroid) {
      return true;
    }
    try {
      final statuses = await _androidSilentRelayPermissions.request();
      final grantedNow = await hasMeshPermissions();
      final anyPermanent =
          (statuses[Permission.bluetoothScan]?.isPermanentlyDenied ?? false) ||
              (statuses[Permission.nearbyWifiDevices]?.isPermanentlyDenied ??
                  false) ||
              (statuses[Permission.location]?.isPermanentlyDenied ?? false);
      if (!grantedNow && anyPermanent) {
        await openAppSettings();
        return await hasMeshPermissions();
      }
      return grantedNow;
    } catch (_) {
      return false;
    }
  }

  /// Returns true if desktop, or if required Android discovery permissions are granted.
  static Future<bool> hasMeshPermissions() async {
    if (kIsWeb || !Platform.isAndroid) {
      return true;
    }

    try {
      final nativeGranted = await _nativeChannel
          .invokeMethod<bool>('hasDiscoveryPermissions')
          .timeout(const Duration(seconds: 2));
      if (nativeGranted == true) {
        await _saveGrantedFlag(true);
        return true;
      }
      if (nativeGranted == false) {
        await _saveGrantedFlag(false);
        return false;
      }
    } catch (_) {}

    try {
      final nearbyOk = await Permission.nearbyWifiDevices.isGranted
          .timeout(const Duration(seconds: 2));
      final locationOk = await Permission.location.isGranted
              .timeout(const Duration(seconds: 2)) ||
          await Permission.locationWhenInUse.isGranted
              .timeout(const Duration(seconds: 2));
      final bleScan = await Permission.bluetoothScan.status
          .timeout(const Duration(seconds: 2));
      final bleOk = bleScan.isGranted || bleScan.isRestricted;
      final granted = (nearbyOk || locationOk) && bleOk;
      await _saveGrantedFlag(granted);
      return granted;
    } catch (_) {
      return await _readGrantedFlag();
    }
  }

  /// Requests all required discovery permissions on Android 8 - 15.
  /// Automatically skips on Windows/Linux and opens App Settings if permanently denied.
  static Future<bool> requestMeshPermissions() async {
    if (kIsWeb || !Platform.isAndroid) {
      return true;
    }

    try {
      final statuses = await _androidMeshPermissions.request();
      final grantedNow = await hasMeshPermissions();
      if (grantedNow) {
        return true;
      }

      final corePermanentlyDenied =
          (statuses[Permission.location]?.isPermanentlyDenied ?? false) ||
              (statuses[Permission.nearbyWifiDevices]?.isPermanentlyDenied ??
                  false) ||
              (statuses[Permission.bluetoothScan]?.isPermanentlyDenied ?? false);

      if (corePermanentlyDenied) {
        await openAppSettings();
        return await hasMeshPermissions();
      }

      return false;
    } catch (_) {
      return false;
    }
  }

  /// Requests microphone permission cleanly for offline Wi-Fi voice calls.
  static Future<bool> requestMicrophonePermission() async {
    if (kIsWeb || !Platform.isAndroid) {
      return true;
    }

    try {
      if (await Permission.microphone.isGranted) {
        return true;
      }
      final status = await Permission.microphone.request();
      if (status.isGranted) {
        return true;
      }
      if (status.isPermanentlyDenied) {
        await openAppSettings();
        return await Permission.microphone.isGranted;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  /// Requests Camera + Microphone permissions for offline Wi-Fi video calls.
  static Future<bool> requestVideoCallPermissions() async {
    if (kIsWeb || !Platform.isAndroid) {
      return true;
    }
    try {
      final statuses = await [
        Permission.camera,
        Permission.microphone,
      ].request();
      final camOk = statuses[Permission.camera]?.isGranted ?? false;
      final micOk = statuses[Permission.microphone]?.isGranted ?? false;
      if (camOk && micOk) return true;
      if ((statuses[Permission.camera]?.isPermanentlyDenied ?? false) ||
          (statuses[Permission.microphone]?.isPermanentlyDenied ?? false)) {
        await openAppSettings();
        return await Permission.camera.isGranted &&
            await Permission.microphone.isGranted;
      }
      return micOk; // allow audio-only fallback if camera denied
    } catch (_) {
      return false;
    }
  }

  /// Requests foreground location permission for offline GPS sharing.
  static Future<bool> requestLocationPermission() async {
    if (kIsWeb || !Platform.isAndroid) {
      return true;
    }
    try {
      if (await Permission.locationWhenInUse.isGranted ||
          await Permission.location.isGranted) {
        return true;
      }
      final status = await Permission.locationWhenInUse.request();
      if (status.isGranted) return true;
      if (status.isPermanentlyDenied) {
        await openAppSettings();
        return await Permission.locationWhenInUse.isGranted;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  /// Requests camera permission for QR friend scanning on Android.
  static Future<bool> requestCameraPermission() async {
    if (kIsWeb || !Platform.isAndroid) {
      return true;
    }
    try {
      if (await Permission.camera.isGranted) {
        return true;
      }
      final status = await Permission.camera.request();
      if (status.isGranted) return true;
      if (status.isPermanentlyDenied) {
        await openAppSettings();
        return await Permission.camera.isGranted;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  /// Requests notification permission on Android 13+.
  static Future<bool> hasNotificationPermission() async {
    if (kIsWeb || !Platform.isAndroid) return true;
    try {
      return await Permission.notification.isGranted
          .timeout(const Duration(seconds: 2));
    } catch (_) {
      return true;
    }
  }

  static Future<bool> requestNotificationPermission() async {
    if (kIsWeb || !Platform.isAndroid) return true;
    try {
      if (await Permission.notification.isGranted) return true;
      final status = await Permission.notification.request();
      if (status.isGranted) return true;
      if (status.isPermanentlyDenied) {
        await openAppSettings();
        return await Permission.notification.isGranted;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> hasBluetoothPermissions() async {
    if (kIsWeb || !Platform.isAndroid) return true;
    try {
      final scan = await Permission.bluetoothScan.status
          .timeout(const Duration(seconds: 2));
      final conn = await Permission.bluetoothConnect.status
          .timeout(const Duration(seconds: 2));
      final scanOk = scan.isGranted || scan.isRestricted;
      final connOk = conn.isGranted || conn.isRestricted;
      return scanOk && connOk;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> requestBluetoothPermissions() async {
    if (kIsWeb || !Platform.isAndroid) return true;
    try {
      final statuses = await [
        Permission.bluetoothScan,
        Permission.bluetoothConnect,
        Permission.bluetoothAdvertise,
      ].request();
      final scanOk = statuses[Permission.bluetoothScan]?.isGranted ?? true;
      final connOk = statuses[Permission.bluetoothConnect]?.isGranted ?? true;
      if (scanOk && connOk) return true;
      if ((statuses[Permission.bluetoothScan]?.isPermanentlyDenied ?? false) ||
          (statuses[Permission.bluetoothConnect]?.isPermanentlyDenied ??
              false)) {
        await openAppSettings();
      }
      return await hasBluetoothPermissions();
    } catch (_) {
      return false;
    }
  }

  static Future<bool> hasWifiDiscoveryPermissions() async {
    if (kIsWeb || !Platform.isAndroid) return true;
    try {
      final nearby = await Permission.nearbyWifiDevices.isGranted
          .timeout(const Duration(seconds: 2));
      final loc = await Permission.location.isGranted
          .timeout(const Duration(seconds: 2));
      return nearby || loc;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> hasLocationPermission() async {
    if (kIsWeb || !Platform.isAndroid) return true;
    try {
      return await Permission.locationWhenInUse.isGranted
              .timeout(const Duration(seconds: 2)) ||
          await Permission.location.isGranted
              .timeout(const Duration(seconds: 2));
    } catch (_) {
      return false;
    }
  }

  static Future<void> _saveGrantedFlag(bool value) async {
    try {
      final prefs = await SharedPreferences.getInstance()
          .timeout(const Duration(seconds: 1));
      await prefs.setBool(_permPrefKey, value);
    } catch (_) {}
  }

  static Future<bool> _readGrantedFlag() async {
    try {
      final prefs = await SharedPreferences.getInstance()
          .timeout(const Duration(seconds: 1));
      return prefs.getBool(_permPrefKey) ?? false;
    } catch (_) {
      return false;
    }
  }
}
