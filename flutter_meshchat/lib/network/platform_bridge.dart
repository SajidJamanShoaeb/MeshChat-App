import 'dart:async';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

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

  static Future<bool> requestWifiMeshPermissions() async {
    if (!Platform.isAndroid) return true;
    try {
      final statuses = await [
        Permission.nearbyWifiDevices,
        Permission.locationWhenInUse,
        Permission.notification,
      ].request().timeout(const Duration(seconds: 10));
      final nearbyOk = statuses[Permission.nearbyWifiDevices]?.isGranted ?? false;
      final locOk = statuses[Permission.locationWhenInUse]?.isGranted ?? false;
      return nearbyOk || locOk;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> hasWifiMeshPermissions() async {
    if (!Platform.isAndroid) return true;
    try {
      final nearby = await Permission.nearbyWifiDevices.isGranted
          .timeout(const Duration(seconds: 2));
      final loc = await Permission.locationWhenInUse.isGranted
          .timeout(const Duration(seconds: 2));
      return nearby || loc;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> requestMicrophonePermission() async {
    if (!Platform.isAndroid) return true;
    try {
      final status = await Permission.microphone.request();
      return status.isGranted;
    } catch (_) {
      return false;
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
    if (!Platform.isAndroid && !Platform.isWindows) return const Stream.empty();
    return _micEvents
        .receiveBroadcastStream()
        .where((event) => event is Uint8List)
        .cast<Uint8List>();
  }

  static Future<void> startMic({int sampleRate = 16000}) async {
    if (!Platform.isAndroid && !Platform.isWindows) return;
    await _safeInvoke(_audioChannel, 'startMic', {'sampleRate': sampleRate});
  }

  static Future<void> stopMic() async {
    if (!Platform.isAndroid && !Platform.isWindows) return;
    await _safeInvoke(_audioChannel, 'stopMic');
  }

  static Future<void> startAudioPlayer({int sampleRate = 16000}) async {
    if (!Platform.isAndroid && !Platform.isWindows) return;
    await _safeInvoke(_audioChannel, 'start', {'sampleRate': sampleRate});
  }

  static Future<void> writeAudioPcm(Uint8List pcm) async {
    if (!Platform.isAndroid && !Platform.isWindows) return;
    await _safeInvoke(_audioChannel, 'writePcm', {'pcm': pcm});
  }

  static Future<void> setSpeakerphone(bool enabled) async {
    if (!Platform.isAndroid && !Platform.isWindows) return;
    await _safeInvoke(_audioChannel, 'setSpeakerphone', {'enabled': enabled});
  }

  static Future<void> stopAudioPlayer() async {
    if (!Platform.isAndroid && !Platform.isWindows) return;
    await _safeInvoke(_audioChannel, 'stop');
  }
}
