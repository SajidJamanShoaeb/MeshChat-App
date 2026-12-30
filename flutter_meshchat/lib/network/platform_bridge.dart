import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:flutter/services.dart';

import '../models/mesh_models.dart';
import '../services/permission_service.dart';
import 'desktop_audio_bridge.dart';

class PlatformBridge {
  static const _wifiChannel = MethodChannel('meshchat/wifi_p2p');
  static const _wifiEvents = EventChannel('meshchat/wifi_p2p_events');
  static const _serviceChannel = MethodChannel('meshchat/service');
  static const _audioChannel = MethodChannel('meshchat/audio_player');
  static const _micEvents = EventChannel('meshchat/audio_mic');
  static const _compassEvents = EventChannel('meshchat/compass');
  static const _gpsEvents = EventChannel('meshchat/gps');
  static const _videoCameraEvents = EventChannel('meshchat/video_camera');
  static const _bleWakeupEvents = EventChannel('meshchat/ble_wakeup');

  static Timer? _desktopSosTimer;
  static int _desktopSosSampleIdx = 0;
  static bool _desktopSosActive = false;

  static Stream<Map<dynamic, dynamic>> wifiEventsStream() {
    if (!Platform.isAndroid) return const Stream.empty();
    return _wifiEvents
        .receiveBroadcastStream()
        .where((event) => event is Map)
        .cast<Map<dynamic, dynamic>>();
  }

  static Stream<bool> screenStateStream() {
    if (!Platform.isAndroid) return const Stream.empty();
    return wifiEventsStream()
        .where((e) => e['event'] == 'screenState' && e['isScreenOn'] is bool)
        .map((e) => e['isScreenOn'] as bool);
  }

  static Stream<bool> gsmCallStateStream() {
    if (!Platform.isAndroid) return const Stream.empty();
    return wifiEventsStream()
        .where((e) => e['event'] == 'gsmCallState' && e['inGsmCall'] is bool)
        .map((e) => e['inGsmCall'] as bool);
  }

  static Stream<Map<dynamic, dynamic>> bleWakeupEventsStream() {
    if (!Platform.isAndroid) return const Stream.empty();
    return _bleWakeupEvents
        .receiveBroadcastStream()
        .where((event) => event is Map)
        .cast<Map<dynamic, dynamic>>();
  }

  static Future<bool> requestWifiMeshPermissions() {
    return PermissionService.requestMeshPermissions();
  }

  static Future<bool> hasWifiMeshPermissions() {
    return PermissionService.hasMeshPermissions();
  }

  static Future<bool> requestMicrophonePermission() {
    return PermissionService.requestMicrophonePermission();
  }

