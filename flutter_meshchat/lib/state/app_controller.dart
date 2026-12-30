import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../core/crypto/crypto_service.dart';
import '../core/crypto/identity_tag_helper.dart';
import '../core/db/local_database.dart';
import '../core/location/offline_location_helper.dart';
import '../core/media/image_compression_service.dart';
import '../models/mesh_models.dart';
import '../network/platform_bridge.dart';
import '../network/voice_call_engine.dart';
import '../network/wifi_mesh_engine.dart';
import '../services/app_lock_service.dart';
import '../services/notification_sound_service.dart';
import '../services/permission_service.dart';
import '../services/storage_manager_service.dart';
import '../services/survival_tools_service.dart';

class AppController extends ChangeNotifier {
  final LocalDatabase db = LocalDatabase();
  late final VoiceCallEngine voiceCallEngine;
  late final WifiMeshEngine meshEngine;

  LocalAccount? _account;
  UserMeshSettings _settings = const UserMeshSettings();
  List<PeerContact> _peers = [];
  List<MeshGroup> _groups = [];
  List<ChatMessage> _activeMessages = [];
  List<MeshStory> _stories = [];
  String? _selectedPeerUsername;
  String? _selectedGroupId;
  String? _authError;
  bool _isBusy = false;
  bool _isForeground = true;
  bool _hasPermissions = true;
  bool _hardwarePromptRunning = false;
  bool _didAutoPromptThisSession = false;
  bool _shouldShowFirstLaunchRelayPrompt = false;
  bool _shouldShowWelcomeOnboarding = false;
  VoiceCallPhase _lastObservedCallPhase = VoiceCallPhase.idle;
  String _lastObservedCallPeer = '';
  String _lastObservedCallId = '';
  String? _pendingAutoAcceptPeer;
  String? _pendingAutoAcceptCallId;
  int _pendingAutoAcceptUntilMs = 0;

  StreamSubscription<GpsFix>? _gpsSub;
  StreamSubscription<Map<String, dynamic>>? _bgLaunchSub;
  StreamSubscription<Map<String, dynamic>>? _callActionSub;
  Timer? _breadcrumbTimer;
  List<BreadcrumbPoint> _breadcrumbs = [];
  bool _isSosAlarmPlaying = false;
  bool _gpsPollingStarted = false;
  bool _sosBtnSnapRight = true;
  double _sosBtnYFraction = 0.48;
  bool _isAppLocked = false;
  bool _consumingBgPackets = false;
  String? _pendingLaunchConversationKey;
  DateTime? _backgroundedAt;
  final SurvivalToolsService survivalTools = SurvivalToolsService();
  final NotificationSoundService _notificationSound = NotificationSoundService();
  Function(String conversationKey)? _onNotificationOpenConversation;

  Function(String conversationKey)? get onNotificationOpenConversation =>
      _onNotificationOpenConversation;
  set onNotificationOpenConversation(
    Function(String conversationKey)? handler,
  ) {
    _onNotificationOpenConversation = handler;
    final pending = _pendingLaunchConversationKey;
    if (handler != null &&
        pending != null &&
        pending.isNotEmpty &&
        _account != null &&
        !_isAppLocked) {
      _pendingLaunchConversationKey = null;
      Future.microtask(() => openConversationFromNotification(pending));
    }
  }

  AppController() {
    voiceCallEngine = VoiceCallEngine()..addListener(_onVoiceCallChanged);
    meshEngine = WifiMeshEngine(db: db, voiceCallEngine: voiceCallEngine)
      ..addListener(notifyListeners);
    meshEngine.onPeersUpdated = _reloadPeers;
    meshEngine.onGroupsUpdated = _reloadGroups;
    meshEngine.onGroupDeleted = (groupId) {
      if (_selectedGroupId == groupId) {
        closeChat();
      }
      unawaited(_reloadGroups());
    };
    meshEngine.onStoriesUpdated = _reloadStories;
    meshEngine.onMessagesUpdated = (convKey) {
      if (_selectedPeerUsername == convKey ||
          (_selectedGroupId != null && convKey == 'group:$_selectedGroupId')) {
        _reloadMessages(convKey);
        if (_isForeground) {
          unawaited(meshEngine.markConversationRead(convKey));
        }
      }
    };
    meshEngine.onIncomingMessageNotification = _handleIncomingMessageNotification;
    meshEngine.onBatteryAutoRevertRescueMode = (pct) {
      if (_settings.disasterRescueModeEnabled) {
        unawaited(
          updateSettings(_settings.copyWith(disasterRescueModeEnabled: false)),
        );
      }
    };
    meshEngine.onSosAlertReceived = (alert) {
      if (_settings.sosBeaconEnabled &&
          voiceCallEngine.state.phase == VoiceCallPhase.idle) {
        _isSosAlarmPlaying = true;
        unawaited(PlatformBridge.startSosAlarm());
        if (Platform.isAndroid) {
          unawaited(PlatformBridge.wakeScreenForAlert(durationMs: 5000));
        }
        if (!_isForeground && _settings.messageNotificationsEnabled) {
          final kindLabel =
              alert.isPublicSos ? 'Public Disaster SOS' : 'Emergency SOS';
          unawaited(
            _notificationSound.showUrgentFullScreenNotification(
              notificationKey: 'sos:${alert.senderUsername}',
              title: '🚨 $kindLabel: ${alert.taggedDisplayName}',
              body:
                  'Battery ${alert.batteryPercent}% • ${alert.hopCount} hop • Tap to open Tactical Radar',
              isCall: false,
            ),
          );
        }
        notifyListeners();
      }
    };
    meshEngine.onSosStopReceived = (_) {
      final hasUnmuted = meshEngine.activeSosAlerts.any((a) => !a.isMuted);
      if (!hasUnmuted && _isSosAlarmPlaying) {
        _isSosAlarmPlaying = false;
        unawaited(PlatformBridge.stopSosAlarm());
        notifyListeners();
      }
    };
  }

  int _friendsPageLimit = 50;
  int _totalFriendsCount = 0;
  String _peerSearchQuery = '';
  int _activeMessageLimit = 80;
  int _totalActiveMessagesCount = 0;
  final Map<String, PeerContact> _peersByUsername = {};
  final Set<String> _verifiedFriendUsernames = {};
  List<PeerContact> _messageRequests = [];
  List<BlockedPeer> _blockedPeers = [];

  LocalAccount? get account => _account;
  UserMeshSettings get settings => _settings;
  List<PeerContact> get peers => _peers;
  List<PeerContact> get friends => _peers.where((p) => p.isFriend).toList();
  List<PeerContact> get messageRequests => List.unmodifiable(_messageRequests);
  List<MeshGroup> get groups => _groups;
  List<ChatMessage> get activeMessages => _activeMessages;
  List<MeshStory> get stories => _stories;
  String? get selectedPeerUsername => _selectedPeerUsername;
  String? get selectedGroupId => _selectedGroupId;
  String? get authError => _authError;
  bool get isBusy => _isBusy;
  String get peerSearchQuery => _peerSearchQuery;
  int get totalFriendsCount => _totalFriendsCount;
  bool get hasMoreFriends => friends.length < _totalFriendsCount;
  bool get hasMoreOlderMessages =>
      _activeMessages.length < _totalActiveMessagesCount;
  int get totalActiveMessagesCount => _totalActiveMessagesCount;
  GpsFix? get latestOwnGps => meshEngine.latestOwnGps;
  GpsFix? get relayedPhoneGps => meshEngine.relayedPhoneGps;
  GpsFix? get bestAvailableGps =>
      meshEngine.latestOwnGps ?? meshEngine.relayedPhoneGps;
  List<BreadcrumbPoint> get breadcrumbs => List.unmodifiable(_breadcrumbs);
  List<RadarPeerPin> get radarPeerPins => meshEngine.radarPeerPins;
  List<SosAlertInfo> get activeSosAlerts => meshEngine.activeSosAlerts;
  bool get isSelfSosActive => meshEngine.isSelfSosActive;
  bool get isSosAlarmPlaying => _isSosAlarmPlaying;
  bool get sosBtnSnapRight => _sosBtnSnapRight;
  double get sosBtnYFraction => _sosBtnYFraction;
  bool get isAppLocked => _isAppLocked;
  bool get shouldShowFirstLaunchRelayPrompt =>
      _shouldShowFirstLaunchRelayPrompt;
  bool get shouldShowWelcomeOnboarding => _shouldShowWelcomeOnboarding;
  List<BlockedPeer> get blockedPeers => List.unmodifiable(_blockedPeers);

  bool isPeerBlocked(String username) =>
      meshEngine.isPeerBlocked(username) ||
      _blockedPeers.any(
        (b) => b.blockedUsername == username.trim().toLowerCase(),
      );

  bool isVerifiedPeer(String username) =>
      _verifiedFriendUsernames.contains(username.trim().toLowerCase());

  PeerContact? findPeer(String username) =>
      _peersByUsername[username.trim().toLowerCase()];

