import 'dart:async';
import 'dart:io';
import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../network/platform_bridge.dart';

class NotificationSoundService {
  static final NotificationSoundService _instance = NotificationSoundService._();
  factory NotificationSoundService() => _instance;
  NotificationSoundService._();

  static const String _channelId = 'meshchat_messages_v1';
  static const String _channelName = 'Incoming Messages & Alerts';
  static const String _channelDesc =
      'Messenger/WhatsApp-style popup alerts for incoming MeshChat messages, media, and SOS.';
  static const String _urgentChannelId = 'meshchat_urgent_alerts_v1';
  static const String _urgentChannelName = 'Incoming Calls & Emergency SOS';
  static const String _urgentChannelDesc =
      'High-priority full-screen alerts that wake the screen for calls and SOS beacons.';

  final FlutterLocalNotificationsPlugin _notifications =
      FlutterLocalNotificationsPlugin();
  final AudioPlayer _notifyPlayer = AudioPlayer();
  final AudioPlayer _popPlayer = AudioPlayer();

  bool _initialized = false;
  int _lastNotifySoundMs = 0;
  int _lastPopSoundMs = 0;
  void Function(String? payload)? _onTapCallback;

  Future<void> initialize({
    required void Function(String? payload) onTapNotification,
  }) async {
    _onTapCallback = onTapNotification;
    if (_initialized) return;
    try {
      const androidSettings =
          AndroidInitializationSettings('@mipmap/ic_launcher');
      const linuxSettings = LinuxInitializationSettings(
        defaultActionName: 'Open Chat',
      );
      const windowsSettings = WindowsInitializationSettings(
        appName: 'MeshChat',
        appUserModelId: 'com.meshchat.app',
        guid: 'a7b3c9e1-4d2f-48a6-9c31-7e5f2d8b41a0',
      );
      const settings = InitializationSettings(
        android: androidSettings,
        linux: linuxSettings,
        windows: windowsSettings,
      );
      await _notifications.initialize(
        settings,
        onDidReceiveNotificationResponse: (NotificationResponse response) {
          _onTapCallback?.call(response.payload);
        },
      );

      if (Platform.isAndroid) {
        final androidImpl =
            _notifications.resolvePlatformSpecificImplementation<
                AndroidFlutterLocalNotificationsPlugin>();
        await androidImpl?.createNotificationChannel(
          const AndroidNotificationChannel(
            _channelId,
            _channelName,
            description: _channelDesc,
            importance: Importance.max,
            playSound: false,
            enableVibration: true,
          ),
        );
        await androidImpl?.createNotificationChannel(
          const AndroidNotificationChannel(
            _urgentChannelId,
            _urgentChannelName,
            description: _urgentChannelDesc,
            importance: Importance.max,
            playSound: false,
            enableVibration: true,
          ),
        );
      }

      await _notifyPlayer.setReleaseMode(ReleaseMode.stop);
      await _popPlayer.setReleaseMode(ReleaseMode.stop);
      _initialized = true;
    } catch (e) {
      debugPrint('NotificationSoundService init skipped: $e');
    }
  }

  Future<void> showMessageNotification({
    required String conversationKey,
    required String title,
    required String body,
    required bool showBanner,
    required bool playChime,
  }) async {
    if (playChime) {
      unawaited(playNotificationChime());
    }
    if (!showBanner) return;
    if (!_initialized) {
      await initialize(onTapNotification: _onTapCallback ?? (_) {});
    }
    try {
      final androidDetails = AndroidNotificationDetails(
        _channelId,
        _channelName,
        channelDescription: _channelDesc,
        importance: Importance.max,
        priority: Priority.high,
        playSound: false,
        enableVibration: true,
        category: AndroidNotificationCategory.message,
        styleInformation: BigTextStyleInformation(body),
      );
      const linuxDetails = LinuxNotificationDetails(
        urgency: LinuxNotificationUrgency.normal,
      );
      const windowsDetails = WindowsNotificationDetails(
        duration: WindowsNotificationDuration.short,
      );
      final details = NotificationDetails(
        android: androidDetails,
        linux: linuxDetails,
        windows: windowsDetails,
      );
      final id = conversationKey.hashCode & 0x7FFFFFFF;
      await _notifications.show(
        id,
        title,
        body,
        details,
        payload: conversationKey,
      );
    } catch (e) {
      debugPrint('showMessageNotification error: $e');
    }
  }

