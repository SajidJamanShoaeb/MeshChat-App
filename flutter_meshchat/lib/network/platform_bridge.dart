import 'dart:async';
import 'dart:io';
import 'package:flutter/services.dart';

import '../services/permission_service.dart';
import 'desktop_audio_bridge.dart';

class PlatformBridge {
  static const _wifiChannel = MethodChannel('meshchat/wifi_p2p');
  static const _wifiEvents = EventChannel('meshchat/wifi_p2p_events');
  static const _serviceChannel = MethodChannel('meshchat/service');
  static const _audioChannel = MethodChannel('meshchat/audio_player');
  static const _micEvents = EventChannel('meshchat/audio_mic');

  static Stream<Map<dynamic, dynamic>> wifiEventsStream() {
    if (!Platform.isAndroid) return const Stream.empty();
    return _wifiEvents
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

  static Future<Map<String, dynamic>> startWifiAware({
    required String username,
    int port = 45454,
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
  }) async {
    if (!Platform.isAndroid) return;
    await _safeInvoke(_serviceChannel, 'startForegroundMesh', {
      'peerCount': peerCount,
      'relayedCount': relayedCount,
      'extenderOn': extenderOn,
    });
  }

  static Future<void> stopForegroundMesh() async {
    if (!Platform.isAndroid) return;
    await _safeInvoke(_serviceChannel, 'stopForegroundMesh');
  }

  static Future<void> requestIgnoreBatteryOptimizations() async {
    if (!Platform.isAndroid) return;
    await _safeInvoke(_serviceChannel, 'requestIgnoreBatteryOptimizations');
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
}