  String tagForPeer(
    String username, {
    String? publicKeyBase64,
    String? hint,
  }) {
    final norm = username.trim().toLowerCase();
    final cached = _peersByUsername[norm];
    final pk = (publicKeyBase64 != null && publicKeyBase64.isNotEmpty)
        ? publicKeyBase64
        : (cached?.publicKeyBase64 ?? '');
    return IdentityTagHelper.shortHexTag(
      publicKeyBase64: pk,
      username: norm,
      tagHint: hint,
    );
  }

  /// Never shows the Android permission banner once permissions are granted
  /// OR while Wi-Fi/BLE mesh discovery is already actively running.
  bool get hasPermissions =>
      !Platform.isAndroid ||
      _hasPermissions ||
      meshEngine.isRunning ||
      meshEngine.discoveredPeers.isNotEmpty;

  PeerContact? get selectedPeer {
    if (_selectedPeerUsername == null) return null;
    final norm = _selectedPeerUsername!.trim().toLowerCase();
    final cached = _peersByUsername[norm];
    if (cached != null) return cached;
    for (final p in _peers) {
      if (p.username.toLowerCase() == norm) return p;
    }
    return null;
  }

  MeshGroup? get selectedGroup {
    if (_selectedGroupId == null) return null;
    for (final g in _groups) {
      if (g.groupId == _selectedGroupId) return g;
    }
    return null;
  }

  ThemeMode get themeMode {
    switch (_settings.themeOption) {
      case AppThemeOption.light:
        return ThemeMode.light;
      case AppThemeOption.dark:
        return ThemeMode.dark;
      case AppThemeOption.system:
        return ThemeMode.system;
    }
  }

  Future<LocalAccount> _ensureAccountSigningKeys(LocalAccount acc) async {
    if (acc.signingPublicKeyBase64.isNotEmpty &&
        acc.signingPrivateKeyJson.isNotEmpty) {
      return acc;
    }
    final sigKeys = await CryptoService.generateSigningKeyPair();
    final updated = acc.copyWith(
      signingPublicKeyBase64: sigKeys.publicKeyBase64,
      signingPrivateKeyJson: sigKeys.privateKeyJson,
    );
    await db.saveAccount(updated);
    return updated;
  }

  Future<void> initialize() async {
    try {
      unawaited(
        _notificationSound.initialize(
          onTapNotification: (payload) {
            if (payload != null && payload.isNotEmpty) {
              unawaited(openConversationFromNotification(payload));
            }
          },
        ),
      );
      await _loadSettings().timeout(const Duration(seconds: 3));
      final prefs = await SharedPreferences.getInstance();
      var activeUsername = await db
          .getSetting('active_username')
          .timeout(const Duration(seconds: 3));
      if ((activeUsername == null || activeUsername.isEmpty) &&
          (prefs.getBool('user_logged_in') ?? false)) {
        final savedUser = prefs.getString('saved_username') ?? '';
        if (savedUser.isNotEmpty) {
          activeUsername = savedUser;
          await db.setSetting('active_username', savedUser);
        }
      }
      if (activeUsername != null && activeUsername.isNotEmpty) {
        final loaded = await db
            .getAccount(activeUsername)
            .timeout(const Duration(seconds: 3));
        if (loaded != null) {
          _account = await _ensureAccountSigningKeys(loaded);
          await _persistAutoLoginPrefs(_account!);
        }
      }
      final welcomeDone =
          await db.getSetting('welcome_onboarding_done') == 'true';
      _shouldShowWelcomeOnboarding = !welcomeDone;
      _hasPermissions = await PlatformBridge.hasWifiMeshPermissions();
      if (Platform.isAndroid) {
        final setupDone =
            await db.getSetting('first_launch_relay_setup_done') == 'true';
        final permSnap = await PermissionService.getSilentRelayPermissionSnapshot();
        final batteryOk = await PlatformBridge.isIgnoringBatteryOptimizations();
        final allSilentRelayReady = (permSnap['bluetooth'] ?? false) &&
            (permSnap['nearbyWifi'] ?? false) &&
            (permSnap['location'] ?? false) &&
            (permSnap['notifications'] ?? false) &&
            batteryOk;
        _shouldShowFirstLaunchRelayPrompt = !setupDone && !allSilentRelayReady;
        if (_hasPermissions &&
            _settings.meshEnabled &&
            _settings.backgroundRunningEnabled) {
          unawaited(
            PlatformBridge.startForegroundMesh(
              peerCount: meshEngine.activeMeshPeerCount,
              relayedCount: meshEngine.packetsRelayed,
              extenderOn: _settings.meshExtenderEnabled,
              rescueMode: _settings.disasterRescueModeEnabled,
            ),
          );
        }
        _bgLaunchSub ??= PlatformBridge.notificationLaunchStream().listen((ev) {
          final conv = (ev['conversationKey'] as String? ?? '').trim();
          final act = (ev['action'] as String? ?? '').trim();
          final cid = (ev['callId'] as String? ?? '').trim();
          if (conv.isNotEmpty) {
            unawaited(
              _consumeBackgroundPacketsAndLaunchRoute(
                overrideConversationKey: conv,
                overrideAction: act,
                overrideCallId: cid,
              ),
            );
          }
        });
        _callActionSub ??= PlatformBridge.callActionStream().listen((ev) {
          final act = (ev['action'] as String? ?? '').trim();
          final phase = voiceCallEngine.state.phase;
          if (act == 'decline') {
            _pendingAutoAcceptPeer = null;
            _pendingAutoAcceptCallId = null;
            if (phase == VoiceCallPhase.incomingRinging) {
              unawaited(meshEngine.declineOrEndCall());
            }
          } else if (act == 'accept') {
            if (phase == VoiceCallPhase.incomingRinging) {
              unawaited(meshEngine.acceptIncomingCall());
            }
          } else if (act == 'end') {
            if (phase != VoiceCallPhase.idle) {
              unawaited(meshEngine.declineOrEndCall());
            }
          } else if (act == 'toggleMute') {
            if (phase != VoiceCallPhase.idle) {
              voiceCallEngine.toggleMute();
            }
          } else if (act == 'toggleSpeaker') {
            if (phase != VoiceCallPhase.idle) {
              unawaited(voiceCallEngine.toggleSpeaker());
            }
          }
        });
      }
      unawaited(StorageManagerService.autoCleanExpiredCache());
      if (_account != null) {
        if (_settings.appLockEnabled &&
            (_settings.hasAppPin || _settings.biometricLockEnabled)) {
          _isAppLocked = true;
        }
        await db.markAllPeersOffline(_account!.username);
        await _reloadBlockedPeers(_account!.username);
        await _reloadPeers();
        await _reloadGroups();
        await _reloadStories();
        await _loadBreadcrumbs(_account!.username);
        unawaited(_syncGpsAndBreadcrumbs());
        unawaited(_syncMeshSafely());
        unawaited(_consumeBackgroundPacketsAndLaunchRoute());
      }
    } catch (_) {
      // Proceed cleanly to Auth screen if local startup checks fail
    } finally {
      notifyListeners();
    }
  }