  Future<void> showUrgentFullScreenNotification({
    required String notificationKey,
    required String title,
    required String body,
    bool isCall = false,
    String? peerUsername,
    String? peerDisplayName,
    String? callId,
    bool isVideo = false,
    int hopCount = 1,
  }) async {
    if (isCall && Platform.isAndroid) {
      await PlatformBridge.showIncomingCallNotification(
        peerUsername: (peerUsername != null && peerUsername.isNotEmpty)
            ? peerUsername
            : notificationKey,
        peerDisplayName: (peerDisplayName != null && peerDisplayName.isNotEmpty)
            ? peerDisplayName
            : title,
        callId: callId ?? '',
        isVideo: isVideo,
        hopCount: hopCount,
        silent: true,
      );
      return;
    }
    if (!_initialized) {
      await initialize(onTapNotification: _onTapCallback ?? (_) {});
    }
    try {
      final androidDetails = AndroidNotificationDetails(
        _urgentChannelId,
        _urgentChannelName,
        channelDescription: _urgentChannelDesc,
        importance: Importance.max,
        priority: Priority.max,
        fullScreenIntent: true,
        playSound: false,
        enableVibration: true,
        ongoing: isCall,
        autoCancel: !isCall,
        category: isCall
            ? AndroidNotificationCategory.call
            : AndroidNotificationCategory.alarm,
        visibility: NotificationVisibility.public,
        styleInformation: BigTextStyleInformation(body),
      );
      final linuxDetails = LinuxNotificationDetails(
        urgency: LinuxNotificationUrgency.critical,
      );
      const windowsDetails = WindowsNotificationDetails(
        duration: WindowsNotificationDuration.long,
      );
      final details = NotificationDetails(
        android: androidDetails,
        linux: linuxDetails,
        windows: windowsDetails,
      );
      final id = ('urgent_$notificationKey').hashCode & 0x7FFFFFFF;
      await _notifications.show(
        id,
        title,
        body,
        details,
        payload: notificationKey,
      );
    } catch (e) {
      debugPrint('showUrgentFullScreenNotification error: $e');
    }
  }

  Future<void> playNotificationChime() async {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - _lastNotifySoundMs < 350) return;
    _lastNotifySoundMs = now;
    try {
      await _notifyPlayer.stop();
      await _notifyPlayer.setVolume(0.85);
      await _notifyPlayer.play(AssetSource('sounds/msg_notify.wav'));
    } catch (_) {}
  }

  Future<void> playInChatPop({required bool enabled}) async {
    if (!enabled) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - _lastPopSoundMs < 130) return;
    _lastPopSoundMs = now;
    try {
      await _popPlayer.stop();
      await _popPlayer.setVolume(0.45);
      await _popPlayer.play(AssetSource('sounds/chat_pop.wav'));
    } catch (_) {}
  }

  Future<void> cancelNotificationForConversation(String conversationKey) async {
    if (!_initialized) return;
    try {
      await _notifications.cancel(conversationKey.hashCode & 0x7FFFFFFF);
    } catch (_) {}
  }

  Future<void> cancelUrgentNotification(
    String notificationKey, {
    String? callId,
  }) async {
    if (Platform.isAndroid) {
      await PlatformBridge.cancelIncomingCallNotification(
        peerUsername: notificationKey,
        callId: callId,
      );
    }
    if (!_initialized) return;
    try {
      await _notifications.cancel(
        ('urgent_$notificationKey').hashCode & 0x7FFFFFFF,
      );
      await _notifications.cancel(notificationKey.hashCode & 0x7FFFFFFF);
    } catch (_) {}
  }

  Future<void> dispose() async {
    try {
      await _notifyPlayer.dispose();
      await _popPlayer.dispose();
    } catch (_) {}
  }
}
