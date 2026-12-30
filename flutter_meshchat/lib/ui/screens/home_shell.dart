import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../core/location/offline_location_helper.dart';
import '../../core/theme/app_theme.dart';
import '../../models/mesh_models.dart';
import '../../state/app_controller.dart';
import '../widgets/identity_badge.dart';
import '../widgets/user_avatar.dart';
import 'chat_screen.dart';
import 'help_about_screen.dart';
import 'mesh_monitor_screen.dart';
import 'qr_friend_screen.dart';
import 'settings_screen.dart';
import 'story_viewer_screen.dart';
import 'tactical_radar_screen.dart';
import 'voice_call_overlay.dart';

class HomeShell extends StatefulWidget {
  final AppController controller;
  const HomeShell({super.key, required this.controller});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _tabIndex = 0;
  double? _radarFocusLat;
  double? _radarFocusLng;
  String? _radarFocusLabel;

  @override
  void initState() {
    super.initState();
    widget.controller.onNotificationOpenConversation = (payload) {
      if (!mounted) return;
      Navigator.of(context).popUntil((route) => route.isFirst);
      setState(() {
        _tabIndex = payload.startsWith('sos:') ? 1 : 0;
      });
    };
    WidgetsBinding.instance.addPostFrameCallback((_) {
      widget.controller.ensureZeroFrictionStart();
    });
  }

  @override
  void dispose() {
    widget.controller.onNotificationOpenConversation = null;
    super.dispose();
  }

  void _openRadarOnAlert(SosAlertInfo alert) {
    setState(() {
      _radarFocusLat = alert.lat;
      _radarFocusLng = alert.lng;
      _radarFocusLabel = 'SOS ${alert.senderDisplayName} #${alert.shortTag}';
      _tabIndex = 1;
    });
  }

  void _openHelpAbout() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => HelpAboutScreen(controller: widget.controller),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = widget.controller;
    final selectedPeer = ctrl.selectedPeer;
    final selectedGroup = ctrl.selectedGroup;
    final sosAlerts = ctrl.activeSosAlerts;

    return Stack(
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final isWide = constraints.maxWidth >= 760;

            if (!isWide && (selectedPeer != null || selectedGroup != null)) {
              return PopScope(
                canPop: false,
                onPopInvokedWithResult: (didPop, _) {
                  if (!didPop) ctrl.closeChat();
                },
                child: Scaffold(
                  body: SafeArea(
                    child: Column(
                      children: [
                        if (sosAlerts.isNotEmpty)
                          _SosAlertBanner(
                            alerts: sosAlerts,
                            controller: ctrl,
                            onViewRadar: (alert) {
                              ctrl.closeChat();
                              _openRadarOnAlert(alert);
                            },
                          ),
                        Expanded(
                          child: ChatScreen(
                            controller: ctrl,
                            peer: selectedPeer,
                            group: selectedGroup,
                            onBack: ctrl.closeChat,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            }

            final mainBody = Column(
              children: [
                if (_tabIndex != 3)
                  _MeshAutoPilotHeaderBar(controller: ctrl),
                if (sosAlerts.isNotEmpty)
                  _SosAlertBanner(
                    alerts: sosAlerts,
                    controller: ctrl,
                    onViewRadar: _openRadarOnAlert,
                  ),
                Expanded(
                  child: _buildTabContent(
                    ctrl,
                    isWide,
                    selectedPeer,
                    selectedGroup,
                  ),
                ),
              ],
            );

            final radarBadgeCount = sosAlerts.length;

            if (isWide) {
              return Scaffold(
                body: Row(
                  children: [
                    NavigationRail(
                      selectedIndex: _tabIndex,
                      onDestinationSelected: (i) =>
                          setState(() => _tabIndex = i),
                      labelType: NavigationRailLabelType.all,
                      leading: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        child: UserAvatar(
                          displayName: ctrl.account?.displayName ?? 'M',
                          avatarBase64: ctrl.account?.avatarBase64 ?? '',
                          radius: 20,
                        ),
                      ),
                      destinations: [
                        const NavigationRailDestination(
                          icon: Icon(Icons.chat_bubble_outline),
                          selectedIcon: Icon(Icons.chat_bubble),
                          label: Text('Chats'),
                        ),
                        NavigationRailDestination(
                          icon: Badge(
                            isLabelVisible: radarBadgeCount > 0,
                            label: Text('$radarBadgeCount'),
                            child: const Icon(Icons.radar_outlined),
                          ),
                          selectedIcon: Badge(
                            isLabelVisible: radarBadgeCount > 0,
                            label: Text('$radarBadgeCount'),
                            child: const Icon(Icons.radar),
                          ),
                          label: const Text('Radar'),
                        ),
                        const NavigationRailDestination(
                          icon: Icon(Icons.hub_outlined),
                          selectedIcon: Icon(Icons.hub),
                          label: Text('Mesh'),
                        ),
                        const NavigationRailDestination(
                          icon: Icon(Icons.settings_outlined),
                          selectedIcon: Icon(Icons.settings),
                          label: Text('Settings'),
                        ),
                      ],
                      trailing: Padding(
                        padding: const EdgeInsets.only(top: 12, bottom: 12),
                        child: IconButton(
                          tooltip: 'Help & User Guide',
                          icon: const Icon(Icons.help_outline_rounded),
                          onPressed: _openHelpAbout,
                        ),
                      ),
                    ),
                    const VerticalDivider(width: 1),
                    Expanded(child: mainBody),
                  ],
                ),
              );
            }

            return Scaffold(
              appBar: AppBar(
                title: Text(
                  _tabIndex == 0
                      ? (ctrl.account != null
                          ? 'MeshChat • ${ctrl.account!.taggedDisplayName}'
                          : 'MeshChat')
                      : _tabIndex == 1
                          ? 'Tactical Radar'
                          : _tabIndex == 2
                              ? 'Wi-Fi Mesh Network'
                              : 'Settings',
                ),
                actions: [
                  IconButton(
                    tooltip: 'Add Friend via QR Code',
                    icon: const Icon(Icons.qr_code_scanner),
                    onPressed: () {
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => QrFriendScreen(controller: ctrl),
                        ),
                      );
                    },
                  ),
                  IconButton(
                    tooltip: 'Scan Wi-Fi Direct & mDNS',
                    icon: const Icon(Icons.wifi_find),
                    onPressed: ctrl.scanMeshNow,
                  ),
                  IconButton(
                    tooltip: 'Help & User Guide',
                    icon: const Icon(Icons.help_outline_rounded),
                    onPressed: _openHelpAbout,
                  ),
                ],
              ),
              body: mainBody,
              bottomNavigationBar: NavigationBar(
                selectedIndex: _tabIndex,
                onDestinationSelected: (i) => setState(() => _tabIndex = i),
                destinations: [
                  const NavigationDestination(
                    icon: Icon(Icons.chat_bubble_outline),
                    selectedIcon: Icon(Icons.chat_bubble),
                    label: 'Chats',
                  ),
                  NavigationDestination(
                    icon: Badge(
                      isLabelVisible: radarBadgeCount > 0,
                      label: Text('$radarBadgeCount'),
                      child: const Icon(Icons.radar_outlined),
                    ),
                    selectedIcon: Badge(
                      isLabelVisible: radarBadgeCount > 0,
                      label: Text('$radarBadgeCount'),
                      child: const Icon(Icons.radar),
                    ),
                    label: 'Radar',
                  ),
                  const NavigationDestination(
                    icon: Icon(Icons.hub_outlined),
                    selectedIcon: Icon(Icons.hub),
                    label: 'Mesh',
                  ),
                  const NavigationDestination(
                    icon: Icon(Icons.settings_outlined),
                    selectedIcon: Icon(Icons.settings),
                    label: 'Settings',
                  ),
                ],
              ),
            );
          },
        ),
        if (ctrl.settings.sosBeaconEnabled)
          _DraggableSosHoldOverlay(
            isSosActive: ctrl.isSelfSosActive,
            initialSnapRight: ctrl.sosBtnSnapRight,
            initialYFraction: ctrl.sosBtnYFraction,
            onPositionSaved: (snapRight, yFraction) =>
                ctrl.saveSosButtonPosition(
              snapRight: snapRight,
              yFraction: yFraction,
            ),
            onTriggerSos: ctrl.triggerSos,
            onStopSos: ctrl.stopSos,
          ),
        VoiceCallOverlay(controller: ctrl),
      ],
    );
  }