  Future<void> _persistAutoLoginPrefs(LocalAccount account) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('user_logged_in', true);
      await prefs.setString('saved_username', account.username);
      await prefs.setString('saved_peer_id', account.username);
      await prefs.setString('saved_display_name', account.displayName);
    } catch (_) {}
  }

  Future<void> _clearAutoLoginPrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('user_logged_in', false);
      await prefs.remove('saved_username');
      await prefs.remove('saved_peer_id');
      await prefs.remove('saved_display_name');
    } catch (_) {}
  }

  Future<void> activateSilentRelayFromFirstLaunch() async {
    if (!Platform.isAndroid) {
      _shouldShowFirstLaunchRelayPrompt = false;
      notifyListeners();
      return;
    }
    _hardwarePromptRunning = true;
    try {
      await PermissionService.requestAllSilentRelayPermissions();
      _hasPermissions = await PlatformBridge.hasWifiMeshPermissions();

      final batteryOk = await PlatformBridge.isIgnoringBatteryOptimizations();
      if (!batteryOk) {
        await PlatformBridge.requestIgnoreBatteryOptimizations();
      }

      _didAutoPromptThisSession = true;
      await PlatformBridge.ensureHardwareServicesEnabled();

      _settings = _settings.copyWith(
        meshEnabled: true,
        meshExtenderEnabled: true,
        backgroundRunningEnabled: true,
        internetSosBridgeEnabled: true,
        messageNotificationsEnabled: true,
        chatSoundsEnabled: true,
      );
      await updateSettings(_settings);

      await PlatformBridge.startForegroundMesh(
        peerCount: meshEngine.activeMeshPeerCount,
        relayedCount: meshEngine.packetsRelayed,
        extenderOn: _settings.meshExtenderEnabled,
        rescueMode: _settings.disasterRescueModeEnabled,
      );

      await db.setSetting('first_launch_relay_setup_done', 'true');
      _shouldShowFirstLaunchRelayPrompt = false;
      notifyListeners();

      await _syncMeshSafely();
      if (_account != null && hasPermissions) {
        await meshEngine.manualScanBurst();
        unawaited(meshEngine.reconnectSavedFriendsBurst());
      }
    } catch (_) {
      await db.setSetting('first_launch_relay_setup_done', 'true');
      _shouldShowFirstLaunchRelayPrompt = false;
      notifyListeners();
    } finally {
      _hardwarePromptRunning = false;
    }
  }

  void _onVoiceCallChanged() {
    final st = voiceCallEngine.state;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    if (st.phase == VoiceCallPhase.incomingRinging &&
        _lastObservedCallPhase != VoiceCallPhase.incomingRinging) {
      _lastObservedCallPeer = st.peerUsername;
      _lastObservedCallId = st.callId;

      final matchesAutoAccept = _pendingAutoAcceptPeer != null &&
          nowMs <= _pendingAutoAcceptUntilMs &&
          (_pendingAutoAcceptPeer == st.peerUsername.trim().toLowerCase() ||
              (_pendingAutoAcceptCallId != null &&
                  _pendingAutoAcceptCallId!.isNotEmpty &&
                  _pendingAutoAcceptCallId == st.callId));
      if (matchesAutoAccept) {
        _pendingAutoAcceptPeer = null;
        _pendingAutoAcceptCallId = null;
        _lastObservedCallPhase = st.phase;
        unawaited(_notificationSound.cancelUrgentNotification(
          st.peerUsername,
          callId: st.callId,
        ));
        unawaited(meshEngine.acceptIncomingCall());
        notifyListeners();
        return;
      }

      if (Platform.isAndroid) {
        unawaited(PlatformBridge.wakeScreenForAlert(durationMs: 6000));
      }
      if (!_isForeground || Platform.isAndroid) {
        final modeLabel = st.isVideoCall ? 'Video Call' : 'Voice Call';
        final hopsLabel =
            st.hopCount > 1 ? ' • Mesh Relay (${st.hopCount} Hops)' : '';
        unawaited(
          _notificationSound.showUrgentFullScreenNotification(
            notificationKey: st.peerUsername.isNotEmpty
                ? st.peerUsername
                : 'call_${st.callId}',
            title: 'Incoming $modeLabel from ${st.peerDisplayName}',
            body: 'Offline Mesh Call$hopsLabel — Tap to answer or decline',
            isCall: true,
            peerUsername: st.peerUsername,
            peerDisplayName: st.peerDisplayName,
            callId: st.callId,
            isVideo: st.isVideoCall,
            hopCount: st.hopCount,
          ),
        );
      }
    } else if (st.phase == VoiceCallPhase.incomingRinging) {
      if (st.peerUsername.isNotEmpty) {
        _lastObservedCallPeer = st.peerUsername;
      }
      if (st.callId.isNotEmpty) {
        _lastObservedCallId = st.callId;
      }
    } else if (_lastObservedCallPhase == VoiceCallPhase.incomingRinging &&
        st.phase != VoiceCallPhase.incomingRinging) {
      final prevPeer =
          st.peerUsername.isNotEmpty ? st.peerUsername : _lastObservedCallPeer;
      final prevCallId =
          st.callId.isNotEmpty ? st.callId : _lastObservedCallId;
      unawaited(
        _notificationSound.cancelUrgentNotification(
          prevPeer,
          callId: prevCallId.isNotEmpty ? prevCallId : null,
        ),
      );
      _lastObservedCallPeer = '';
      _lastObservedCallId = '';
    }
    if (Platform.isAndroid &&
        (st.phase != VoiceCallPhase.idle ||
            _lastObservedCallPhase != VoiceCallPhase.idle)) {
      unawaited(
        PlatformBridge.syncIncomingCallUi(
          phase: st.phase.name,
          callerName: st.peerDisplayName.isNotEmpty
              ? st.peerDisplayName
              : st.peerUsername,
          callId: st.callId,
          isMuted: st.isMuted,
          isSpeakerOn: st.isSpeakerOn,
          durationSeconds: st.durationSeconds,
        ),
      );
    }
    _lastObservedCallPhase = st.phase;
    notifyListeners();
  }

  Future<void> completeWelcomeOnboarding() async {
    try {
      await db.setSetting('welcome_onboarding_done', 'true');
    } catch (_) {}
    _shouldShowWelcomeOnboarding = false;
    notifyListeners();
  }

  Future<void> dismissFirstLaunchRelayPrompt() async {
    try {
      await db.setSetting('first_launch_relay_setup_done', 'true');
    } catch (_) {}
    _shouldShowFirstLaunchRelayPrompt = false;
    notifyListeners();
  }

  Future<void> requestPermissions() async {
    await ensureZeroFrictionStart(forceHardwarePrompt: true);
  }

  Future<void> toggleMeshAutoPilot(bool enabled) async {
    await updateSettings(_settings.copyWith(meshEnabled: enabled));
  }

  Future<void> startManualOfflineHotspot() async {
    if (!_settings.meshEnabled) {
      await updateSettings(_settings.copyWith(meshEnabled: true));
    }
    await meshEngine.startManualOfflineHotspot();
    notifyListeners();
  }

  Future<void> stopManualOfflineHotspot() async {
    await meshEngine.stopManualOfflineHotspot();
    notifyListeners();
  }

  Future<void> scanMeshNow() async {
    if (!_settings.meshEnabled) {
      await updateSettings(_settings.copyWith(meshEnabled: true));
    }
    await ensureZeroFrictionStart(
      forceHardwarePrompt: false,
      userInitiatedScan: true,
    );
  }

  /// Zero-Friction Start:
  /// 1. Check & request runtime permissions (skipped on Windows/Linux)
  /// 2. Only prompt system radio settings when explicitly requested (`forceHardwarePrompt: true`)
  /// 3. Start Auto-Mesh & silently discover on existing Wi-Fi LAN + BLE without interrupting internet/audio
  Future<void> ensureZeroFrictionStart({
    bool forceHardwarePrompt = false,
    bool userInitiatedScan = false,
  }) async {
    if (_hardwarePromptRunning) return;
    _hardwarePromptRunning = true;
    try {
      if (Platform.isAndroid) {
        var permOk = await PlatformBridge.hasWifiMeshPermissions();
        if (!permOk) {
          permOk = await PlatformBridge.requestWifiMeshPermissions();
        }
        _hasPermissions = permOk || meshEngine.isRunning;
        notifyListeners();

        if (forceHardwarePrompt && !_didAutoPromptThisSession) {
          _didAutoPromptThisSession = true;
          await PlatformBridge.ensureHardwareServicesEnabled();
        }
      } else {
        _hasPermissions = true;
      }

      await _syncMeshSafely();
      if (_account != null && hasPermissions && _settings.meshEnabled) {
        await meshEngine.manualScanBurst(userInitiated: userInitiatedScan);
        unawaited(meshEngine.reconnectSavedFriendsBurst());
      }
    } catch (_) {
    } finally {
      _hardwarePromptRunning = false;
    }
  }

  Future<void> setAppForeground(bool foreground) async {
    _isForeground = foreground;
    if (!foreground) {
      _backgroundedAt ??= DateTime.now();
    } else {
      final leftAt = _backgroundedAt;
      _backgroundedAt = null;
      if (leftAt != null &&
          _account != null &&
          _settings.appLockEnabled &&
          (_settings.hasAppPin || _settings.biometricLockEnabled) &&
          DateTime.now().difference(leftAt).inSeconds >= 45) {
        _isAppLocked = true;
        notifyListeners();
      }
      final latestPerm = await PlatformBridge.hasWifiMeshPermissions();
      if (latestPerm != _hasPermissions) {
        _hasPermissions = latestPerm;
        notifyListeners();
      }
      unawaited(_consumeBackgroundPacketsAndLaunchRoute());
    }
    unawaited(_syncMeshSafely());
  }

  Future<void> onAppDetached() async {
    _isForeground = false;
    await survivalTools.stopAll();
    await _stopGpsAndBreadcrumbs();
    await muteSosAlarm();
    try {
      await meshEngine.stopMesh().timeout(const Duration(milliseconds: 800));
    } catch (_) {}
  }

  @override
  void dispose() {
    unawaited(_bgLaunchSub?.cancel());
    _bgLaunchSub = null;
    unawaited(_callActionSub?.cancel());
    _callActionSub = null;
    unawaited(_gpsSub?.cancel());
    _gpsSub = null;
    _breadcrumbTimer?.cancel();
    _breadcrumbTimer = null;
    super.dispose();
  }

  Future<void> register({
    required String displayName,
    required String username,
    required String password,
    String avatarBase64 = '',
  }) async {
    final cleanUser = username.trim().toLowerCase().replaceAll(' ', '');
    final cleanName = displayName.trim();
    if (cleanName.isEmpty || cleanUser.length < 3 || password.length < 4) {
      _authError =
          'Enter display name, @username (3+ chars), password (4+ chars).';
      notifyListeners();
      return;
    }

    _isBusy = true;
    _authError = null;
    notifyListeners();

    try {
      final existing = await db.getAccount(cleanUser);
      if (existing != null) {
        _authError = 'Username @$cleanUser already exists on this device.';
        return;
      }

      final salt = CryptoService.generateSaltBase64();
      final results = await Future.wait<Object>([
        CryptoService.hashPassword(password, salt),
        CryptoService.generateEcKeyPair(),
        CryptoService.generateSigningKeyPair(),
      ]).timeout(const Duration(seconds: 4));

      final hash = results[0] as String;
      final keys = results[1] as EcKeyPairBundle;
      final sigKeys = results[2] as EcKeyPairBundle;

      final account = LocalAccount(
        username: cleanUser,
        displayName: cleanName,
        passwordHash: hash,
        passwordSalt: salt,
        publicKeyBase64: keys.publicKeyBase64,
        privateKeyJson: keys.privateKeyJson,
        signingPublicKeyBase64: sigKeys.publicKeyBase64,
        signingPrivateKeyJson: sigKeys.privateKeyJson,
        avatarBase64: avatarBase64,
        createdAt: DateTime.now().millisecondsSinceEpoch,
      );

      await db.saveAccount(account);
      await db.setSetting('active_username', account.username);
      await _persistAutoLoginPrefs(account);

      // Immediately unlock UI & transition to Chats / Home screen (< 1s)
      _account = account;
      _isAppLocked = false;
      _backgroundedAt = null;
      _isBusy = false;
      notifyListeners();

      unawaited(_reloadBlockedPeers(account.username));
      unawaited(_reloadPeers());
      unawaited(_reloadGroups());
      unawaited(_reloadStories());
      unawaited(_loadBreadcrumbs(account.username));
      unawaited(_syncGpsAndBreadcrumbs());
      unawaited(_syncMeshSafely());
    } catch (e) {
      _authError = 'Could not create offline account ($e). Please try again.';
    } finally {
      if (_isBusy) {
        _isBusy = false;
        notifyListeners();
      }
    }
  }

  Future<void> login({
    required String username,
    required String password,
  }) async {
    final cleanUser = username.trim().toLowerCase().replaceAll(' ', '');
    _isBusy = true;
    _authError = null;
    notifyListeners();

    try {
      final existing = await db.getAccount(cleanUser);
      if (existing == null ||
          !await CryptoService.verifyPassword(
            password,
            existing.passwordSalt,
            existing.passwordHash,
          )) {
        _authError = 'Invalid offline credentials for @$cleanUser.';
        return;
      }

      final readyAccount = await _ensureAccountSigningKeys(existing);
      await db.setSetting('active_username', readyAccount.username);
      await _persistAutoLoginPrefs(readyAccount);

      _account = readyAccount;
      _isAppLocked = false;
      _backgroundedAt = null;
      _isBusy = false;
      notifyListeners();

      unawaited(() async {
        await db.markAllPeersOffline(readyAccount.username);
        await _reloadBlockedPeers(readyAccount.username);
        await _reloadPeers();
        await _reloadGroups();
        await _reloadStories();
        await _loadBreadcrumbs(readyAccount.username);
        unawaited(_syncGpsAndBreadcrumbs());
        unawaited(_syncMeshSafely());
      }());
    } catch (e) {
      _authError = 'Offline login failed ($e).';
    } finally {
      if (_isBusy) {
        _isBusy = false;
        notifyListeners();
      }
    }
  }

  Future<void> _syncMeshSafely() async {
    try {
      await meshEngine.syncState(
        account: _account,
        settings: _settings,
        isForeground: _isForeground,
      );
      await _syncGpsAndBreadcrumbs();
      if (_account != null && meshEngine.isRunning) {
        unawaited(_consumeBackgroundPacketsAndLaunchRoute());
      }
    } catch (_) {}
  }

  Future<void> _consumeBackgroundPacketsAndLaunchRoute({
    String? overrideConversationKey,
    String? overrideAction,
    String? overrideCallId,
  }) async {
    if (!Platform.isAndroid || _account == null || _consumingBgPackets) {
      if (overrideConversationKey != null &&
          overrideConversationKey.isNotEmpty) {
        if (overrideAction == 'answer_call') {
          await _handleAnswerCallLaunch(overrideConversationKey, overrideCallId);
        }
        await openConversationFromNotification(overrideConversationKey);
      }
      return;
    }
    _consumingBgPackets = true;
    try {
      final cached = await PlatformBridge.consumeBackgroundCachedPackets();
      final transientCall = await PlatformBridge.consumeTransientIncomingCall();
      final combined = <Map<String, dynamic>>[
        ...cached,
        if (transientCall != null) transientCall,
      ];
      if (combined.isNotEmpty) {
        await meshEngine.ingestBackgroundCachedPackets(combined);
        await _reloadPeers();
        await _reloadGroups();
        final activeConv = _selectedGroupId != null
            ? 'group:$_selectedGroupId'
            : _selectedPeerUsername;
        if (activeConv != null) {
          await _reloadMessages(activeConv);
        }
      }
      var targetConv = overrideConversationKey?.trim() ?? '';
      var targetAction = overrideAction?.trim() ?? '';
      var targetCallId = overrideCallId?.trim() ?? '';
      if (targetConv.isEmpty) {
        final route = await PlatformBridge.consumePendingLaunchRoute();
        targetConv = (route?['conversationKey'] as String? ?? '').trim();
        targetAction = (route?['action'] as String? ?? '').trim();
        targetCallId = (route?['callId'] as String? ?? '').trim();
      }
      if (targetAction == 'answer_call' && targetConv.isNotEmpty) {
        await _handleAnswerCallLaunch(targetConv, targetCallId);
      }
      if (targetConv.isNotEmpty) {
        if (_onNotificationOpenConversation != null && !_isAppLocked) {
          _pendingLaunchConversationKey = null;
          await openConversationFromNotification(targetConv);
        } else {
          _pendingLaunchConversationKey = targetConv;
        }
      }
    } catch (_) {
    } finally {
      _consumingBgPackets = false;
    }
  }

  Future<void> _handleAnswerCallLaunch(
    String peerUsername,
    String? callId,
  ) async {
    final normPeer = peerUsername.trim().toLowerCase();
    final cur = voiceCallEngine.state;
    if (cur.phase == VoiceCallPhase.incomingRinging &&
        (cur.peerUsername.trim().toLowerCase() == normPeer ||
            (callId != null && callId.isNotEmpty && cur.callId == callId))) {
      await _notificationSound.cancelUrgentNotification(
        cur.peerUsername,
        callId: cur.callId,
      );
      await meshEngine.acceptIncomingCall();
    } else if (normPeer.isNotEmpty) {
      _pendingAutoAcceptPeer = normPeer;
      _pendingAutoAcceptCallId = callId;
      _pendingAutoAcceptUntilMs = DateTime.now().millisecondsSinceEpoch + 10000;
    }
  }

  Future<void> updateDisplayName(String newName) async {
    final current = _account;
    final clean = newName.trim();
    if (current == null || clean.isEmpty) return;
    final updated = current.copyWith(displayName: clean);
    await db.saveAccount(updated);
    await _persistAutoLoginPrefs(updated);
    _account = updated;
    notifyListeners();
    unawaited(_syncMeshSafely());
  }

  Future<void> updateAvatarFromPath(String imagePath) async {
    final current = _account;
    if (current == null) return;
    final b64 = await ImageCompressionService.compressAvatarToBase64(imagePath);
    if (b64 == null) return;
    final updated = current.copyWith(avatarBase64: b64);
    await db.saveAccount(updated);
    _account = updated;
    notifyListeners();
    unawaited(_syncMeshSafely());
  }

  Future<void> clearAvatar() async {
    final current = _account;
    if (current == null) return;
    final updated = current.copyWith(avatarBase64: '');
    await db.saveAccount(updated);
    _account = updated;
    notifyListeners();
    unawaited(_syncMeshSafely());
  }

  Future<void> logout() async {
    await survivalTools.stopAll();
    await _stopGpsAndBreadcrumbs();
    await muteSosAlarm();
    if (meshEngine.isSelfSosActive) {
      await meshEngine.stopSos();
    }
    try {
      await meshEngine.stopMesh().timeout(const Duration(milliseconds: 900));
    } catch (_) {}
    await db.setSetting('active_username', '');
    await _clearAutoLoginPrefs();
    _account = null;
    _isAppLocked = false;
    _backgroundedAt = null;
    _peers = [];
    _messageRequests = [];
    _peersByUsername.clear();
    _verifiedFriendUsernames.clear();
    _blockedPeers = [];
    _totalFriendsCount = 0;
    _friendsPageLimit = 50;
    _peerSearchQuery = '';
    _activeMessageLimit = 80;
    _totalActiveMessagesCount = 0;
    _groups = [];
    _activeMessages = [];
    _stories = [];
    _breadcrumbs = [];
    _selectedPeerUsername = null;
    _selectedGroupId = null;
    _didAutoPromptThisSession = false;
    notifyListeners();
  }

  Future<void> openChat(String peerUsername) async {
    _selectedGroupId = null;
    _selectedPeerUsername = peerUsername;
    _activeMessageLimit = 80;
    _totalActiveMessagesCount = 0;
    meshEngine.setActiveChatPeer(peerUsername);
    unawaited(_notificationSound.cancelNotificationForConversation(peerUsername));
    notifyListeners();
    if (_account != null) {
      await db.clearUnread(_account!.username, peerUsername);
      final target = await db.getPeer(_account!.username, peerUsername);
      if (target != null) {
        _peersByUsername[peerUsername.trim().toLowerCase()] = target;
      }
      await _reloadPeers();
      await _reloadMessages(peerUsername);
      unawaited(meshEngine.markConversationRead(peerUsername));
      if (!meshEngine.isRunning && _settings.meshEnabled) {
        unawaited(_syncMeshSafely());
      }
      final peer = selectedPeer;
      if (peer != null) {
        unawaited(meshEngine.ensureFriendConnected(peer));
        unawaited(meshEngine.probePeerReachability(peer.username));
      }
    }
  }

  Future<void> openGroupChat(String groupId) async {
    _selectedPeerUsername = null;
    _selectedGroupId = groupId;
    _activeMessageLimit = 80;
    _totalActiveMessagesCount = 0;
    final convKey = 'group:$groupId';
    meshEngine.setActiveChatPeer(convKey);
    unawaited(_notificationSound.cancelNotificationForConversation(convKey));
    notifyListeners();
    if (_account != null) {
      await db.clearGroupUnread(_account!.username, groupId);
      await _reloadGroups();
      await _reloadMessages(convKey);
      unawaited(meshEngine.markConversationRead(convKey));
    }
  }

  void _handleIncomingMessageNotification(IncomingNotificationEvent event) {
    if (_account == null) return;
    final isViewingSameChat = _isForeground &&
        ((_selectedPeerUsername != null &&
                _selectedPeerUsername == event.conversationKey) ||
            (_selectedGroupId != null &&
                'group:$_selectedGroupId' == event.conversationKey));
    if (isViewingSameChat) {
      unawaited(
        _notificationSound.playInChatPop(enabled: _settings.chatSoundsEnabled),
      );
      return;
    }
    unawaited(
      _notificationSound.showMessageNotification(
        conversationKey: event.conversationKey,
        title: event.title,
        body: event.body,
        showBanner: _settings.messageNotificationsEnabled,
        playChime: _settings.chatSoundsEnabled,
      ),
    );
  }

  Future<void> playSendPopSound() async {
    await _notificationSound.playInChatPop(enabled: _settings.chatSoundsEnabled);
  }

  Future<void> openConversationFromNotification(String payload) async {
    if (_account == null || payload.isEmpty) return;
    if (payload.startsWith('sos:')) {
      onNotificationOpenConversation?.call(payload);
      return;
    }
    if (payload.startsWith('group:')) {
      final groupId = payload.substring('group:'.length);
      if (groupId.isNotEmpty) {
        await openGroupChat(groupId);
        onNotificationOpenConversation?.call(payload);
      }
      return;
    }
    await openChat(payload);
    onNotificationOpenConversation?.call(payload);
  }

  void closeChat() {
    _selectedPeerUsername = null;
    _selectedGroupId = null;
    _activeMessageLimit = 80;
    _totalActiveMessagesCount = 0;
    meshEngine.setActiveChatPeer(null);
    notifyListeners();
  }

  Future<void> addFriendAndOpen(PeerContact peer) async {
    if (_account == null) return;
    final prev = await db.getPeer(_account!.username, peer.username);
    final mergedWifi = peer.effectiveWifiIp ?? prev?.effectiveWifiIp;
    final mergedBle = peer.effectiveBleDeviceId ?? prev?.effectiveBleDeviceId;
    await db.upsertPeer(
      PeerContact(
        ownerUsername: _account!.username,
        username: peer.username,
        displayName: peer.displayName,
        publicKeyBase64: peer.publicKeyBase64.isNotEmpty
            ? peer.publicKeyBase64
            : (prev?.publicKeyBase64 ?? ''),
        avatarBase64: peer.avatarBase64.isNotEmpty
            ? peer.avatarBase64
            : (prev?.avatarBase64 ?? ''),
        isFriend: true,
        reachability: peer.reachability,
        hopCount: peer.hopCount,
        viaPeerName: peer.viaPeerName,
        wifiIp: mergedWifi,
        bleDeviceId: mergedBle,
        lastIpAddress: mergedWifi,
        deviceAddress: peer.deviceAddress ?? prev?.deviceAddress,
        lastMessagePreview: prev?.lastMessagePreview ?? peer.lastMessagePreview,
        lastSeenMs: peer.lastSeenMs,
        isMuted: prev?.isMuted ?? peer.isMuted,
      ),
    );
    await _reloadPeers();
    await openChat(peer.username);
  }

  Future<String?> addFriendFromQr({
    required String username,
    required String displayName,
    String publicKeyBase64 = '',
    bool openAfterAdd = true,
  }) async {
    final self = _account;
    if (self == null) return 'Please sign in first.';
    final cleanUser =
        username.trim().toLowerCase().replaceAll('@', '').replaceAll(' ', '');
    if (cleanUser.length < 2) {
      return 'Invalid friend username in QR code.';
    }
    if (cleanUser == self.username.toLowerCase()) {
      return 'That QR code belongs to your own account (@$cleanUser).';
    }

    final cleanName = displayName.trim().isEmpty ? cleanUser : displayName.trim();
    final prev = await db.getPeer(self.username, cleanUser);
    final mergedKey =
        publicKeyBase64.trim().isNotEmpty ? publicKeyBase64.trim() : (prev?.publicKeyBase64 ?? '');

    await db.upsertPeer(
      PeerContact(
        ownerUsername: self.username,
        username: cleanUser,
        displayName: cleanName,
        publicKeyBase64: mergedKey,
        avatarBase64: prev?.avatarBase64 ?? '',
        isFriend: true,
        reachability: prev?.reachability ?? PeerReachability.offline,
        hopCount: prev?.hopCount ?? 1,
        viaPeerName: prev?.viaPeerName,
        wifiIp: prev?.effectiveWifiIp,
        bleDeviceId: prev?.effectiveBleDeviceId,
        lastIpAddress: prev?.lastIpAddress,
        deviceAddress: prev?.deviceAddress,
        lastMessagePreview: prev?.lastMessagePreview ?? 'Added via QR code',
        lastSeenMs: prev?.lastSeenMs ?? 0,
        isMuted: prev?.isMuted ?? false,
      ),
    );
    await _reloadPeers();
    unawaited(meshEngine.manualScanBurst());
    if (openAfterAdd) {
      await openChat(cleanUser);
    }
    return null;
  }

  Future<void> clearChat(String peerUsername) async {
    await meshEngine.clearChat(peerUsername);
    if (_selectedPeerUsername == peerUsername) {
      await _reloadMessages(peerUsername);
    }
    await _reloadPeers();
  }

  Future<void> deleteFriendAndChat(String peerUsername) async {
    await meshEngine.deleteFriendAndChat(peerUsername);
    if (_selectedPeerUsername == peerUsername) {
      closeChat();
    }
    await _reloadPeers();
  }

  Future<void> _reloadBlockedPeers(String ownerUsername) async {
    _blockedPeers = await db.getBlockedPeers(ownerUsername);
    await meshEngine.loadBlockedPeers(ownerUsername);
    notifyListeners();
  }

  Future<void> blockUser(
    String username, {
    String displayName = '',
  }) async {
    final self = _account;
    if (self == null) return;
    final norm = username.trim().toLowerCase();
    if (norm.isEmpty || norm == self.username.toLowerCase()) return;
    await meshEngine.blockPeer(norm, displayName: displayName);
    if (_selectedPeerUsername?.trim().toLowerCase() == norm) {
      closeChat();
    }
    await _reloadBlockedPeers(self.username);
    await _reloadPeers();
  }

  Future<void> unblockUser(String username) async {
    final self = _account;
    if (self == null) return;
    await meshEngine.unblockPeer(username);
    await _reloadBlockedPeers(self.username);
    await _reloadPeers();
  }

  Future<void> acceptMessageRequest(String username) async {
    final self = _account;
    if (self == null) return;
    final norm = username.trim().toLowerCase();
    final existing = await db.getPeer(self.username, norm) ?? _peersByUsername[norm];
    if (existing == null) return;
    await db.upsertPeer(existing.copyWith(isFriend: true));
    await _reloadPeers();
    unawaited(meshEngine.reconnectSavedFriendsBurst());
  }

  Future<void> blockMessageRequest(
    String username, {
    String displayName = '',
  }) async {
    await blockUser(username, displayName: displayName);
  }

  Future<StorageBreakdown> getStorageBreakdown() =>
      StorageManagerService.getStorageBreakdown();

  Future<StorageClearResult> clearMediaCache() =>
      StorageManagerService.clearMediaCache();

  Future<List<StorageFileItem>> listCachedFiles() =>
      StorageManagerService.listAllCachedFiles();

  Future<StorageClearResult> deleteSelectedCachedFiles(List<String> paths) =>
      StorageManagerService.deleteSelectedFiles(paths);

  void recalibrateDesktopAnchor() => meshEngine.recalibrateDesktopAnchor();

  TransferProgressInfo? transferDetailsFor(String messageId) =>
      meshEngine.transferDetailsFor(messageId);

  Future<List<MediaSegmentInfo>> inspectMediaSegments(
    String sourcePath,
    String targetConversationKey,
  ) =>
      meshEngine.inspectMediaSegments(sourcePath, targetConversationKey);

  Future<void> pauseTransfer(String messageId, String conversationKey) =>
      meshEngine.pauseTransfer(messageId, conversationKey);

  Future<void> resumeTransfer(String messageId, String conversationKey) =>
      meshEngine.resumeTransfer(messageId, conversationKey);

  Future<void> cancelTransfer(String messageId, String conversationKey) =>
      meshEngine.cancelTransfer(messageId, conversationKey);

  Future<Map<String, dynamic>> shareOfflineInstaller() =>
      PlatformBridge.shareOfflineAppInstaller();

  Future<void> createGroup({
    required String groupName,
    required List<String> memberUsernames,
  }) async {
    final self = _account;
    if (self == null) return;
    final cleanName = groupName.trim();
    if (cleanName.isEmpty) return;

    final memberSet = MeshGroup.sanitizeMembers([
      self.username,
      ...memberUsernames,
    ]);

    final now = DateTime.now().millisecondsSinceEpoch;
    final adminId = self.username.trim().toLowerCase();
    final group = MeshGroup(
      groupId: const Uuid().v4(),
      ownerUsername: self.username,
      groupName: cleanName,
      creatorUsername: self.username,
      adminPeerId: adminId,
      members: memberSet,
      lastMessagePreview: 'Group created (${memberSet.length} members)',
      lastActivityMs: now,
    );
    await db.upsertGroup(group);
    await _reloadGroups();
    unawaited(meshEngine.sendGroupCreate(group));
    await openGroupChat(group.groupId);
  }

  Future<void> addMembersToGroup(
    String groupId,
    List<String> newMembers,
  ) async {
    final self = _account;
    if (self == null) return;
    final existing = await db.getGroup(self.username, groupId);
    if (existing == null) return;

    final merged = MeshGroup.sanitizeMembers([
      ...existing.members,
      ...newMembers,
    ]);

    final updated = existing.copyWith(
      members: merged,
      lastActivityMs: DateTime.now().millisecondsSinceEpoch,
    );
    await db.upsertGroup(updated);
    await _reloadGroups();
    unawaited(meshEngine.sendGroupCreate(updated));
  }

  Future<void> clearGroupChat(String groupId) async {
    final self = _account;
    if (self == null) return;
    final convKey = 'group:$groupId';
    await db.clearChatMessages(
      ownerUsername: self.username,
      peerUsername: convKey,
    );
    final existing = await db.getGroup(self.username, groupId);
    if (existing != null) {
      await db.upsertGroup(existing.copyWith(lastMessagePreview: ''));
    }
    if (_selectedGroupId == groupId) {
      await _reloadMessages(convKey);
    }
    await _reloadGroups();
  }

  Future<void> deleteGroupAndChat(String groupId) async {
    final self = _account;
    if (self == null) return;
    await db.deleteGroupAndChat(
      ownerUsername: self.username,
      groupId: groupId,
    );
    if (_selectedGroupId == groupId) {
      closeChat();
    }
    await _reloadGroups();
  }

  Future<void> deleteGroupForEveryone(MeshGroup group) async {
    final self = _account;
    if (self == null) return;
    if (self.username.trim().toLowerCase() != group.effectiveAdminPeerId) {
      return;
    }
    await meshEngine.sendGroupDelete(group);
    await deleteGroupAndChat(group.groupId);
  }

  Future<void> updateSettings(UserMeshSettings updated) async {
    _settings = updated;
    notifyListeners();
    await db.setSetting('theme_option', updated.themeOption.name);
    await db.setSetting('mesh_enabled', updated.meshEnabled.toString());
    await db.setSetting(
      'mesh_extender_enabled',
      updated.meshExtenderEnabled.toString(),
    );
    await db.setSetting('hop_limit', updated.hopLimit.toString());
    await db.setSetting(
      'background_running_enabled',
      updated.backgroundRunningEnabled.toString(),
    );
    await db.setSetting(
      'disaster_rescue_mode_enabled',
      updated.disasterRescueModeEnabled.toString(),
    );
    await db.setSetting(
      'windows_minimize_to_tray',
      updated.windowsMinimizeToTray.toString(),
    );
    await db.setSetting(
      'offline_gps_enabled',
      updated.offlineGpsEnabled.toString(),
    );
    await db.setSetting(
      'tactical_radar_enabled',
      updated.tacticalRadarEnabled.toString(),
    );
    await db.setSetting(
      'breadcrumb_tracker_enabled',
      updated.breadcrumbTrackerEnabled.toString(),
    );
    await db.setSetting(
      'sos_beacon_enabled',
      updated.sosBeaconEnabled.toString(),
    );
    await db.setSetting(
      'internet_sos_bridge_enabled',
      updated.internetSosBridgeEnabled.toString(),
    );
    await db.setSetting(
      'message_notifications_enabled',
      updated.messageNotificationsEnabled.toString(),
    );
    await db.setSetting(
      'chat_sounds_enabled',
      updated.chatSoundsEnabled.toString(),
    );
    await db.setSetting(
      'app_lock_enabled',
      updated.appLockEnabled.toString(),
    );
    await db.setSetting('app_pin_hash', updated.appPinHash);
    await db.setSetting('app_pin_salt', updated.appPinSalt);
    await db.setSetting(
      'biometric_lock_enabled',
      updated.biometricLockEnabled.toString(),
    );

    if (!updated.sosBeaconEnabled) {
      if (meshEngine.isSelfSosActive) {
        unawaited(meshEngine.stopSos());
      }
      unawaited(muteSosAlarm());
    }
    unawaited(_syncMeshSafely());
    unawaited(_syncGpsAndBreadcrumbs());
  }

  Future<void> _loadSettings() async {
    final themeStr = await db.getSetting('theme_option');
    final meshStr = await db.getSetting('mesh_enabled');
    final extStr = await db.getSetting('mesh_extender_enabled');
    final hopStr = await db.getSetting('hop_limit');
    final bgStr = await db.getSetting('background_running_enabled');
    final rescueStr = await db.getSetting('disaster_rescue_mode_enabled');
    final trayStr = await db.getSetting('windows_minimize_to_tray');
    final gpsStr = await db.getSetting('offline_gps_enabled');
    final radarStr = await db.getSetting('tactical_radar_enabled');
    final crumbStr = await db.getSetting('breadcrumb_tracker_enabled');
    final sosStr = await db.getSetting('sos_beacon_enabled');
    final bridgeStr = await db.getSetting('internet_sos_bridge_enabled');
    final notifStr = await db.getSetting('message_notifications_enabled');
    final soundStr = await db.getSetting('chat_sounds_enabled');
    final sosRightStr = await db.getSetting('sos_btn_snap_right');
    final sosYStr = await db.getSetting('sos_btn_y_fraction');
    final lockEnabledStr = await db.getSetting('app_lock_enabled');
    final pinHashStr = await db.getSetting('app_pin_hash');
    final pinSaltStr = await db.getSetting('app_pin_salt');
    final bioStr = await db.getSetting('biometric_lock_enabled');

    _sosBtnSnapRight = sosRightStr == null ? true : sosRightStr == 'true';
    _sosBtnYFraction =
        (double.tryParse(sosYStr ?? '') ?? 0.48).clamp(0.08, 0.88);

    final parsedHopLimit = hopStr == null ? 0 : (int.tryParse(hopStr) ?? 0);

    _settings = UserMeshSettings(
      themeOption: AppThemeOption.values.firstWhere(
        (e) => e.name == themeStr,
        orElse: () => AppThemeOption.system,
      ),
      meshEnabled: meshStr == null ? true : meshStr == 'true',
      meshExtenderEnabled: extStr == null ? true : extStr == 'true',
      hopLimit: parsedHopLimit <= 0
          ? MeshPacket.unlimitedHopLimit
          : parsedHopLimit.clamp(1, 100),
      backgroundRunningEnabled: bgStr == null ? true : bgStr == 'true',
      disasterRescueModeEnabled: rescueStr == null ? false : rescueStr == 'true',
      windowsMinimizeToTray: trayStr == null ? true : trayStr == 'true',
      offlineGpsEnabled: gpsStr == null ? true : gpsStr == 'true',
      tacticalRadarEnabled: radarStr == null ? true : radarStr == 'true',
      breadcrumbTrackerEnabled: crumbStr == null ? false : crumbStr == 'true',
      sosBeaconEnabled: sosStr == null ? true : sosStr == 'true',
      internetSosBridgeEnabled: bridgeStr == null ? true : bridgeStr == 'true',
      messageNotificationsEnabled: notifStr == null ? true : notifStr == 'true',
      chatSoundsEnabled: soundStr == null ? true : soundStr == 'true',
      appLockEnabled: lockEnabledStr == null ? false : lockEnabledStr == 'true',
      appPinHash: pinHashStr ?? '',
      appPinSalt: pinSaltStr ?? '',
      biometricLockEnabled: bioStr == null ? false : bioStr == 'true',
    );
  }

  void lockAppNow() {
    if (_account == null) return;
    _isAppLocked = true;
    notifyListeners();
  }

  Future<bool> unlockWithPin(String pin) async {
    if (!_settings.hasAppPin) return false;
    final ok = await CryptoService.verifyPinSha256(
      pin,
      _settings.appPinSalt,
      _settings.appPinHash,
    );
    if (ok) {
      _isAppLocked = false;
      _backgroundedAt = null;
      notifyListeners();
      final pending = _pendingLaunchConversationKey;
      if (pending != null &&
          pending.isNotEmpty &&
          _onNotificationOpenConversation != null) {
        _pendingLaunchConversationKey = null;
        Future.microtask(() => openConversationFromNotification(pending));
      }
    }
    return ok;
  }

  Future<bool> unlockWithPassword(String password) async {
    final acc = _account;
    if (acc == null) return false;
    final ok = await CryptoService.verifyPassword(
      password,
      acc.passwordSalt,
      acc.passwordHash,
    );
    if (ok) {
      _isAppLocked = false;
      _backgroundedAt = null;
      notifyListeners();
      final pending = _pendingLaunchConversationKey;
      if (pending != null &&
          pending.isNotEmpty &&
          _onNotificationOpenConversation != null) {
        _pendingLaunchConversationKey = null;
        Future.microtask(() => openConversationFromNotification(pending));
      }
    }
    return ok;
  }

  Future<bool> unlockWithBiometrics() async {
    final ok = await AppLockService.authenticateBiometric(
      reason: 'Unlock MeshChat (@${_account?.username ?? "user"})',
    );
    if (ok) {
      _isAppLocked = false;
      _backgroundedAt = null;
      notifyListeners();
      final pending = _pendingLaunchConversationKey;
      if (pending != null &&
          pending.isNotEmpty &&
          _onNotificationOpenConversation != null) {
        _pendingLaunchConversationKey = null;
        Future.microtask(() => openConversationFromNotification(pending));
      }
    }
    return ok;
  }

  Future<void> setAppPin(String pin) async {
    final salt = CryptoService.generateSaltBase64();
    final hash = await CryptoService.hashPinSha256(pin, salt);
    await updateSettings(
      _settings.copyWith(
        appPinHash: hash,
        appPinSalt: salt,
        appLockEnabled: true,
      ),
    );
  }

  Future<void> clearAppPin() async {
    await updateSettings(
      _settings.copyWith(
        appPinHash: '',
        appPinSalt: '',
        appLockEnabled: false,
        biometricLockEnabled: false,
      ),
    );
  }

  Future<String?> updateAccountPassword({
    required String currentPassword,
    required String newPassword,
  }) async {
    final current = _account;
    if (current == null) return 'No active offline account.';
    if (newPassword.length < 4) {
      return 'New password must be at least 4 characters.';
    }
    final valid = await CryptoService.verifyPassword(
      currentPassword,
      current.passwordSalt,
      current.passwordHash,
    );
    if (!valid) {
      return 'Current account password is incorrect.';
    }
    final newSalt = CryptoService.generateSaltBase64();
    final newHash = await CryptoService.hashPassword(newPassword, newSalt);
    final updated = current.copyWith(
      passwordHash: newHash,
      passwordSalt: newSalt,
    );
    await db.saveAccount(updated);
    _account = updated;
    notifyListeners();
    return null;
  }

  Future<void> saveSosButtonPosition({
    required bool snapRight,
    required double yFraction,
  }) async {
    _sosBtnSnapRight = snapRight;
    _sosBtnYFraction = yFraction.clamp(0.08, 0.88);
    await db.setSetting('sos_btn_snap_right', _sosBtnSnapRight.toString());
    await db.setSetting(
      'sos_btn_y_fraction',
      _sosBtnYFraction.toStringAsFixed(4),
    );
  }

  Future<void> togglePeerMute(String peerUsername, bool muted) async {
    if (_account == null) return;
    await db.setPeerMuted(_account!.username, peerUsername, muted);
    await _reloadPeers();
  }

  Future<void> toggleGroupMute(String groupId, bool muted) async {
    if (_account == null) return;
    await db.setGroupMuted(_account!.username, groupId, muted);
    await _reloadGroups();
  }

  Future<List<ChatMessage>> getSharedMedia(String conversationKey) async {
    if (_account == null) return const [];
    return db.getSharedMediaAndFiles(_account!.username, conversationKey);
  }

  Future<void> markMediaDownloaded({
    required String messageId,
    required String savedPath,
    required String conversationKey,
  }) async {
    final account = _account;
    if (account == null) return;
    final msg = await db.getMessageById(account.username, messageId);
    if (msg == null) return;
    await db.updateMessage(
      msg.copyWith(isDownloaded: true, downloadedPath: savedPath),
    );
    if (_selectedPeerUsername == conversationKey ||
        (_selectedGroupId != null &&
            conversationKey == 'group:$_selectedGroupId')) {
      await _reloadMessages(conversationKey);
    }
  }

  Future<void> sendTyping(String conversationKey, bool isTyping) =>
      meshEngine.sendTypingSignal(
        conversationKey: conversationKey,
        isTyping: isTyping,
      );

  Future<void> sendReaction(
    String conversationKey,
    String messageId,
    String emoji,
  ) =>
      meshEngine.sendReaction(
        conversationKey: conversationKey,
        messageId: messageId,
        emoji: emoji,
      );

  Future<void> editMessage(
    String conversationKey,
    String messageId,
    String newContent,
  ) =>
      meshEngine.editSentMessage(
        conversationKey: conversationKey,
        messageId: messageId,
        newContent: newContent,
      );

  Future<void> togglePinMessage(
    String conversationKey,
    String messageId,
    bool pinned,
  ) =>
      meshEngine.togglePinMessage(
        conversationKey: conversationKey,
        messageId: messageId,
        pinned: pinned,
      );

  Future<void> votePoll(
    String conversationKey,
    String messageId,
    List<int> selectedIndices,
  ) =>
      meshEngine.votePoll(
        conversationKey: conversationKey,
        messageId: messageId,
        selectedIndices: selectedIndices,
      );

  Future<String?> forwardMessage(
    ChatMessage source,
    String targetConversationKey,
  ) =>
      meshEngine.forwardMessage(
        source: source,
        targetConversationKey: targetConversationKey,
      );

  Future<void> postStory({
    required String kind,
    required String content,
    int bgColorValue = 0xFF0B6E5C,
    String? imagePath,
  }) =>
      meshEngine.postStory(
        kind: kind,
        content: content,
        bgColorValue: bgColorValue,
        imagePath: imagePath,
      );

  Future<void> markStoryViewed(MeshStory story) =>
      meshEngine.markStoryViewed(story);

  Future<void> setPeerSearchQuery(String query) async {
    _peerSearchQuery = query.trim();
    _friendsPageLimit = 50;
    await _reloadPeers();
  }

  Future<void> loadMoreFriends() async {
    if (!hasMoreFriends) return;
    _friendsPageLimit += 50;
    await _reloadPeers();
  }

  Future<void> loadOlderMessages() async {
    final convKey = _selectedGroupId != null
        ? 'group:$_selectedGroupId'
        : _selectedPeerUsername;
    if (convKey == null || !hasMoreOlderMessages) return;
    _activeMessageLimit += 80;
    await _reloadMessages(convKey);
  }

  Future<List<ChatMessage>> searchConversationMessages(
    String conversationKey,
    String query,
  ) async {
    if (_account == null) return const [];
    return db.searchMessages(_account!.username, conversationKey, query);
  }

  Future<void> _reloadPeers() async {
    if (_account == null) return;
    final owner = _account!.username;
    final page = await db.getPeersPage(
      owner,
      limit: _friendsPageLimit,
      offset: 0,
      friendsOnly: true,
      searchQuery: _peerSearchQuery,
    );
    _totalFriendsCount = await db.getPeersCount(
      owner,
      friendsOnly: true,
      searchQuery: _peerSearchQuery,
    );
    final allFriendsForLookup = await db.getPeersPage(
      owner,
      limit: 2000,
      offset: 0,
      friendsOnly: true,
    );
    final rawRequests = await db.getPeersPage(
      owner,
      limit: 200,
      offset: 0,
      friendsOnly: false,
    );
    final blockedSet = _blockedPeers.map((e) => e.blockedUsername).toSet();
    final filteredPage = page
        .where((p) {
          final norm = p.username.trim().toLowerCase();
          return !blockedSet.contains(norm) &&
              !MeshGroup.isTemporaryBleId(norm);
        })
        .toList()
      ..sort(
        (a, b) => a.username
            .trim()
            .toLowerCase()
            .compareTo(b.username.trim().toLowerCase()),
      );
    final filteredRequests = rawRequests
        .where((p) {
          final norm = p.username.trim().toLowerCase();
          if (blockedSet.contains(norm) ||
              p.isFriend ||
              MeshGroup.isTemporaryBleId(norm)) {
            return false;
          }
          return p.lastMessagePreview.isNotEmpty || p.unreadCount > 0;
        })
        .toList()
      ..sort(
        (a, b) => a.username
            .trim()
            .toLowerCase()
            .compareTo(b.username.trim().toLowerCase()),
      );
    _verifiedFriendUsernames
      ..clear()
      ..addAll(
        allFriendsForLookup
            .map((p) => p.username.trim().toLowerCase())
            .where((u) => !MeshGroup.isTemporaryBleId(u)),
      );
    meshEngine.updateSavedFriends(_verifiedFriendUsernames);
    _peersByUsername.clear();
    for (final p in filteredRequests) {
      _peersByUsername[p.username.trim().toLowerCase()] = p;
    }
    for (final p in allFriendsForLookup) {
      final norm = p.username.trim().toLowerCase();
      if (!blockedSet.contains(norm) && !MeshGroup.isTemporaryBleId(norm)) {
        _peersByUsername[norm] = p;
      }
    }
    for (final p in filteredPage) {
      _peersByUsername[p.username.trim().toLowerCase()] = p;
    }
    _peers = filteredPage;
    _messageRequests = filteredRequests;
    notifyListeners();
  }

  Future<void> _reloadGroups() async {
    if (_account == null) return;
    _groups = await db.getGroups(_account!.username);
    notifyListeners();
  }

  Future<void> _reloadMessages(String conversationKey) async {
    if (_account == null) return;
    final owner = _account!.username;
    _totalActiveMessagesCount =
        await db.getMessagesCount(owner, conversationKey);
    _activeMessages = await db.getMessagesPage(
      owner,
      conversationKey,
      limit: _activeMessageLimit,
      offset: 0,
    );
    notifyListeners();
  }

  Future<void> _reloadStories() async {
    if (_account == null) return;
    _stories = await db.getActiveStories(_account!.username);
    notifyListeners();
  }

  Future<void> _syncGpsAndBreadcrumbs() async {
    final self = _account;
    final shouldPollGps = self != null &&
        _settings.offlineGpsEnabled &&
        (_isForeground ||
            (_settings.backgroundRunningEnabled &&
                _settings.disasterRescueModeEnabled));

    if (!shouldPollGps) {
      await _stopGpsAndBreadcrumbs();
      return;
    }

    if (Platform.isAndroid) {
      if (_gpsSub == null) {
        _gpsSub = PlatformBridge.gpsLocationStream().listen((fix) {
          final prev = meshEngine.latestOwnGps;
          if (fix.isCached) {
            final cacheStateChanged = prev != null && !prev.isCached;
            meshEngine.updateOwnGpsFix(fix);
            if (cacheStateChanged) {
              unawaited(meshEngine.syncOwnGpsToMesh(force: true));
            }
            notifyListeners();
            return;
          }
          if (!fix.isHighPrecision) return;
          final hadNoFix = prev == null;
          final movedEnough = prev != null &&
              OfflineLocationHelper.distanceMeters(
                    prev.lat,
                    prev.lng,
                    fix.lat,
                    fix.lng,
                  ) >=
                  5.0;
          final improvedAccuracy = prev != null &&
              fix.accuracy <= 5.0 &&
              (prev.accuracy > 5.0 || fix.accuracy + 0.5 < prev.accuracy);
          final recoveredFromCache = prev != null && prev.isCached;
          meshEngine.updateOwnGpsFix(fix);
          _recordBreadcrumbTick(candidateFix: meshEngine.latestOwnGps ?? fix);
          if (hadNoFix || movedEnough || improvedAccuracy || recoveredFromCache) {
            unawaited(meshEngine.syncOwnGpsToMesh(force: true));
          }
          notifyListeners();
        });
      }
      if (!_gpsPollingStarted) {
        _gpsPollingStarted = await PlatformBridge.startGpsPolling();
        if (meshEngine.latestOwnGps == null) {
          final quick = await PlatformBridge.getCurrentGpsFix();
          if (quick != null && quick.isHighPrecision) {
            meshEngine.updateOwnGpsFix(quick);
            _recordBreadcrumbTick(candidateFix: quick);
            unawaited(meshEngine.syncOwnGpsToMesh(force: true));
          }
        }
      }
    }

    if (_settings.breadcrumbTrackerEnabled) {
      if (_breadcrumbTimer == null) {
        _recordBreadcrumbTick();
        _breadcrumbTimer = Timer.periodic(
          const Duration(seconds: 10),
          (_) => _recordBreadcrumbTick(),
        );
      }
    } else {
      _breadcrumbTimer?.cancel();
      _breadcrumbTimer = null;
    }
  }

  Future<void> _stopGpsAndBreadcrumbs() async {
    _breadcrumbTimer?.cancel();
    _breadcrumbTimer = null;
    await _gpsSub?.cancel();
    _gpsSub = null;
    if (_gpsPollingStarted && Platform.isAndroid) {
      _gpsPollingStarted = false;
      await PlatformBridge.stopGpsPolling();
    } else {
      _gpsPollingStarted = false;
    }
  }

  void _recordBreadcrumbTick({GpsFix? candidateFix}) {
    if (!_settings.offlineGpsEnabled || !_settings.breadcrumbTrackerEnabled) {
      return;
    }
    final self = _account;
    if (self == null) return;
    final fix = candidateFix ?? bestAvailableGps;
    if (fix == null || !fix.isHighPrecision || fix.accuracy > 12.0) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (_breadcrumbs.isNotEmpty) {
      final last = _breadcrumbs.last;
      final moved = OfflineLocationHelper.distanceMeters(
        last.lat,
        last.lng,
        fix.lat,
        fix.lng,
      );
      if (moved < 6.0) {
        return;
      }
    }
    _breadcrumbs = [
      ..._breadcrumbs,
      BreadcrumbPoint(
        lat: fix.lat,
        lng: fix.lng,
        accuracy: fix.accuracy,
        timestampMs: now,
      ),
    ];
    if (_breadcrumbs.length > 500) {
      _breadcrumbs = _breadcrumbs.sublist(_breadcrumbs.length - 500);
    }
    unawaited(_saveBreadcrumbs(self.username));
    notifyListeners();
  }

  Future<void> _loadBreadcrumbs(String username) async {
    final raw = await db.getSetting('breadcrumbs_${username.toLowerCase()}');
    if (raw == null || raw.isEmpty) {
      _breadcrumbs = [];
      return;
    }
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      _breadcrumbs = list
          .whereType<Map>()
          .map((m) => BreadcrumbPoint.fromJson(m.cast<String, dynamic>()))
          .whereType<BreadcrumbPoint>()
          .toList();
    } catch (_) {
      _breadcrumbs = [];
    }
    notifyListeners();
  }

  Future<void> _saveBreadcrumbs(String username) async {
    try {
      await db.setSetting(
        'breadcrumbs_${username.toLowerCase()}',
        jsonEncode(_breadcrumbs.map((b) => b.toJson()).toList()),
      );
    } catch (_) {}
  }

  Future<void> clearBreadcrumbs() async {
    _breadcrumbs = [];
    final self = _account;
    if (self != null) {
      await db.setSetting('breadcrumbs_${self.username.toLowerCase()}', '[]');
    }
    notifyListeners();
  }

  Future<void> triggerSos({
    SosScope scope = SosScope.friendsOnly,
  }) async {
    if (!_settings.sosBeaconEnabled) return;
    final telem = await PlatformBridge.getBatteryTelemetry();
    final batteryPct = (telem['batteryPercent'] as num?)?.toInt() ?? 100;
    GpsFix? fix = bestAvailableGps;
    if (fix == null && _settings.offlineGpsEnabled && Platform.isAndroid) {
      fix = await PlatformBridge.getCurrentGpsFix();
      if (fix != null) {
        meshEngine.updateOwnGpsFix(fix);
      }
    }
    await meshEngine.triggerSos(
      currentFix: fix,
      batteryPercent: batteryPct,
      scope: scope,
    );
    notifyListeners();
  }

  Future<void> stopSos() async {
    await meshEngine.stopSos();
    notifyListeners();
  }

  Future<void> muteSosAlarm() async {
    meshEngine.muteAllSosAlarms();
    _isSosAlarmPlaying = false;
    await PlatformBridge.stopSosAlarm();
    notifyListeners();
  }

  bool get isDesktop =>
      Platform.isWindows || Platform.isLinux || Platform.isMacOS;
}