  static Future<bool> ensureLocationEnabled() async {
    if (!Platform.isAndroid) return true;
    try {
      final ok = await _wifiChannel
          .invokeMethod<bool>('ensureLocationEnabled')
          .timeout(const Duration(seconds: 25));
      return ok ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> ensureWifiEnabled() async {
    if (!Platform.isAndroid) return true;
    try {
      final ok = await _wifiChannel
          .invokeMethod<bool>('ensureWifiEnabled')
          .timeout(const Duration(seconds: 25));
      return ok ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> ensureBluetoothEnabled() async {
    if (!Platform.isAndroid) return true;
    try {
      final ok = await _wifiChannel
          .invokeMethod<bool>('ensureBluetoothEnabled')
          .timeout(const Duration(seconds: 25));
      return ok ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Chains GPS/Location -> Wi-Fi -> Bluetooth auto-enable prompts sequentially on Android.
  /// Returns true immediately on Windows, Linux, and macOS.
  static Future<bool> ensureHardwareServicesEnabled() async {
    if (!Platform.isAndroid) return true;
    final gpsOk = await ensureLocationEnabled();
    final wifiOk = await ensureWifiEnabled();
    await ensureBluetoothEnabled();
    return gpsOk && wifiOk;
  }

  static Future<List<String>> scanWifiSsids() async {
    if (!Platform.isAndroid) return const [];
    try {
      final list = await _wifiChannel
          .invokeMethod<List<dynamic>>('scanWifiSsids')
          .timeout(const Duration(seconds: 4));
      return list?.whereType<String>().toList() ?? const [];
    } catch (_) {
      return const [];
    }
  }

  static Future<Map<String, dynamic>> getWifiConnectionStatus() async {
    if (!Platform.isAndroid) {
      return const {
        'wifiEnabled': true,
        'hasRegularWifi': false,
        'hasAnyWifiConnection': false,
        'hasInternet': false,
        'ssid': '',
      };
    }
    try {
      final res = await _wifiChannel
          .invokeMethod<Map>('getWifiConnectionStatus')
          .timeout(const Duration(seconds: 2));
      return res?.cast<String, dynamic>() ?? const {};
    } catch (_) {
      return const {};
    }
  }

  static Future<void> _safeInvoke(MethodChannel ch, String method, [Map<String, dynamic>? args]) async {
    try {
      await ch.invokeMethod(method, args).timeout(const Duration(seconds: 2));
    } catch (_) {}
  }

  static Future<void> initWifiP2p() async {
    if (!Platform.isAndroid) return;
    await _safeInvoke(_wifiChannel, 'initWifiP2p');
  }

  static Future<void> advertiseDnsSd({
    required String username,
    required String displayName,
    required String fingerprint,
    required int port,
  }) async {
    if (!Platform.isAndroid) return;
    await _safeInvoke(_wifiChannel, 'advertiseDnsSd', {
      'username': username,
      'displayName': displayName,
      'fingerprint': fingerprint,
      'port': port,
    });
  }

  static Future<void> discoverDnsSd() async {
    if (!Platform.isAndroid) return;
    await _safeInvoke(_wifiChannel, 'discoverDnsSd');
  }

  static Future<void> connectP2pPeer(String deviceAddress) async {
    if (!Platform.isAndroid) return;
    await _safeInvoke(_wifiChannel, 'connectPeer', {
      'deviceAddress': deviceAddress,
    });
  }

  static Future<void> acquireMulticastLock() async {
    if (!Platform.isAndroid) return;
    await _safeInvoke(_wifiChannel, 'acquireMulticastLock');
  }

  static Future<void> releaseMulticastLock() async {
    if (!Platform.isAndroid) return;
    await _safeInvoke(_wifiChannel, 'releaseMulticastLock');
  }

  static Future<void> stopWifiP2p() async {
    if (!Platform.isAndroid) return;
    await _safeInvoke(_wifiChannel, 'stopWifiP2p');
  }

  static Future<Map<String, dynamic>> createWifiDirectGroup() async {
    if (!Platform.isAndroid) return const {};
    try {
      final res = await _wifiChannel
          .invokeMethod<Map>('createWifiDirectGroup')
          .timeout(const Duration(seconds: 6));
      return res?.cast<String, dynamic>() ?? const {};
    } catch (_) {
      return const {};
    }
  }

  static Future<void> removeWifiDirectGroup() async {
    if (!Platform.isAndroid) return;
    await _safeInvoke(_wifiChannel, 'removeWifiDirectGroup');
  }

  static Future<bool> triggerWifiDirectDiscoveryPulse({
    int durationMs = 2500,
  }) async {
    if (!Platform.isAndroid) return false;
    try {
      final ok = await _wifiChannel
          .invokeMethod<bool>('triggerWifiDirectDiscoveryPulse', {
            'durationMs': durationMs,
          })
          .timeout(const Duration(seconds: 3));
      return ok ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> releaseP2pTransferSession() async {
    if (!Platform.isAndroid) return;
    await _safeInvoke(_wifiChannel, 'releaseWifiDirectTransferSession');
    await _safeInvoke(_serviceChannel, 'stopLocalOnlyHotspot');
  }

  static Future<Map<String, dynamic>> getBlePhyCapabilities() async {
    if (!Platform.isAndroid) {
      return {'codedPhySupported': false, 'activePhy': 'Standard BLE'};
    }
    try {
      final res = await _wifiChannel
          .invokeMethod<Map>('getBlePhyCapabilities')
          .timeout(const Duration(seconds: 2));
      return res?.cast<String, dynamic>() ?? const {};
    } catch (_) {
      return const {};
    }
  }

  static Future<bool> isLeCodedPhySupported() async {
    if (!Platform.isAndroid) return false;
    final caps = await getBlePhyCapabilities();
    return caps['codedPhySupported'] == true;
  }

  static Future<Map<String, dynamic>> startCodedPhyMesh(String username) async {
    if (!Platform.isAndroid) return const {'codedPhy': false, 'started': false};
    try {
      final res = await _wifiChannel
          .invokeMethod<Map>('startCodedPhyMesh', {'username': username})
          .timeout(const Duration(seconds: 3));
      return res?.cast<String, dynamic>() ?? const {};
    } catch (_) {
      return const {'codedPhy': false, 'started': false};
    }
  }

  static Future<void> stopCodedPhyMesh() async {
    if (!Platform.isAndroid) return;
    await _safeInvoke(_wifiChannel, 'stopCodedPhyMesh');
  }

  static Future<bool> registerBleWakeupFilter() async {
    if (!Platform.isAndroid) return false;
    try {
      final ok = await _wifiChannel
          .invokeMethod<bool>('registerBleWakeupFilter')
          .timeout(const Duration(seconds: 2));
      return ok ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> unregisterBleWakeupFilter() async {
    if (!Platform.isAndroid) return;
    await _safeInvoke(_wifiChannel, 'unregisterBleWakeupFilter');
  }

  static Future<bool> emitBleWakeupPulse({
    required String username,
    required int flag,
    int durationMs = 5000,
  }) async {
    if (!Platform.isAndroid) return false;
    try {
      final ok = await _wifiChannel
          .invokeMethod<bool>('emitBleWakeupPulse', {
            'username': username,
            'flag': flag,
            'durationMs': durationMs,
          })
          .timeout(const Duration(seconds: 2));
      return ok ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> stopBleWakeupPulse() async {
    if (!Platform.isAndroid) return;
    await _safeInvoke(_wifiChannel, 'stopBleWakeupPulse');
  }

  static Future<Map<String, dynamic>> startWifiAware({
    required String username,
    int port = 45455,
  }) async {
    if (!Platform.isAndroid) return const {'supported': false, 'started': false};
    try {
      final res = await _wifiChannel
          .invokeMethod<Map>('startWifiAware', {
            'username': username,
            'port': port,
          })
          .timeout(const Duration(seconds: 3));
      return res?.cast<String, dynamic>() ?? const {};
    } catch (_) {
      return const {'supported': false, 'started': false};
    }
  }

  static Future<void> stopWifiAware() async {
    if (!Platform.isAndroid) return;
    await _safeInvoke(_wifiChannel, 'stopWifiAware');
  }

  static Future<void> startForegroundMesh({
    required int peerCount,
    required int relayedCount,
    required bool extenderOn,
    bool rescueMode = false,
  }) async {
    if (!Platform.isAndroid) return;
    await _safeInvoke(_serviceChannel, 'startForegroundMesh', {
      'peerCount': peerCount,
      'relayedCount': relayedCount,
      'extenderOn': extenderOn,
      'rescueMode': rescueMode,
    });
  }

  static Future<void> stopForegroundMesh() async {
    if (!Platform.isAndroid) return;
    await _safeInvoke(_serviceChannel, 'stopForegroundMesh');
  }

  static Future<void> handoverBackgroundSocketsToFlutter() async {
    if (!Platform.isAndroid) return;
    await _safeInvoke(_serviceChannel, 'handoverBackgroundSocketsToFlutter');
  }

  static Future<void> notifyFlutterNetworkStopped() async {
    if (!Platform.isAndroid) return;
    await _safeInvoke(_serviceChannel, 'notifyFlutterNetworkStopped');
  }

  static Future<List<Map<String, dynamic>>> consumeBackgroundCachedPackets() async {
    if (!Platform.isAndroid) return const [];
    try {
      final raw = await _serviceChannel
          .invokeMethod<List<dynamic>>('consumeBackgroundCachedPackets')
          .timeout(const Duration(seconds: 4));
      if (raw == null) return const [];
      return raw
          .whereType<Map>()
          .map((m) => m.cast<String, dynamic>())
          .toList();
    } catch (_) {
      return const [];
    }
  }

  static Future<Map<String, dynamic>?> consumePendingLaunchRoute() async {
    if (!Platform.isAndroid) return null;
    try {
      final raw = await _serviceChannel
          .invokeMethod<Map>('consumePendingLaunchRoute')
          .timeout(const Duration(seconds: 2));
      return raw?.cast<String, dynamic>();
    } catch (_) {
      return null;
    }
  }

  static Stream<Map<String, dynamic>> notificationLaunchStream() {
    if (!Platform.isAndroid) return const Stream.empty();
    return wifiEventsStream()
        .where((e) => e['event'] == 'notificationLaunch')
        .map((e) => e.cast<String, dynamic>());
  }

  static Stream<Map<String, dynamic>> callActionStream() {
    if (!Platform.isAndroid) return const Stream.empty();
    return wifiEventsStream()
        .where((e) => e['event'] == 'callAction')
        .map((e) => e.cast<String, dynamic>());
  }

  static Future<Map<String, dynamic>?> consumeTransientIncomingCall() async {
    if (!Platform.isAndroid) return null;
    try {
      final raw = await _serviceChannel
          .invokeMethod<Map>('consumeTransientIncomingCall')
          .timeout(const Duration(seconds: 2));
      return raw?.cast<String, dynamic>();
    } catch (_) {
      return null;
    }
  }

  static Future<void> showIncomingCallNotification({
    required String peerUsername,
    required String peerDisplayName,
    required String callId,
    bool isVideo = false,
    int hopCount = 1,
    bool silent = true,
  }) async {
    if (!Platform.isAndroid) return;
    await _safeInvoke(_serviceChannel, 'showIncomingCallNotification', {
      'peerUsername': peerUsername,
      'peerDisplayName': peerDisplayName,
      'callId': callId,
      'isVideo': isVideo,
      'hopCount': hopCount,
      'silent': silent,
    });
  }

  static Future<void> cancelIncomingCallNotification({
    String? peerUsername,
    String? callId,
  }) async {
    if (!Platform.isAndroid) return;
    await _safeInvoke(_serviceChannel, 'cancelIncomingCallNotification', {
      if (peerUsername != null) 'peerUsername': peerUsername,
      if (callId != null) 'callId': callId,
    });
  }

  static Future<void> syncIncomingCallUi({
    required String phase,
    String? callerName,
    String? callId,
    required bool isMuted,
    required bool isSpeakerOn,
    required int durationSeconds,
  }) async {
    if (!Platform.isAndroid) return;
    await _safeInvoke(_serviceChannel, 'syncIncomingCallUi', {
      'phase': phase,
      if (callerName != null) 'callerName': callerName,
      if (callId != null) 'callId': callId,
      'isMuted': isMuted,
      'isSpeakerOn': isSpeakerOn,
      'durationSeconds': durationSeconds,
    });
  }

  static Future<bool> isIgnoringBatteryOptimizations() async {
    if (!Platform.isAndroid) return true;
    try {
      final ok = await _serviceChannel
          .invokeMethod<bool>('isIgnoringBatteryOptimizations')
          .timeout(const Duration(seconds: 2));
      return ok ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> requestIgnoreBatteryOptimizations() async {
    if (!Platform.isAndroid) return;
    await _safeInvoke(_serviceChannel, 'requestIgnoreBatteryOptimizations');
  }

  static Future<Map<String, dynamic>> getHealthDiagnostics() async {
    if (!Platform.isAndroid) {
      return {
        'bluetoothSupported': true,
        'bluetoothEnabled': true,
        'bluetoothPermOk': true,
        'wifiEnabled': true,
        'wifiPermOk': true,
        'locationEnabled': true,
        'locationPermOk': true,
        'notificationPermOk': true,
        'isIgnoringBatteryOptimizations': true,
        'foregroundServiceActive': true,
      };
    }
    try {
      final res = await _serviceChannel
          .invokeMethod<Map>('getHealthDiagnostics')
          .timeout(const Duration(seconds: 3));
      return res?.cast<String, dynamic>() ?? const {};
    } catch (_) {
      return const {};
    }
  }

  static Future<bool> requestNotificationPermission() async {
    if (!Platform.isAndroid) return true;
    try {
      final ok = await _serviceChannel
          .invokeMethod<bool>('requestNotificationPermission')
          .timeout(const Duration(seconds: 20));
      if (ok != null) return ok;
    } catch (_) {}
    return PermissionService.requestNotificationPermission();
  }

  static Future<Map<String, dynamic>> shareOfflineAppInstaller() async {
    if (Platform.isAndroid) {
      try {
        final res = await _serviceChannel
            .invokeMethod<Map>('shareAppApk')
            .timeout(const Duration(seconds: 15));
        return res?.cast<String, dynamic>() ??
            const {'ok': false, 'error': 'Empty response from Android share sheet'};
      } catch (e) {
        return {'ok': false, 'error': e.toString()};
      }
    }

    // Windows / Linux desktop offline app sharing: reveal/export running executable
    // or bundle folder so user can transfer it directly over USB, Bluetooth, or MeshChat.
    try {
      final exeFile = File(Platform.resolvedExecutable);
      if (!await exeFile.exists()) {
        return const {
          'ok': false,
          'error': 'Executable path could not be resolved on this desktop.',
        };
      }
      final appDir = exeFile.parent;
      final sizeBytes = await exeFile.length();
      if (Platform.isWindows) {
        await Process.start(
          'explorer.exe',
          ['/select,', exeFile.path],
          mode: ProcessStartMode.detached,
        );
      } else if (Platform.isLinux) {
        await Process.start(
          'xdg-open',
          [appDir.path],
          mode: ProcessStartMode.detached,
        );
      }
      return {
        'ok': true,
        'path': appDir.path,
        'exePath': exeFile.path,
        'sizeBytes': sizeBytes,
        'mode': 'desktop_folder_opened',
      };
    } catch (e) {
      return {'ok': false, 'error': e.toString()};
    }
  }

  static Future<Map<String, dynamic>> getOfflineInstallerInfo() async {
    if (Platform.isAndroid) {
      try {
        final res = await _serviceChannel
            .invokeMethod<Map>('getOfflineInstallerInfo')
            .timeout(const Duration(seconds: 15));
        return res?.cast<String, dynamic>() ??
            const {'ok': false, 'error': 'Empty response'};
      } catch (e) {
        return {'ok': false, 'error': e.toString()};
      }
    }

    // Windows / Linux desktop: prefer bundled/downloaded MeshChat*.apk if present,
    // otherwise report the running desktop binary cleanly.
    try {
      final exeFile = File(Platform.resolvedExecutable);
      final exeDir = exeFile.parent;
      final candidateDirs = <Directory>[
        exeDir,
        Directory('${exeDir.path}${Platform.pathSeparator}data${Platform.pathSeparator}flutter_assets'),
        Directory('${exeDir.path}${Platform.pathSeparator}assets'),
      ];
      final home = Platform.environment['USERPROFILE'] ??
          Platform.environment['HOME'] ??
          '';
      if (home.isNotEmpty) {
        candidateDirs.add(Directory('$home${Platform.pathSeparator}Downloads'));
      }

      File? apkMatch;
      for (final dir in candidateDirs) {
        if (!await dir.exists()) continue;
        await for (final entity in dir.list(followLinks: false)) {
          if (entity is File) {
            final lower = entity.path.toLowerCase();
            if (lower.endsWith('.apk') &&
                (lower.contains('meshchat') || lower.endsWith('app-release.apk'))) {
              apkMatch = entity;
              break;
            }
          }
        }
        if (apkMatch != null) break;
      }

      if (apkMatch != null && await apkMatch.exists()) {
        return {
          'ok': true,
          'sourcePath': apkMatch.path,
          'fileName': 'MeshChat.apk',
          'isApk': true,
          'versionName': '1.0.0',
          'sizeBytes': await apkMatch.length(),
        };
      }

      if (await exeFile.exists()) {
        final name = exeFile.uri.pathSegments.isNotEmpty
            ? exeFile.uri.pathSegments.last
            : (Platform.isWindows ? 'MeshChat.exe' : 'meshchat');
        return {
          'ok': true,
          'sourcePath': exeFile.path,
          'fileName': name,
          'isApk': false,
          'versionName': '1.0.0',
          'sizeBytes': await exeFile.length(),
        };
      }
      return const {'ok': false, 'error': 'No local installer binary found.'};
    } catch (e) {
      return {'ok': false, 'error': e.toString()};
    }
  }

  static Future<Map<String, dynamic>> shareOfflineAppViaBluetooth({
    String? desktopFilePath,
  }) async {
    if (Platform.isAndroid) {
      try {
        final res = await _serviceChannel
            .invokeMethod<Map>('shareAppViaBluetooth')
            .timeout(const Duration(seconds: 15));
        return res?.cast<String, dynamic>() ??
            const {'ok': false, 'error': 'Empty response from Bluetooth share'};
      } catch (e) {
        return {'ok': false, 'error': e.toString()};
      }
    }

    if (Platform.isWindows) {
      try {
        await Process.start('fsquirt.exe', [], mode: ProcessStartMode.detached);
        return const {
          'ok': true,
          'mode': 'windows_bluetooth_wizard',
        };
      } catch (_) {
        return shareOfflineAppInstaller();
      }
    }

    if (Platform.isLinux) {
      final targetPath = (desktopFilePath != null && desktopFilePath.isNotEmpty)
          ? desktopFilePath
          : Platform.resolvedExecutable;
      for (final bin in const ['bluetooth-sendto', 'blueman-sendto']) {
        try {
          final which = await Process.run('which', [bin]);
          if (which.exitCode == 0) {
            await Process.start(
              bin,
              [targetPath],
              mode: ProcessStartMode.detached,
            );
            return {
              'ok': true,
              'mode': 'linux_bluetooth_sendto',
              'path': targetPath,
            };
          }
        } catch (_) {}
      }
      return shareOfflineAppInstaller();
    }

    return shareOfflineAppInstaller();
  }

  static Future<bool> openWifiHotspotSettings() async {
    if (Platform.isAndroid) {
      try {
        final ok = await _serviceChannel
            .invokeMethod<bool>('openWifiHotspotSettings')
            .timeout(const Duration(seconds: 4));
        return ok ?? false;
      } catch (_) {
        return false;
      }
    }
    if (Platform.isWindows) {
      try {
        await Process.start(
          'cmd',
          ['/c', 'start', 'ms-settings:network-mobilehotspot'],
          mode: ProcessStartMode.detached,
        );
        return true;
      } catch (_) {
        return false;
      }
    }
    if (Platform.isLinux) {
      try {
        await Process.start(
          'nm-connection-editor',
          const [],
          mode: ProcessStartMode.detached,
        );
        return true;
      } catch (_) {
        return false;
      }
    }
    return false;
  }

  static Future<Map<String, dynamic>> startLocalOnlyHotspot() async {
    if (!Platform.isAndroid) return const {'started': false};
    try {
      final res = await _serviceChannel
          .invokeMethod<Map>('startLocalOnlyHotspot')
          .timeout(const Duration(seconds: 8));
      return res?.cast<String, dynamic>() ?? const {'started': false};
    } catch (_) {
      return const {'started': false};
    }
  }

  static Future<void> stopLocalOnlyHotspot() async {
    if (!Platform.isAndroid) return;
    await _safeInvoke(_serviceChannel, 'stopLocalOnlyHotspot');
  }

  static Future<Map<String, dynamic>> getBatteryTelemetry() async {
    if (!Platform.isAndroid) {
      return {
        'batteryPercent': 100,
        'isCharging': true,
        'isPowerSaveMode': false,
        'isIgnoringOptimizations': true,
      };
    }
    try {
      final res = await _serviceChannel
          .invokeMethod<Map>('getBatteryTelemetry')
          .timeout(const Duration(seconds: 2));
      return res?.cast<String, dynamic>() ?? const {};
    } catch (_) {
      return const {};
    }
  }

  static Future<bool> isScreenOn() async {
    if (!Platform.isAndroid) return true;
    try {
      final ok = await _serviceChannel
          .invokeMethod<bool>('isScreenInteractive')
          .timeout(const Duration(seconds: 2));
      return ok ?? true;
    } catch (_) {
      return true;
    }
  }

  static Future<bool> wakeScreenForAlert({int durationMs = 3500}) async {
    if (!Platform.isAndroid) return false;
    try {
      final ok = await _serviceChannel
          .invokeMethod<bool>('wakeScreenForAlert', {'durationMs': durationMs})
          .timeout(const Duration(seconds: 2));
      return ok ?? false;
    } catch (_) {
      return false;
    }
  }

  static Stream<Uint8List> micPcmStream() {
    if (Platform.isLinux || Platform.isWindows) {
      return DesktopAudioBridge.micPcmStream();
    }
    if (!Platform.isAndroid) return const Stream.empty();
    return _micEvents
        .receiveBroadcastStream()
        .where((event) => event is Uint8List)
        .cast<Uint8List>();
  }

  static Future<void> startMic({int sampleRate = 16000}) async {
    if (Platform.isLinux || Platform.isWindows) {
      await DesktopAudioBridge.startMic(sampleRate: sampleRate);
      return;
    }
    if (!Platform.isAndroid) return;
    await _safeInvoke(_audioChannel, 'startMic', {'sampleRate': sampleRate});
  }

  static Future<void> stopMic() async {
    if (Platform.isLinux || Platform.isWindows) {
      await DesktopAudioBridge.stopMic();
      return;
    }
    if (!Platform.isAndroid) return;
    await _safeInvoke(_audioChannel, 'stopMic');
  }

  static Future<void> startAudioPlayer({int sampleRate = 16000}) async {
    if (Platform.isLinux || Platform.isWindows) {
      await DesktopAudioBridge.startAudioPlayer(sampleRate: sampleRate);
      return;
    }
    if (!Platform.isAndroid) return;
    await _safeInvoke(_audioChannel, 'start', {'sampleRate': sampleRate});
  }

  static Future<void> writeAudioPcm(Uint8List pcm) async {
    if (Platform.isLinux || Platform.isWindows) {
      await DesktopAudioBridge.writeAudioPcm(pcm);
      return;
    }
    if (!Platform.isAndroid) return;
    await _safeInvoke(_audioChannel, 'writePcm', {'pcm': pcm});
  }

  static Future<void> setSpeakerphone(bool enabled) async {
    if (!Platform.isAndroid) return;
    await _safeInvoke(_audioChannel, 'setSpeakerphone', {'enabled': enabled});
  }

  static Future<void> stopAudioPlayer() async {
    if (Platform.isLinux || Platform.isWindows) {
      await DesktopAudioBridge.stopAudioPlayer();
      return;
    }
    if (!Platform.isAndroid) return;
    await _safeInvoke(_audioChannel, 'stop');
  }

  static Future<int> startNativeVoiceUdp({
    required String? targetIp,
    required int targetPort,
    int sampleRate = 16000,
    bool isSpeakerOn = true,
    bool isMuted = false,
  }) async {
    if (!Platform.isAndroid) return targetPort;
    try {
      final port = await _audioChannel.invokeMethod<int>(
        'startNativeVoiceUdp',
        {
          'targetIp': targetIp,
          'targetPort': targetPort,
          'sampleRate': sampleRate,
          'isSpeakerOn': isSpeakerOn,
          'isMuted': isMuted,
        },
      );
      return (port != null && port > 0) ? port : targetPort;
    } catch (_) {
      return 0;
    }
  }

  static Future<void> updateNativeVoiceEndpoint({
    required String targetIp,
    required int targetPort,
  }) async {
    if (!Platform.isAndroid) return;
    await _safeInvoke(
      _audioChannel,
      'updateNativeVoiceEndpoint',
      {'targetIp': targetIp, 'targetPort': targetPort},
    );
  }

  static Future<void> setNativeVoiceMuted(bool muted) async {
    if (!Platform.isAndroid) return;
    await _safeInvoke(_audioChannel, 'setNativeVoiceMuted', {'muted': muted});
  }

  static Future<void> setNativeVoiceSpeaker(bool enabled) async {
    if (!Platform.isAndroid) return;
    await _safeInvoke(
      _audioChannel,
      'setNativeVoiceSpeaker',
      {'enabled': enabled},
    );
  }

  static Future<void> setNativeVoicePaused(bool paused) async {
    if (!Platform.isAndroid) return;
    await _safeInvoke(_audioChannel, 'setNativeVoicePaused', {'paused': paused});
  }

  static Future<Map<String, dynamic>> getNativeVoiceStats() async {
    if (!Platform.isAndroid) return const {};
    try {
      final raw = await _audioChannel.invokeMethod<Map>('getNativeVoiceStats');
      if (raw == null) return const {};
      return raw.map((k, v) => MapEntry(k.toString(), v));
    } catch (_) {
      return const {};
    }
  }

  static Future<void> stopNativeVoiceUdp() async {
    if (!Platform.isAndroid) return;
    await _safeInvoke(_audioChannel, 'stopNativeVoiceUdp');
  }

  static Future<void> startIncomingRingtone() async {
    if (!Platform.isAndroid) return;
    await _safeInvoke(_audioChannel, 'startIncomingRingtone');
  }

  static Future<void> startOutgoingDialTone() async {
    if (!Platform.isAndroid) return;
    await _safeInvoke(_audioChannel, 'startOutgoingDialTone');
  }

  static Future<void> stopRingAndDialTones() async {
    if (!Platform.isAndroid) return;
    await _safeInvoke(_audioChannel, 'stopRingAndDialTones');
  }

  static Future<void> startSosAlarm() async {
    if (Platform.isAndroid) {
      await _safeInvoke(_audioChannel, 'startSosAlarm');
      return;
    }
    if (Platform.isLinux || Platform.isWindows) {
      await stopSosAlarm();
      _desktopSosActive = true;
      _desktopSosSampleIdx = 0;
      await DesktopAudioBridge.startAudioPlayer(sampleRate: 16000);
      if (!_desktopSosActive) return;
      const chunkSamples = 320; // 20ms @ 16kHz
      const cycleSamples = 32000; // 2.0s cycle
      const activeSamples = 22400; // 1.4s active
      _desktopSosTimer = Timer.periodic(const Duration(milliseconds: 20), (_) {
        if (!_desktopSosActive) return;
        final buf = ByteData(chunkSamples * 2);
        for (var i = 0; i < chunkSamples; i++) {
          final pos = _desktopSosSampleIdx % cycleSamples;
          var sample = 0;
          if (pos < activeSamples) {
            final t = _desktopSosSampleIdx / 16000.0;
            final sweep = (pos % 4000) / 4000.0;
            final freq = 880.0 + sweep * 500.0;
            final wave = math.sin(2.0 * math.pi * freq * t);
            sample = (wave * 20000).round().clamp(-32767, 32767);
          }
          buf.setInt16(i * 2, sample, Endian.little);
          _desktopSosSampleIdx++;
        }
        unawaited(DesktopAudioBridge.writeAudioPcm(buf.buffer.asUint8List()));
      });
    }
  }

  static Future<void> stopSosAlarm() async {
    if (Platform.isAndroid) {
      await _safeInvoke(_audioChannel, 'stopSosAlarm');
      return;
    }
    _desktopSosActive = false;
    _desktopSosTimer?.cancel();
    _desktopSosTimer = null;
    if (Platform.isLinux || Platform.isWindows) {
      await DesktopAudioBridge.stopAudioPlayer();
    }
  }

  static Future<bool> setTorchEnabled(bool enabled) async {
    if (!Platform.isAndroid) return false;
    try {
      final ok = await _wifiChannel
          .invokeMethod<bool>('setTorchEnabled', {'enabled': enabled})
          .timeout(const Duration(seconds: 2));
      return ok ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> startRescueWhistle() async {
    if (Platform.isAndroid) {
      await _safeInvoke(_audioChannel, 'startRescueWhistle');
      return;
    }
    if (Platform.isLinux || Platform.isWindows) {
      await stopSosAlarm();
      _desktopSosActive = true;
      _desktopSosSampleIdx = 0;
      await DesktopAudioBridge.startAudioPlayer(sampleRate: 16000);
      if (!_desktopSosActive) return;
      const chunkSamples = 320; // 20ms @ 16kHz
      const cycleSamples = 27200; // 1.7s cycle
      const activeSamples = 20800; // 1.3s piercing whistle blast
      _desktopSosTimer = Timer.periodic(const Duration(milliseconds: 20), (_) {
        if (!_desktopSosActive) return;
        final buf = ByteData(chunkSamples * 2);
        for (var i = 0; i < chunkSamples; i++) {
          final pos = _desktopSosSampleIdx % cycleSamples;
          var sample = 0;
          if (pos < activeSamples) {
            final t = _desktopSosSampleIdx / 16000.0;
            final warble = (pos % 1600) < 800 ? 3180.0 : 3420.0;
            final wave = math.sin(2.0 * math.pi * warble * t);
            sample = (wave * 28000).round().clamp(-32767, 32767);
          }
          buf.setInt16(i * 2, sample, Endian.little);
          _desktopSosSampleIdx++;
        }
        unawaited(DesktopAudioBridge.writeAudioPcm(buf.buffer.asUint8List()));
      });
    }
  }

  static Future<void> stopRescueWhistle() async {
    if (Platform.isAndroid) {
      await _safeInvoke(_audioChannel, 'stopRescueWhistle');
      return;
    }
    await stopSosAlarm();
  }

  static Future<Uint8List?> getVideoThumbnail(String videoPath) async {
    if (videoPath.isEmpty) return null;
    if (Platform.isAndroid) {
      try {
        return await _serviceChannel
            .invokeMethod<Uint8List>('getVideoThumbnail', {'path': videoPath})
            .timeout(const Duration(seconds: 4));
      } catch (_) {
        return null;
      }
    }
    if (Platform.isLinux) {
      try {
        final tmp = '${Directory.systemTemp.path}/mc_thumb_${DateTime.now().microsecondsSinceEpoch}.jpg';
        final res = await Process.run('ffmpeg', [
          '-y',
          '-ss',
          '00:00:00.5',
          '-i',
          videoPath,
          '-vframes',
          '1',
          '-vf',
          'scale=320:-1',
          tmp,
        ]).timeout(const Duration(seconds: 4));
        if (res.exitCode == 0 && await File(tmp).exists()) {
          final bytes = await File(tmp).readAsBytes();
          unawaited(File(tmp).delete().catchError((_) => File(tmp)));
          return bytes;
        }
      } catch (_) {}
    }
    return null;
  }

  static Future<Map<String, dynamic>> saveMediaToPublicStorage({
    required String sourcePath,
    required String kind,
    required String fileName,
  }) async {
    if (!Platform.isAndroid) return const {'ok': false, 'error': 'Desktop handled in Dart'};
    try {
      final res = await _wifiChannel
          .invokeMethod<Map>('saveMediaToPublicStorage', {
            'path': sourcePath,
            'kind': kind,
            'fileName': fileName,
          })
          .timeout(const Duration(seconds: 12));
      return res?.cast<String, dynamic>() ?? const {'ok': false, 'error': 'Empty response'};
    } catch (e) {
      return {'ok': false, 'error': e.toString()};
    }
  }

  static Future<bool> openSavedFile({
    required String path,
    String mimeType = '*/*',
  }) async {
    if (path.isEmpty) return false;
    if (Platform.isAndroid) {
      try {
        final ok = await _wifiChannel
            .invokeMethod<bool>('openSavedFile', {
              'path': path,
              'mimeType': mimeType,
            })
            .timeout(const Duration(seconds: 4));
        return ok ?? false;
      } catch (_) {
        return false;
      }
    }
    if (Platform.isLinux) {
      try {
        await Process.start('xdg-open', [path], mode: ProcessStartMode.detached);
        return true;
      } catch (_) {
        return false;
      }
    }
    if (Platform.isWindows) {
      try {
        await Process.start('explorer', [path], mode: ProcessStartMode.detached);
        return true;
      } catch (_) {
        return false;
      }
    }
    return false;
  }

  static Future<Map<String, double>?> getCurrentGpsLocation() async {
    final fix = await getCurrentGpsFix();
    return fix?.toSimpleMap();
  }

  static Future<GpsFix?> getCurrentGpsFix() async {
    if (Platform.isAndroid) {
      try {
        final res = await _wifiChannel
            .invokeMethod<Map>('getCurrentLocation')
            .timeout(const Duration(seconds: 7));
        return GpsFix.fromMap(res);
      } catch (_) {
        return null;
      }
    }
    return null;
  }

  static Future<bool> startGpsPolling() async {
    if (!Platform.isAndroid) return false;
    try {
      final ok = await _wifiChannel
          .invokeMethod<bool>('startGpsPolling')
          .timeout(const Duration(seconds: 3));
      return ok ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> stopGpsPolling() async {
    if (!Platform.isAndroid) return;
    await _safeInvoke(_wifiChannel, 'stopGpsPolling');
  }

  static Stream<GpsFix> gpsLocationStream() {
    if (!Platform.isAndroid) return const Stream.empty();
    return _gpsEvents
        .receiveBroadcastStream()
        .where((event) => event is Map)
        .map((event) => GpsFix.fromMap(event as Map))
        .where((fix) => fix != null)
        .cast<GpsFix>();
  }

  static Future<bool> openMapLocation({
    required double lat,
    required double lng,
    String label = 'Shared Location',
  }) async {
    if (Platform.isAndroid) {
      try {
        final ok = await _wifiChannel
            .invokeMethod<bool>('openMapLocation', {
              'lat': lat,
              'lng': lng,
              'label': label,
            })
            .timeout(const Duration(seconds: 4));
        return ok ?? false;
      } catch (_) {
        return false;
      }
    }
    final url = 'https://www.openstreetmap.org/?mlat=$lat&mlon=$lng#map=16/$lat/$lng';
    if (Platform.isLinux) {
      try {
        await Process.start('xdg-open', [url], mode: ProcessStartMode.detached);
        return true;
      } catch (_) {}
    } else if (Platform.isWindows) {
      try {
        await Process.start('cmd', ['/c', 'start', '', url], mode: ProcessStartMode.detached);
        return true;
      } catch (_) {}
    }
    return false;
  }

  static Stream<double> compassHeadingStream() {
    if (!Platform.isAndroid) return const Stream.empty();
    return _compassEvents
        .receiveBroadcastStream()
        .where((event) => event is num)
        .map((event) => (event as num).toDouble());
  }

  static Stream<Uint8List> videoCameraFramesStream() {
    if (!Platform.isAndroid) return const Stream.empty();
    return _videoCameraEvents
        .receiveBroadcastStream()
        .where((event) => event is Uint8List)
        .cast<Uint8List>();
  }

  static Future<bool> startVideoCamera({
    bool front = true,
    int width = 280,
    int height = 210,
    int quality = 44,
  }) async {
    if (!Platform.isAndroid) return false;
    try {
      final ok = await _wifiChannel
          .invokeMethod<bool>('startVideoCamera', {
            'front': front,
            'width': width,
            'height': height,
            'quality': quality,
          })
          .timeout(const Duration(seconds: 4));
      return ok ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> switchVideoCamera({required bool front}) async {
    if (!Platform.isAndroid) return false;
    try {
      final ok = await _wifiChannel
          .invokeMethod<bool>('switchVideoCamera', {'front': front})
          .timeout(const Duration(seconds: 4));
      return ok ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> stopVideoCamera() async {
    if (!Platform.isAndroid) return;
    await _safeInvoke(_wifiChannel, 'stopVideoCamera');
  }
}