  Widget _buildTabContent(
    AppController ctrl,
    bool isWide,
    PeerContact? selectedPeer,
    MeshGroup? selectedGroup,
  ) {
    if (_tabIndex == 1) {
      return TacticalRadarScreen(
        controller: ctrl,
        focusLat: _radarFocusLat,
        focusLng: _radarFocusLng,
        focusLabel: _radarFocusLabel,
        embedded: true,
      );
    }
    if (_tabIndex == 2) {
      return MeshMonitorScreen(controller: ctrl);
    }
    if (_tabIndex == 3) {
      return SettingsScreen(controller: ctrl);
    }

    final listPane = _ChatsAndFriendsPane(controller: ctrl);
    if (!isWide) return listPane;

    return Row(
      children: [
        SizedBox(width: 340, child: listPane),
        const VerticalDivider(width: 1),
        Expanded(
          child: (selectedPeer == null && selectedGroup == null)
              ? const Center(
                  child: Text(
                    'Select a Friend, Group, or Nearby Wi-Fi Node to start an offline encrypted chat',
                  ),
                )
              : ChatScreen(
                  controller: ctrl,
                  peer: selectedPeer,
                  group: selectedGroup,
                ),
        ),
      ],
    );
  }
}

class _SosAlertBanner extends StatefulWidget {
  final List<SosAlertInfo> alerts;
  final AppController controller;
  final void Function(SosAlertInfo alert) onViewRadar;

  const _SosAlertBanner({
    required this.alerts,
    required this.controller,
    required this.onViewRadar,
  });

  @override
  State<_SosAlertBanner> createState() => _SosAlertBannerState();
}

