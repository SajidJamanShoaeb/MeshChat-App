import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:permission_handler/permission_handler.dart';

/// Cross-platform permission helper for MeshChat.
/// - Returns true immediately on Windows, Linux, and macOS (no MissingPluginException).
/// - On Android (API 26 - 35), requests Location, Nearby Wi-Fi, and Bluetooth permissions.
/// - Opens Android App Settings if any required permission is permanently denied.
class PermissionService {
  static final List<Permission> _androidMeshPermissions = <Permission>[
    Permission.location,
    Permission.nearbyWifiDevices,
    Permission.bluetoothScan,
    Permission.bluetoothConnect,
    Permission.bluetoothAdvertise,
  ];

  /// Returns true if desktop, or if required Android discovery permissions are already granted.
  static Future<bool> hasMeshPermissions() async {
    if (kIsWeb || !Platform.isAndroid) {
      return true;
    }

    try {
      final locationGranted = await Permission.location.isGranted
          .timeout(const Duration(seconds: 2));
      final nearbyWifiGranted = await Permission.nearbyWifiDevices.isGranted
          .timeout(const Duration(seconds: 2));
      return locationGranted && nearbyWifiGranted;
    } catch (_) {
      return false;
    }
  }

  /// Requests all required discovery permissions on Android 8 - 15.
  /// Automatically skips on Windows/Linux and opens App Settings if permanently denied.
  static Future<bool> requestMeshPermissions() async {
    if (kIsWeb || !Platform.isAndroid) {
      return true;
    }

    try {
      final Map<Permission, PermissionStatus> statuses =
          await _androidMeshPermissions.request();

      final locationOk = statuses[Permission.location]?.isGranted ?? false;
      final nearbyWifiOk =
          statuses[Permission.nearbyWifiDevices]?.isGranted ?? false;
      final bleScanOk = statuses[Permission.bluetoothScan]?.isGranted ?? false;

      if (nearbyWifiOk && locationOk) {
        return true;
      }

      final corePermanentlyDenied =
          (statuses[Permission.location]?.isPermanentlyDenied ?? false) ||
              (statuses[Permission.nearbyWifiDevices]?.isPermanentlyDenied ??
                  false) ||
              (statuses[Permission.bluetoothScan]?.isPermanentlyDenied ?? false);

      if (!nearbyWifiOk && !locationOk && corePermanentlyDenied) {
        await openAppSettings();
        return false;
      }

      return nearbyWifiOk || locationOk || bleScanOk;
    } catch (_) {
      return false;
    }
  }

  /// Requests microphone permission cleanly for offline Wi-Fi UDP voice calls.
  static Future<bool> requestMicrophonePermission() async {
    if (kIsWeb || !Platform.isAndroid) {
      return true;
    }

    try {
      final status = await Permission.microphone.request();
      if (status.isPermanentlyDenied) {
        await openAppSettings();
        return false;
      }
      return status.isGranted;
    } catch (_) {
      return false;
    }
  }
}
