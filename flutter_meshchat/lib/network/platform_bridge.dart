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
    final statuses = await [
      Permission.nearbyWifiDevices,
      Permission.locationWhenInUse,
      Permission.notification,
    ].request();
    final nearbyOk = statuses[Permission.nearbyWifiDevices]?.isGranted ?? false;
    final locOk = statuses[Permission.locationWhenInUse]?.isGranted ?? false;
    return nearbyOk || locOk;
  }

  static Future<bool> hasWifiMeshPermissions() async {
    if (!Platform.isAndroid) return true;
    final nearby = await Permission.nearbyWifiDevices.isGranted;
    final loc = await Permission.locationWhenInUse.isGranted;
    return nearby || loc;
  }

  static Future<bool> requestMicrophonePermission() async {
    if (!Platform.isAndroid) return true;
    final status = await Permission.microphone.request();
    return status.isGranted;
  }

  static Future<void> initWifiP2p() async {
    if (!Platform.isAndroid) return;
    await _wifiChannel.invokeMethod('initWifiP2p');
  }

  static Future<void> advertiseDnsSd({
    required String username,
    required String displayName,
    required String fingerprint,
    required int port,
  }) async {
    if (!Platform.isAndroid) return;
    await _wifiChannel.invokeMethod('advertiseDnsSd', {
      'username': username,
      'displayName': displayName,
      'fingerprint': fingerprint,
      'port': port,
    });
  }

  static Future<void> discoverDnsSd() async {
    if (!Platform.isAndroid) return;
    await _wifiChannel.invokeMethod('discoverDnsSd');
  }

  static Future<void> connectP2pPeer(String deviceAddress) async {
    if (!Platform.isAndroid) return;
    await _wifiChannel.invokeMethod('connectPeer', {
      'deviceAddress': deviceAddress,
    });
  }

  static Future<void> acquireMulticastLock() async {
    if (!Platform.isAndroid) return;
    await _wifiChannel.invokeMethod('acquireMulticastLock');
  }

  static Future<void> releaseMulticastLock() async {
    if (!Platform.isAndroid) return;
    await _wifiChannel.invokeMethod('releaseMulticastLock');
  }

  static Future<void> stopWifiP2p() async {
    if (!Platform.isAndroid) return;
    await _wifiChannel.invokeMethod('stopWifiP2p');
  }

  static Future<void> startForegroundMesh({
    required int peerCount,
    required int relayedCount,
    required bool extenderOn,
  }) async {
    if (!Platform.isAndroid) return;
    await _serviceChannel.invokeMethod('startForegroundMesh', {
      'peerCount': peerCount,
      'relayedCount': relayedCount,
      'extenderOn': extenderOn,
    });
  }

  static Future<void> stopForegroundMesh() async {
    if (!Platform.isAndroid) return;
    await _serviceChannel.invokeMethod('stopForegroundMesh');
  }

  static Future<void> requestIgnoreBatteryOptimizations() async {
    if (!Platform.isAndroid) return;
    await _serviceChannel.invokeMethod('requestIgnoreBatteryOptimizations');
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
    final res = await _serviceChannel.invokeMethod<Map>('getBatteryTelemetry');
    return res?.cast<String, dynamic>() ?? const {};
  }

  static Stream<Uint8List> micPcmStream() {
    return _micEvents
        .receiveBroadcastStream()
        .where((event) => event is Uint8List)
        .cast<Uint8List>();
  }

  static Future<void> startMic({int sampleRate = 16000}) async {
    await _audioChannel.invokeMethod('startMic', {'sampleRate': sampleRate});
  }

  static Future<void> stopMic() async {
    await _audioChannel.invokeMethod('stopMic');
  }

  static Future<void> startAudioPlayer({int sampleRate = 16000}) async {
    await _audioChannel.invokeMethod('start', {'sampleRate': sampleRate});
  }

  static Future<void> writeAudioPcm(Uint8List pcm) async {
    await _audioChannel.invokeMethod('writePcm', {'pcm': pcm});
  }

  static Future<void> setSpeakerphone(bool enabled) async {
    await _audioChannel.invokeMethod('setSpeakerphone', {'enabled': enabled});
  }

  static Future<void> stopAudioPlayer() async {
    await _audioChannel.invokeMethod('stop');
  }
}