class _SosAlertBannerState extends State<_SosAlertBanner>
    with SingleTickerProviderStateMixin {
  late final AnimationController _flashCtrl;
  bool _minimized = false;
  String _lastPrimaryKey = '';

  @override
  void initState() {
    super.initState();
    final first = widget.alerts.first;
    _lastPrimaryKey = '${first.senderUsername}:${first.timestampMs}';
    _flashCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 700),
    )..repeat(reverse: true);
  }

  @override
  void didUpdateWidget(covariant _SosAlertBanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    final first = widget.alerts.first;
    final nextKey = '${first.senderUsername}:${first.timestampMs}';
    if (nextKey != _lastPrimaryKey) {
      _lastPrimaryKey = nextKey;
      // Auto-expand to slim bar whenever a brand-new SOS alert arrives.
      if (_minimized) {
        _minimized = false;
      }
    }
  }

  @override
  void dispose() {
    _flashCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final primary = widget.alerts.first;
    final hasAnyUnmuted =
        widget.controller.isSosAlarmPlaying || widget.alerts.any((a) => !a.isMuted);
    final scopeTag = primary.isPublicSos ? 'PUBLIC' : 'FRIEND';
    final countTag =
        widget.alerts.length > 1 ? ' (${widget.alerts.length})' : '';
    final ownGps = widget.controller.bestAvailableGps;
    final distSuffix = (ownGps != null &&
            OfflineLocationHelper.isValidCoordinate(ownGps.lat, ownGps.lng) &&
            primary.hasValidCoordinates)
        ? ' • ${OfflineLocationHelper.formatDistance(OfflineLocationHelper.stabilizedDisplayDistanceMeters(ownGps.lat, ownGps.lng, primary.lat, primary.lng))}'
        : '';

    return AnimatedBuilder(
      animation: _flashCtrl,
      builder: (context, child) {
        final bgColor = Color.lerp(
          const Color(0xFFB71C1C),
          const Color(0xFFE53935),
          _flashCtrl.value,
        )!;
        return Material(
          color: bgColor,
          elevation: 3,
          child: _minimized
              ? Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
                  child: Row(
                    children: [
                      const Icon(Icons.sos, color: Colors.white, size: 16),
                      const SizedBox(width: 6),
                      Expanded(
                        child: InkWell(
                          onTap: () => widget.onViewRadar(primary),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            child: Text(
                              'SOS$countTag: ${primary.senderDisplayName}$distSuffix',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w700,
                                fontSize: 12,
                              ),
                            ),
                          ),
                        ),
                      ),
                      if (hasAnyUnmuted)
                        IconButton(
                          tooltip: 'Mute SOS Alarm',
                          padding: EdgeInsets.zero,
                          onPressed: widget.controller.muteSosAlarm,
                          icon: const Icon(Icons.volume_off,
                              color: Colors.white, size: 18),
                        ),
                      IconButton(
                        tooltip: 'Expand SOS Bar',
                        padding: EdgeInsets.zero,
                        onPressed: () => setState(() => _minimized = false),
                        icon: const Icon(Icons.add,
                            color: Colors.white, size: 20),
                      ),
                    ],
                  ),
                )
              : Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.warning_amber_rounded,
                        color: Colors.white,
                        size: 18,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: InkWell(
                          onTap: () => widget.onViewRadar(primary),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 10),
                            child: Text(
                              'SOS$countTag: ${primary.senderDisplayName} #${primary.shortTag} • $scopeTag$distSuffix • ${primary.batteryPercent}%',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w800,
                                fontSize: 12.5,
                              ),
                            ),
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'View on Radar',
                        padding: EdgeInsets.zero,
                        onPressed: () => widget.onViewRadar(primary),
                        icon: const Icon(Icons.radar,
                            color: Colors.white, size: 20),
                      ),
                      if (hasAnyUnmuted)
                        IconButton(
                          tooltip: 'Mute SOS Alarm',
                          padding: EdgeInsets.zero,
                          onPressed: widget.controller.muteSosAlarm,
                          icon: const Icon(Icons.volume_off,
                              color: Colors.white, size: 20),
                        ),
                      IconButton(
                        tooltip: 'Hide / Minimize SOS Banner',
                        padding: EdgeInsets.zero,
                        onPressed: () => setState(() => _minimized = true),
                        icon: const Icon(Icons.remove,
                            color: Colors.white, size: 20),
                      ),
                    ],
                  ),
                ),
        );
      },
    );
  }
}

class _DraggableSosHoldOverlay extends StatefulWidget {
  final bool isSosActive;
  final bool initialSnapRight;
  final double initialYFraction;
  final Future<void> Function(bool snapRight, double yFraction) onPositionSaved;
  final Future<void> Function() onTriggerSos;
  final Future<void> Function() onStopSos;

  const _DraggableSosHoldOverlay({
    required this.isSosActive,
    required this.initialSnapRight,
    required this.initialYFraction,
    required this.onPositionSaved,
    required this.onTriggerSos,
    required this.onStopSos,
  });

  @override
  State<_DraggableSosHoldOverlay> createState() =>
      _DraggableSosHoldOverlayState();
}

class _DraggableSosHoldOverlayState extends State<_DraggableSosHoldOverlay>
    with SingleTickerProviderStateMixin {
  static const double _btnSize = 46.0;
  static const double _edgeMargin = 10.0;

  late final AnimationController _holdCtrl;
  bool _holding = false;
  bool _firedThisHold = false;
  bool _isDragging = false;
  bool _snapRight = true;
  double _yFraction = 0.48;
  double? _dragLeft;
  double? _dragTop;
  Offset? _downGlobal;
  DateTime? _downAt;

  @override
  void initState() {
    super.initState();
    _snapRight = widget.initialSnapRight;
    _yFraction = widget.initialYFraction.clamp(0.08, 0.88);
    _holdCtrl = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 3),
    )..addStatusListener((status) {
        if (status == AnimationStatus.completed &&
            !_firedThisHold &&
            !_isDragging) {
          _firedThisHold = true;
          _holding = false;
          widget.onTriggerSos();
        }
      });
  }

  @override
  void didUpdateWidget(covariant _DraggableSosHoldOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_isDragging &&
        (oldWidget.initialSnapRight != widget.initialSnapRight ||
            (oldWidget.initialYFraction - widget.initialYFraction).abs() >
                0.001)) {
      _snapRight = widget.initialSnapRight;
      _yFraction = widget.initialYFraction.clamp(0.08, 0.88);
    }
  }

  @override
  void dispose() {
    _holdCtrl.dispose();
    super.dispose();
  }

  Future<void> _showHoldCountdownDialog() async {
    var secondsLeft = 3;
    Timer? timer;
    final confirmed = await showDialog<bool>(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          timer ??= Timer.periodic(const Duration(seconds: 1), (t) {
            if (!ctx.mounted) {
              t.cancel();
              return;
            }
            if (secondsLeft <= 1) {
              t.cancel();
              if (Navigator.of(ctx).canPop()) {
                Navigator.of(ctx).pop(true);
              }
            } else {
              setDialogState(() => secondsLeft--);
            }
          });
          return AlertDialog(
            backgroundColor: const Color(0xFFB71C1C),
            title: const Row(
              children: [
                Icon(Icons.sos, color: Colors.white, size: 28),
                SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Trigger Friends-Only SOS?',
                    style: TextStyle(color: Colors.white),
                  ),
                ),
              ],
            ),
            content: Text(
              'Alerting Saved Friends with your GPS & battery level across all mesh hops (stranger nodes relay silently without sounding an alarm) in $secondsLeft s...\n\nNeed to alert everyone nearby? Use "Public Disaster SOS" inside Tactical Radar.',
              style: const TextStyle(color: Colors.white),
            ),
            actions: [
              TextButton(
                style: TextButton.styleFrom(foregroundColor: Colors.white),
                onPressed: () {
                  timer?.cancel();
                  Navigator.of(ctx).pop(false);
                },
                child: const Text('Cancel'),
              ),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: Colors.white,
                  foregroundColor: const Color(0xFFB71C1C),
                ),
                onPressed: () {
                  timer?.cancel();
                  Navigator.of(ctx).pop(true);
                },
                child: const Text('SEND SOS NOW'),
              ),
            ],
          );
        },
      ),
    );
    timer?.cancel();
    if (confirmed == true) {
      await widget.onTriggerSos();
    }
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final media = MediaQuery.of(context);
        final screenW = constraints.maxWidth;
        final screenH = constraints.maxHeight;
        final minLeft = _edgeMargin;
        final maxLeft = math.max(minLeft, screenW - _btnSize - _edgeMargin);
        final minTop = media.padding.top + 56.0;
        final maxTop = math.max(
          minTop + 12.0,
          screenH - media.padding.bottom - _btnSize - 76.0,
        );
        final usableH = math.max(1.0, maxTop - minTop);

        final dockedLeft = _snapRight ? maxLeft : minLeft;
        final dockedTop =
            (minTop + usableH * _yFraction).clamp(minTop, maxTop);

        final currentLeft =
            (_isDragging && _dragLeft != null) ? _dragLeft! : dockedLeft;
        final currentTop =
            (_isDragging && _dragTop != null) ? _dragTop! : dockedTop;

        return Stack(
          children: [
            AnimatedPositioned(
              duration: _isDragging
                  ? Duration.zero
                  : const Duration(milliseconds: 190),
              curve: Curves.easeOutCubic,
              left: currentLeft,
              top: currentTop,
              width: _btnSize,
              height: _btnSize,
              child: Listener(
                onPointerDown: (e) {
                  _downGlobal = e.position;
                  _downAt = DateTime.now();
                  _isDragging = false;
                  _firedThisHold = false;
                  _dragLeft = currentLeft;
                  _dragTop = currentTop;
                  if (!widget.isSosActive) {
                    _holding = true;
                    _holdCtrl.forward(from: 0.0);
                  }
                  setState(() {});
                },
                onPointerMove: (e) {
                  final start = _downGlobal;
                  if (start == null) return;
                  if (!_isDragging && (e.position - start).distance > 10.0) {
                    _isDragging = true;
                    _holding = false;
                    _holdCtrl.reset();
                  }
                  if (_isDragging) {
                    _dragLeft = ((_dragLeft ?? dockedLeft) + e.delta.dx)
                        .clamp(minLeft, maxLeft);
                    _dragTop = ((_dragTop ?? dockedTop) + e.delta.dy)
                        .clamp(minTop, maxTop);
                    setState(() {});
                  }
                },
                onPointerUp: (_) {
                  if (_isDragging) {
                    final dropLeft = _dragLeft ?? dockedLeft;
                    final dropTop = _dragTop ?? dockedTop;
                    final centerX = dropLeft + (_btnSize / 2);
                    final nextSnapRight = centerX >= (screenW / 2);
                    final nextYFraction =
                        ((dropTop - minTop) / usableH).clamp(0.0, 1.0);
                    _isDragging = false;
                    _dragLeft = null;
                    _dragTop = null;
                    _snapRight = nextSnapRight;
                    _yFraction = nextYFraction;
                    _downGlobal = null;
                    setState(() {});
                    widget.onPositionSaved(nextSnapRight, nextYFraction);
                    return;
                  }

                  final down = _downAt;
                  final wasQuickTap = down != null &&
                      DateTime.now().difference(down).inMilliseconds < 350;
                  _downGlobal = null;
                  if (widget.isSosActive) {
                    _holding = false;
                    setState(() {});
                    if (wasQuickTap) {
                      widget.onStopSos();
                    }
                    return;
                  }

                  if (!_firedThisHold) {
                    _holdCtrl.reset();
                  }
                  _holding = false;
                  setState(() {});
                  if (wasQuickTap && !_firedThisHold) {
                    _showHoldCountdownDialog();
                  }
                },
                onPointerCancel: (_) {
                  _isDragging = false;
                  _dragLeft = null;
                  _dragTop = null;
                  _downGlobal = null;
                  _holding = false;
                  _holdCtrl.reset();
                  setState(() {});
                },
                child: widget.isSosActive
                    ? Tooltip(
                        message: 'SOS Active — tap to stop or drag to move',
                        child: Material(
                          color: const Color(0xFFB71C1C).withValues(alpha: 0.94),
                          shape: const CircleBorder(),
                          elevation: _isDragging ? 10 : 6,
                          child: Stack(
                            alignment: Alignment.center,
                            children: [
                              const SizedBox.expand(
                                child: CircularProgressIndicator(
                                  value: 1.0,
                                  strokeWidth: 3.2,
                                  color: Colors.white,
                                ),
                              ),
                              const Icon(
                                Icons.stop_rounded,
                                color: Colors.white,
                                size: 24,
                              ),
                            ],
                          ),
                        ),
                      )
                    : AnimatedBuilder(
                        animation: _holdCtrl,
                        builder: (context, _) {
                          final circleColor = _holding || _isDragging
                              ? const Color(0xFFB71C1C).withValues(alpha: 0.94)
                              : const Color(0xFFD32F2F).withValues(alpha: 0.84);
                          return Tooltip(
                            message:
                                'Hold 3s for SOS, or drag to move anywhere',
                            child: Material(
                              color: circleColor,
                              shape: const CircleBorder(),
                              elevation: _isDragging ? 10 : 5,
                              child: Stack(
                                alignment: Alignment.center,
                                children: [
                                  SizedBox.expand(
                                    child: CircularProgressIndicator(
                                      value: _holding ? _holdCtrl.value : 0.0,
                                      strokeWidth: 3.2,
                                      backgroundColor:
                                          Colors.white.withValues(alpha: 0.28),
                                      color: Colors.white,
                                    ),
                                  ),
                                  Icon(
                                    _holding
                                        ? Icons.emergency_share
                                        : Icons.sos,
                                    color: Colors.white,
                                    size: _holding ? 22 : 21,
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _ChatsAndFriendsPane extends StatefulWidget {
  final AppController controller;
  const _ChatsAndFriendsPane({required this.controller});

  @override
  State<_ChatsAndFriendsPane> createState() => _ChatsAndFriendsPaneState();
}

class _ChatsAndFriendsPaneState extends State<_ChatsAndFriendsPane> {
  final TextEditingController _searchCtrl = TextEditingController();
  bool _requestsExpanded = false;

  @override
  void initState() {
    super.initState();
    _searchCtrl.text = widget.controller.peerSearchQuery;
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  bool _matchesQuery(String q, List<String> fields) {
    if (q.isEmpty) return true;
    for (final f in fields) {
      if (f.toLowerCase().contains(q)) return true;
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final theme = Theme.of(context);
    final q = controller.peerSearchQuery.trim().toLowerCase();
    final friends = controller.friends;
    final messageRequests = controller.messageRequests;
    final allGroups = controller.groups;
    final groups = q.isEmpty
        ? allGroups
        : allGroups
            .where((g) => _matchesQuery(q, [g.groupName, ...g.members]))
            .toList();
    final allDiscovered = controller.meshEngine.discoveredPeers;
    final discovered = q.isEmpty
        ? allDiscovered
        : allDiscovered
            .where(
              (d) => _matchesQuery(
                q,
                [d.displayName, d.username, d.shortTag, '#${d.shortTag}'],
              ),
            )
            .toList();

    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
          sliver: SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!controller.hasPermissions)
                  Card(
                    color: theme.colorScheme.errorContainer,
                    child: ListTile(
                      leading: const Icon(Icons.wifi_lock),
                      title: const Text('Wi-Fi Discovery Permission Needed'),
                      subtitle: const Text(
                        'Required on Android 8-15 for Wi-Fi Direct DNS-SD & mDNS discovery.',
                      ),
                      trailing: FilledButton(
                        onPressed: controller.requestPermissions,
                        child: const Text('Grant'),
                      ),
                    ),
                  ),
                StoriesStrip(controller: controller),
                const Divider(height: 12),
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: TextField(
                    controller: _searchCtrl,
                    onChanged: (v) => controller.setPeerSearchQuery(v),
                    decoration: InputDecoration(
                      hintText: 'Search friends, #tag, @username, or nearby nodes...',
                      isDense: true,
                      prefixIcon: const Icon(Icons.search, size: 20),
                      suffixIcon: _searchCtrl.text.isNotEmpty
                          ? IconButton(
                              tooltip: 'Clear search',
                              icon: const Icon(Icons.close, size: 18),
                              onPressed: () {
                                _searchCtrl.clear();
                                controller.setPeerSearchQuery('');
                              },
                            )
                          : null,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                  ),
                ),
                if (messageRequests.isNotEmpty)
                  Card(
                    margin: const EdgeInsets.only(bottom: 10),
                    color: theme.colorScheme.secondaryContainer
                        .withValues(alpha: 0.45),
                    child: Column(
                      children: [
                        ListTile(
                          dense: true,
                          onTap: () => setState(
                            () => _requestsExpanded = !_requestsExpanded,
                          ),
                          leading: Badge(
                            label: Text('${messageRequests.length}'),
                            child: const Icon(Icons.mark_chat_unread_outlined),
                          ),
                          title: Text(
                            'Message Requests (${messageRequests.length})',
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                          subtitle: const Text(
                            'Unknown senders • Heavy media blocked until accepted',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          trailing: Icon(
                            _requestsExpanded
                                ? Icons.keyboard_arrow_up
                                : Icons.keyboard_arrow_down,
                          ),
                        ),
                        if (_requestsExpanded) ...[
                          const Divider(height: 1),
                          ...messageRequests.map(
                            (req) => ListTile(
                              onTap: () => controller.openChat(req.username),
                              leading: UserAvatar(
                                displayName: req.displayName,
                                avatarBase64: req.avatarBase64,
                                isOnline: req.isActiveOnline,
                                showStatusDot: true,
                              ),
                              title: PeerIdentityTitle(
                                displayName: req.displayName,
                                shortTag: req.shortTag,
                                isVerified: false,
                                compactBadge: true,
                              ),
                              subtitle: Text(
                                req.lastMessagePreview.isNotEmpty
                                    ? '@${req.username} • ${req.lastMessagePreview}'
                                    : '@${req.username}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              trailing: Wrap(
                                spacing: 4,
                                children: [
                                  FilledButton.tonal(
                                    onPressed: () => controller
                                        .acceptMessageRequest(req.username),
                                    child: const Text('Accept'),
                                  ),
                                  IconButton(
                                    tooltip: 'Block Sender',
                                    color: theme.colorScheme.error,
                                    onPressed: () =>
                                        controller.blockMessageRequest(
                                      req.username,
                                      displayName: req.displayName,
                                    ),
                                    icon: const Icon(Icons.block, size: 20),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
        if (discovered.isNotEmpty) ...[
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(18, 4, 18, 6),
            sliver: SliverToBoxAdapter(
              child: Text(
                'Nearby Active Wi-Fi & BLE Nodes (${discovered.length})',
                style: theme.textTheme.labelLarge,
              ),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            sliver: SliverList.builder(
              itemCount: discovered.length,
              itemBuilder: (context, index) {
                final d = discovered[index];
                final isVerified = controller.isVerifiedPeer(d.username);
                return Card(
                  child: ListTile(
                    onTap: () => _connectAndOpenDiscovered(d),
                    leading: UserAvatar(
                      displayName: d.displayName,
                      avatarBase64: d.avatarBase64,
                      isOnline: true,
                      showStatusDot: true,
                    ),
                    title: PeerIdentityTitle(
                      displayName: d.displayName,
                      shortTag: d.shortTag,
                      isVerified: isVerified,
                      compactBadge: true,
                    ),
                    subtitle: Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          _TransportBadge(
                            label: d.transportBadge,
                            hasWifi: d.hasWifi,
                            hasBle: d.hasBle,
                          ),
                          Text(
                            '@${d.username} • ${d.detailSubtitle}',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    trailing: FilledButton.tonal(
                      onPressed: () => _connectAndOpenDiscovered(d),
                      child: const Text('Chat'),
                    ),
                  ),
                );
              },
            ),
          ),
          const SliverToBoxAdapter(child: SizedBox(height: 10)),
        ],
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 4),
          sliver: SliverToBoxAdapter(
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Group Chats',
                    style: theme.textTheme.labelLarge,
                  ),
                ),
                FilledButton.tonalIcon(
                  onPressed: () => _showCreateGroupDialog(context),
                  icon: const Icon(Icons.group_add, size: 18),
                  label: const Text('Create Group'),
                ),
              ],
            ),
          ),
        ),
        if (groups.isNotEmpty)
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            sliver: SliverList.builder(
              itemCount: groups.length,
              itemBuilder: (context, index) => _GroupTile(
                group: groups[index],
                controller: controller,
              ),
            ),
          )
        else
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 4),
            sliver: SliverToBoxAdapter(
              child: Text(
                'Create a group to message multiple friends across Wi-Fi + BLE hops.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(18, 10, 18, 6),
          sliver: SliverToBoxAdapter(
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    controller.totalFriendsCount > 0
                        ? 'Friends & Saved Chats (${controller.totalFriendsCount})'
                        : 'Friends & Saved Chats',
                    style: theme.textTheme.labelLarge,
                  ),
                ),
                FilledButton.tonalIcon(
                  onPressed: () {
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => QrFriendScreen(controller: controller),
                      ),
                    );
                  },
                  icon: const Icon(Icons.qr_code_2, size: 18),
                  label: const Text('QR Add'),
                ),
              ],
            ),
          ),
        ),
        if (friends.isEmpty)
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 20),
            sliver: SliverToBoxAdapter(
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    children: [
                      Icon(
                        Icons.people_outline,
                        size: 40,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        q.isNotEmpty
                            ? 'No friends match "$q".'
                            : 'No saved friends yet. Nearby Wi-Fi Direct phones and Windows/Linux PCs will appear above.',
                        textAlign: TextAlign.center,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          )
        else
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            sliver: SliverList.builder(
              itemCount: friends.length,
              itemBuilder: (context, index) => _FriendTile(
                peer: friends[index],
                controller: controller,
              ),
            ),
          ),
        if (controller.hasMoreFriends)
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
            sliver: SliverToBoxAdapter(
              child: Center(
                child: OutlinedButton.icon(
                  onPressed: controller.loadMoreFriends,
                  icon: const Icon(Icons.expand_more),
                  label: Text(
                    'Load more friends (${friends.length}/${controller.totalFriendsCount})',
                  ),
                ),
              ),
            ),
          )
        else
          const SliverToBoxAdapter(child: SizedBox(height: 20)),
      ],
    );
  }

  Future<void> _showCreateGroupDialog(BuildContext context) async {
    final controller = widget.controller;
    final nameCtrl = TextEditingController();
    final selfUser = controller.account?.username.toLowerCase() ?? '';
    final candidateMap = <String, ({String displayName, String tag, bool verified})>{};
    for (final p in controller.friends) {
      final u = p.username.trim().toLowerCase();
      if (u != selfUser && !MeshGroup.isTemporaryBleId(u)) {
        candidateMap[u] = (
          displayName: p.displayName,
          tag: p.shortTag,
          verified: true,
        );
      }
    }
    for (final d in controller.meshEngine.discoveredPeers) {
      final u = d.username.trim().toLowerCase();
      if (u != selfUser && !MeshGroup.isTemporaryBleId(u)) {
        candidateMap.putIfAbsent(
          u,
          () => (
            displayName: d.displayName,
            tag: d.shortTag,
            verified: controller.isVerifiedPeer(u),
          ),
        );
      }
    }
    final candidateEntries = candidateMap.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    final selected = <String>{};

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final canCreate = nameCtrl.text.trim().isNotEmpty;
          return AlertDialog(
            title: const Text('Create Offline Group'),
            content: SizedBox(
              width: 360,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextField(
                    controller: nameCtrl,
                    autofocus: true,
                    onChanged: (_) => setDialogState(() {}),
                    decoration: const InputDecoration(
                      labelText: 'Group Name',
                      hintText: 'e.g. Camp Mesh, Field Team',
                      prefixIcon: Icon(Icons.groups_outlined),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Select Friends to Add',
                    style: Theme.of(ctx).textTheme.labelMedium,
                  ),
                  const SizedBox(height: 6),
                  if (candidateEntries.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Text(
                        'No friends discovered yet — you can still create the group and add friends later.',
                        style: Theme.of(ctx).textTheme.bodySmall,
                      ),
                    )
                  else
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 220),
                      child: ListView.builder(
                        shrinkWrap: true,
                        itemCount: candidateEntries.length,
                        itemBuilder: (ctx, idx) {
                          final e = candidateEntries[idx];
                          final checked = selected.contains(e.key);
                          return CheckboxListTile(
                            dense: true,
                            value: checked,
                            title: PeerIdentityTitle(
                              displayName: e.value.displayName,
                              shortTag: e.value.tag,
                              isVerified: e.value.verified,
                              compactBadge: true,
                            ),
                            subtitle: Text('@${e.key}'),
                            onChanged: (val) {
                              setDialogState(() {
                                if (val == true) {
                                  selected.add(e.key);
                                } else {
                                  selected.remove(e.key);
                                }
                              });
                            },
                          );
                        },
                      ),
                    ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('Cancel'),
              ),
              FilledButton.icon(
                onPressed: canCreate
                    ? () async {
                        final groupName = nameCtrl.text.trim();
                        Navigator.of(ctx).pop();
                        await controller.createGroup(
                          groupName: groupName,
                          memberUsernames: selected.toList(),
                        );
                      }
                    : null,
                icon: const Icon(Icons.check),
                label: const Text('Create'),
              ),
            ],
          );
        },
      ),
    );
    nameCtrl.dispose();
  }

  Future<void> _connectAndOpenDiscovered(DiscoveredServicePeer d) async {
    final controller = widget.controller;
    await controller.meshEngine.connectToDiscoveredPeer(
      d.preferredAddress,
      port: d.tcpPort,
      username: d.username,
      force: true,
    );
    await controller.addFriendAndOpen(
      PeerContact(
        ownerUsername: controller.account!.username,
        username: d.username,
        displayName: d.displayName,
        publicKeyBase64: d.publicKeyBase64,
        avatarBase64: d.avatarBase64,
        isFriend: true,
        reachability: PeerReachability.directWifi,
        hopCount: 1,
        wifiIp: d.wifiAddress,
        bleDeviceId: d.bleDeviceId,
        lastIpAddress: d.wifiAddress,
        deviceAddress: d.p2pAddress ??
            (d.bleDeviceId != null ? 'ble:${d.bleDeviceId}' : null),
        lastSeenMs: DateTime.now().millisecondsSinceEpoch,
      ),
    );
  }
}

class _TransportBadge extends StatelessWidget {
  final String label;
  final bool hasWifi;
  final bool hasBle;

  const _TransportBadge({
    required this.label,
    required this.hasWifi,
    required this.hasBle,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: hasWifi
            ? theme.colorScheme.primaryContainer
            : theme.colorScheme.secondaryContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (hasWifi) const Icon(Icons.wifi, size: 12),
          if (hasWifi && hasBle) const SizedBox(width: 3),
          if (hasBle) const Icon(Icons.bluetooth, size: 12),
          const SizedBox(width: 4),
          Text(
            label,
            style: theme.textTheme.labelSmall?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _GroupTile extends StatelessWidget {
  final MeshGroup group;
  final AppController controller;

  const _GroupTile({required this.group, required this.controller});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final selected = controller.selectedGroupId == group.groupId;
    final typingSummary =
        controller.meshEngine.groupTypingSummary(group.groupId);

    return Card(
      color: selected ? theme.colorScheme.secondaryContainer : null,
      child: ListTile(
        onTap: () => controller.openGroupChat(group.groupId),
        leading: CircleAvatar(
          backgroundColor: theme.colorScheme.primaryContainer,
          foregroundColor: theme.colorScheme.onPrimaryContainer,
          child: const Icon(Icons.groups),
        ),
        title: Row(
          children: [
            Expanded(
              child: Text(
                group.groupName,
                style: const TextStyle(fontWeight: FontWeight.w600),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (group.isMuted)
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: Icon(
                  Icons.notifications_off_outlined,
                  size: 14,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                '${MeshGroup.sanitizeMembers(group.members).length} members',
                style: theme.textTheme.labelSmall?.copyWith(fontSize: 10),
              ),
            ),
          ],
        ),
        subtitle: Text(
          typingSummary ??
              (group.lastMessagePreview.isNotEmpty
                  ? group.lastMessagePreview
                  : '@${MeshGroup.sanitizeMembers(group.members).join(", @")}'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: typingSummary != null
              ? const TextStyle(
                  color: AppTheme.meshAccentMint,
                  fontStyle: FontStyle.italic,
                  fontWeight: FontWeight.w600,
                )
              : null,
        ),
        trailing: group.unreadCount > 0
            ? Badge(label: Text('${group.unreadCount}'))
            : null,
      ),
    );
  }
}

class _FriendTile extends StatelessWidget {
  final PeerContact peer;
  final AppController controller;

  const _FriendTile({required this.peer, required this.controller});

  String _formatLastSeenShort(int lastSeenMs) {
    if (lastSeenMs <= 0) return '';
    final dt = DateTime.fromMillisecondsSinceEpoch(lastSeenMs);
    final now = DateTime.now();
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    final today = DateTime(now.year, now.month, now.day);
    final seenDay = DateTime(dt.year, dt.month, dt.day);
    final diffDays = today.difference(seenDay).inDays;
    if (diffDays == 0) return '$hh:$mm';
    if (diffDays == 1) return 'Yesterday $hh:$mm';
    final dd = dt.day.toString().padLeft(2, '0');
    final mo = dt.month.toString().padLeft(2, '0');
    return '$dd/$mo $hh:$mm';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final selected = controller.selectedPeerUsername == peer.username;
    final isRelay = peer.reachability == PeerReachability.meshRelay;
    final isTyping = controller.meshEngine.isPeerTyping(peer.username);
    final liveVia =
        controller.meshEngine.routeViaSummaryForPeer(peer.username) ??
            peer.viaPeerName;
    final statusLabel = !peer.isActiveOnline
        ? 'Offline'
        : isRelay
            ? '${peer.hopCount} ${peer.hopCount == 1 ? "hop" : "hops"}'
            : 'Online';

    return Card(
      color: selected ? theme.colorScheme.secondaryContainer : null,
      child: ListTile(
        onTap: () => controller.openChat(peer.username),
        leading: UserAvatar(
          displayName: peer.displayName,
          avatarBase64: peer.avatarBase64,
          isOnline: peer.isActiveOnline,
          showStatusDot: true,
          onlineDotColor: AppTheme.meshAccentMint,
        ),
        title: Row(
          children: [
            Expanded(
              child: PeerIdentityTitle(
                displayName: peer.displayName,
                shortTag: peer.shortTag,
                isVerified: peer.isFriend,
                compactBadge: true,
              ),
            ),
            if (peer.isMuted)
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: Icon(
                  Icons.notifications_off_outlined,
                  size: 14,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: peer.isActiveOnline
                    ? AppTheme.meshAccentMint.withValues(alpha: 0.16)
                    : theme.colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.circle,
                    size: 7,
                    color: peer.isActiveOnline
                        ? AppTheme.meshAccentMint
                        : Colors.grey,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    statusLabel,
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontSize: 10,
                      color: peer.isActiveOnline
                          ? AppTheme.meshAccentMint
                          : theme.colorScheme.onSurfaceVariant,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        subtitle: Text(
          isTyping
              ? 'typing...'
              : peer.lastMessagePreview.isNotEmpty
                  ? (isRelay && liveVia != null && liveVia.isNotEmpty
                      ? '${peer.lastMessagePreview} • via $liveVia'
                      : peer.lastMessagePreview)
                  : (isRelay
                      ? '@${peer.username} • Online • ${peer.hopCount} ${peer.hopCount == 1 ? "hop" : "hops"} away${liveVia != null && liveVia.isNotEmpty ? " (via $liveVia)" : ""}'
                      : peer.isActiveOnline
                          ? '@${peer.username} • Online (Wi-Fi)'
                          : '@${peer.username} • Offline${peer.lastSeenMs > 0 ? " • Last seen ${_formatLastSeenShort(peer.lastSeenMs)}" : " (Queued on send)"}'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: isTyping
              ? const TextStyle(
                  color: AppTheme.meshAccentMint,
                  fontStyle: FontStyle.italic,
                  fontWeight: FontWeight.w600,
                )
              : null,
        ),
        trailing: peer.unreadCount > 0
            ? Badge(label: Text('${peer.unreadCount}'))
            : null,
      ),
    );
  }
}

class _MeshAutoPilotHeaderBar extends StatelessWidget {
  final AppController controller;
  const _MeshAutoPilotHeaderBar({required this.controller});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final engine = controller.meshEngine;
    final enabled = controller.settings.meshEnabled;
    final peerCount = engine.activeMeshPeerCount;
    final statusDetail = !enabled
        ? 'Paused — Wi-Fi & Bluetooth untouched'
        : (engine.isManualHotspotActive || engine.isWifiGroupOwner)
            ? 'Offline Hotspot Active • $peerCount ${peerCount == 1 ? "peer" : "peers"}'
            : engine.isConnectedToRegularWifi
                ? 'Coexisting on Wi-Fi LAN • $peerCount ${peerCount == 1 ? "peer" : "peers"}'
                : 'BLE + Wi-Fi Ready • $peerCount ${peerCount == 1 ? "peer" : "peers"}';

    return Material(
      color: theme.colorScheme.surfaceContainerLow,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: theme.colorScheme.outlineVariant.withValues(alpha: 0.45),
            ),
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 9,
              height: 9,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: enabled
                    ? AppTheme.meshAccentMint
                    : theme.colorScheme.outline,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Mesh Auto-Pilot',
                    style: theme.textTheme.labelLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Text(
                    statusDetail,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontSize: 11,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            Switch(
              key: const Key('mesh_autopilot_switch'),
              value: enabled,
              onChanged: controller.toggleMeshAutoPilot,
            ),
          ],
        ),
      ),
    );
  }
}

