import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/material.dart';

import '../../core/location/offline_location_helper.dart';
import '../../models/mesh_models.dart';
import '../../network/platform_bridge.dart';
import '../../state/app_controller.dart';
import '../widgets/identity_badge.dart';
import '../widgets/offline_survival_ai_card.dart';
import '../widgets/survival_tools_card.dart';

class TacticalRadarScreen extends StatefulWidget {
  final AppController controller;
  final double? focusLat;
  final double? focusLng;
  final String? focusLabel;
  final bool embedded;

  const TacticalRadarScreen({
    super.key,
    required this.controller,
    this.focusLat,
    this.focusLng,
    this.focusLabel,
    this.embedded = false,
  });

  @override
  State<TacticalRadarScreen> createState() => _TacticalRadarScreenState();
}

class _TacticalRadarScreenState extends State<TacticalRadarScreen>
    with SingleTickerProviderStateMixin {
  static const List<double> _rangeScalesMeters = [100, 500, 1000, 5000];
  static const int _maxCanvasPins = 50;

  late final AnimationController _pulseCtrl;
  final TextEditingController _rosterSearchCtrl = TextEditingController();
  StreamSubscription<double>? _compassSub;
  double _compassHeading = 0.0;
  bool _hasCompassReading = false;
  double _rangeMeters = 1000.0;
  bool _headingUp = Platform.isAndroid;
  bool _controlsExpanded = false;
  int _viewMode = 0;
  String? _selectedPeerUsername;
  String _rosterQuery = '';

  @override
  void initState() {
    super.initState();
    _pulseCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1600),
    )..repeat();
    if (Platform.isAndroid) {
      _compassSub = PlatformBridge.compassHeadingStream().listen((rawDeg) {
        if (!mounted) return;
        final normalizedRaw = ((rawDeg % 360.0) + 360.0) % 360.0;
        if (!_hasCompassReading) {
          setState(() {
            _hasCompassReading = true;
            _compassHeading = normalizedRaw;
          });
          return;
        }
        final smoothed = OfflineLocationHelper.smoothAngleDegrees(
          _compassHeading,
          normalizedRaw,
          alpha: 0.25,
        );
        if (OfflineLocationHelper.angularDiffDegrees(smoothed, _compassHeading) >= 0.5) {
          setState(() => _compassHeading = smoothed);
        }
      });
    }
    if (widget.focusLat != null && widget.focusLng != null) {
      _autoAdjustRangeForTarget();
    }
  }

  @override
  void didUpdateWidget(covariant TacticalRadarScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if ((widget.focusLat != oldWidget.focusLat ||
            widget.focusLng != oldWidget.focusLng) &&
        widget.focusLat != null &&
        widget.focusLng != null) {
      _autoAdjustRangeForTarget();
    }
  }

  void _autoAdjustRangeForTarget() {
    final center = widget.controller.bestAvailableGps;
    if (center == null || widget.focusLat == null || widget.focusLng == null) {
      return;
    }
    final dist = OfflineLocationHelper.distanceMeters(
      center.lat,
      center.lng,
      widget.focusLat!,
      widget.focusLng!,
    );
    for (final r in _rangeScalesMeters) {
      if (dist <= r * 0.9) {
        _rangeMeters = r;
        return;
      }
    }
    _rangeMeters = 5000.0;
  }

  @override
  void dispose() {
    _compassSub?.cancel();
    _pulseCtrl.dispose();
    _rosterSearchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = widget.controller;
    final settings = ctrl.settings;
    final theme = Theme.of(context);
    final rawOwnGps = ctrl.bestAvailableGps;
    final ownGps = (rawOwnGps != null &&
            OfflineLocationHelper.isValidCoordinate(rawOwnGps.lat, rawOwnGps.lng))
        ? rawOwnGps
        : null;
    final pins = List<RadarPeerPin>.from(ctrl.radarPeerPins)
        .where((p) => OfflineLocationHelper.isValidCoordinate(p.lat, p.lng))
        .toList();

    if (OfflineLocationHelper.isValidCoordinate(widget.focusLat, widget.focusLng)) {
      pins.insert(
        0,
        RadarPeerPin(
          username: '_focused_target',
          displayName: widget.focusLabel?.isNotEmpty == true
              ? widget.focusLabel!
              : 'Pinned Location',
          lat: widget.focusLat!,
          lng: widget.focusLng!,
          lastSeenMs: DateTime.now().millisecondsSinceEpoch,
          isOnline: true,
        ),
      );
    }

    final validFocus =
        OfflineLocationHelper.isValidCoordinate(widget.focusLat, widget.focusLng);
    final double? centerLat = ownGps?.lat ?? (validFocus ? widget.focusLat : null);
    final double? centerLng = ownGps?.lng ?? (validFocus ? widget.focusLng : null);

    // Prioritize pins rendered on the 60fps Canvas (cap at 50 to avoid TextPainter stalls)
    final painterPins = _prioritizeCanvasPins(pins, centerLat, centerLng);

    final bodyContent = Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 2),
          child: SizedBox(
            width: double.infinity,
            child: SegmentedButton<int>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(
                  value: 0,
                  icon: Icon(Icons.radar, size: 18),
                  label: Text('Radar'),
                ),
                ButtonSegment(
                  value: 1,
                  icon: Icon(Icons.flashlight_on, size: 18),
                  label: Text('Morse & Whistle'),
                ),
                ButtonSegment(
                  value: 2,
                  icon: Icon(Icons.medical_services_outlined, size: 18),
                  label: Text('Rescue AI'),
                ),
              ],
              selected: {_viewMode},
              onSelectionChanged: (sel) =>
                  setState(() => _viewMode = sel.first),
            ),
          ),
        ),
        if (_viewMode == 1)
          Expanded(child: SurvivalToolsCard(service: ctrl.survivalTools))
        else if (_viewMode == 2)
          const Expanded(child: OfflineSurvivalAiCard())
        else ...[
          _buildQuickControlHeader(context, ctrl, settings, ownGps),
          if (!settings.tacticalRadarEnabled)
            Expanded(
              child: Center(
                child: Card(
                  margin: const EdgeInsets.all(24),
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.radar_outlined,
                          size: 56,
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                        const SizedBox(height: 12),
                        Text(
                          'Tactical Radar & Live Beacon is OFF',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 6),
                        const Text(
                          'Turn ON "Tactical Radar & Live Beacon" above to broadcast bearings and view teammates without offline map tiles.',
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 14),
                        FilledButton.icon(
                          onPressed: () => ctrl.updateSettings(
                            settings.copyWith(tacticalRadarEnabled: true),
                          ),
                          icon: const Icon(Icons.power_settings_new),
                          label: const Text('Enable Tactical Radar'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            )
          else
            Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final isWide = constraints.maxWidth >= 760;
                final radarSection = Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 4,
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: Row(
                                children: _rangeScalesMeters.map((r) {
                                  final selected = _rangeMeters == r;
                                  final label = r >= 1000
                                      ? '${(r / 1000).round()} km'
                                      : '${r.round()} m';
                                  return Padding(
                                    padding: const EdgeInsets.only(right: 6),
                                    child: ChoiceChip(
                                      label: Text(label),
                                      selected: selected,
                                      onSelected: (_) =>
                                          setState(() => _rangeMeters = r),
                                    ),
                                  );
                                }).toList(),
                              ),
                            ),
                          ),
                          IconButton.filledTonal(
                            tooltip: _headingUp
                                ? 'Compass Heading-Up (tap for North-Up)'
                                : 'North-Up (tap for Compass Heading-Up)',
                            onPressed: () =>
                                setState(() => _headingUp = !_headingUp),
                            icon: Icon(
                              _headingUp
                                  ? Icons.explore
                                  : Icons.navigation_outlined,
                            ),
                          ),
                          if (ctrl.breadcrumbs.isNotEmpty) ...[
                            const SizedBox(width: 6),
                            TextButton.icon(
                              onPressed: ctrl.clearBreadcrumbs,
                              icon: const Icon(Icons.delete_sweep, size: 18),
                              label: const Text('Clear Trail'),
                            ),
                          ],
                        ],
                      ),
                    ),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.all(10),
                        child: AnimatedBuilder(
                          animation: _pulseCtrl,
                          builder: (context, _) {
                            return CustomPaint(
                              painter: _TacticalRadarPainter(
                                centerLat: centerLat,
                                centerLng: centerLng,
                                hasOwnFix: ownGps != null,
                                compassHeading: _headingUp ? _compassHeading : 0.0,
                                deviceHeading: _compassHeading,
                                rangeMeters: _rangeMeters,
                                pins: painterPins,
                                breadcrumbs: ctrl.breadcrumbs,
                                selectedUsername: _selectedPeerUsername,
                                pulseValue: _pulseCtrl.value,
                              ),
                              child: const SizedBox.expand(),
                            );
                          },
                        ),
                      ),
                    ),
                  ],
                );

                final infoPanel = _buildRadarRoster(
                  context,
                  ctrl,
                  ownGps,
                  pins,
                );

                if (isWide) {
                  return Row(
                    children: [
                      Expanded(flex: 3, child: radarSection),
                      const VerticalDivider(width: 1),
                      SizedBox(width: 320, child: infoPanel),
                    ],
                  );
                }

                return Column(
                  children: [
                    Expanded(flex: 3, child: radarSection),
                    const Divider(height: 1),
                    Expanded(flex: 2, child: infoPanel),
                  ],
                );
              },
            ),
          ),
        ],
      ],
    );

    if (!widget.embedded && widget.focusLat != null && widget.focusLng != null) {
      return Scaffold(
        appBar: AppBar(
          title: Text(
            widget.focusLabel?.isNotEmpty == true
                ? 'Radar • ${widget.focusLabel}'
                : 'Offline Tactical Radar',
          ),
        ),
        body: SafeArea(child: bodyContent),
      );
    }

    return bodyContent;
  }

  Widget _buildQuickControlHeader(
    BuildContext context,
    AppController ctrl,
    UserMeshSettings settings,
    GpsFix? ownGps,
  ) {
    final theme = Theme.of(context);
    final gpsChipColor = !settings.offlineGpsEnabled
        ? theme.colorScheme.error
        : ownGps == null
            ? Colors.amber.shade800
            : ownGps.isRelayed
                ? Colors.blue
                : ownGps.isHighPrecision
                    ? Colors.green
                    : Colors.teal;
    final gpsLabel = !settings.offlineGpsEnabled
        ? 'GPS OFF (Battery Saver)'
        : ownGps == null
            ? 'GPS Searching...'
            : ownGps.isRelayed
                ? 'Relayed @${ownGps.relayedFromPeer} (±${ownGps.accuracy.round()}m)'
                : 'GPS ±${ownGps.accuracy.round()}m';

    return Card(
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 6),
      child: Column(
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => setState(() => _controlsExpanded = !_controlsExpanded),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Row(
                children: [
                  Icon(Icons.tune, size: 18, color: theme.colorScheme.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: gpsChipColor.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(
                              color: gpsChipColor.withValues(alpha: 0.45),
                            ),
                          ),
                          child: Text(
                            gpsLabel,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: gpsChipColor,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        Text(
                          Platform.isAndroid
                              ? 'Hdg ${_compassHeading.round()}° ${OfflineLocationHelper.cardinalDirectionBilingual(_compassHeading)}'
                              : 'North-Up Tactical Dial',
                          style: theme.textTheme.labelSmall,
                        ),
                        if (ctrl.breadcrumbs.isNotEmpty)
                          Text(
                            'Trail: ${ctrl.breadcrumbs.length} pts',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: Colors.cyan.shade700,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        if (!Platform.isAndroid && ctrl.relayedPhoneGps != null)
                          TextButton.icon(
                            style: TextButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 2,
                              ),
                            ),
                            onPressed: () {
                              ctrl.recalibrateDesktopAnchor();
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text(
                                    'Desktop GPS anchor unlocked — waiting for next phone GPS beacon...',
                                  ),
                                ),
                              );
                            },
                            icon: Icon(
                              ctrl.meshEngine.isDesktopAnchorLocked
                                  ? Icons.lock_outline
                                  : Icons.my_location,
                              size: 14,
                            ),
                            label: Text(
                              ctrl.meshEngine.isDesktopAnchorLocked
                                  ? 'Re-calibrate Anchor'
                                  : 'Locking Anchor...',
                              style: theme.textTheme.labelSmall?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  Icon(
                    _controlsExpanded
                        ? Icons.keyboard_arrow_up
                        : Icons.keyboard_arrow_down,
                  ),
                ],
              ),
            ),
          ),
          if (_controlsExpanded) ...[
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Column(
                children: [
                  SwitchListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Offline GPS & Location Sharing'),
                    subtitle: Text(
                      settings.offlineGpsEnabled
                          ? 'Polling GPS hardware & syncing with paired PC'
                          : 'GPS hardware polling completely stopped',
                    ),
                    value: settings.offlineGpsEnabled,
                    onChanged: (v) => ctrl.updateSettings(
                      settings.copyWith(offlineGpsEnabled: v),
                    ),
                  ),
                  SwitchListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Tactical Radar & Live Beacon'),
                    value: settings.tacticalRadarEnabled,
                    onChanged: (v) => ctrl.updateSettings(
                      settings.copyWith(tacticalRadarEnabled: v),
                    ),
                  ),
                  SwitchListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Breadcrumb Path Tracker (10s)'),
                    subtitle: Text(
                      settings.offlineGpsEnabled
                          ? 'Records walking trail for offline retracing'
                          : 'Turn Offline GPS ON to record trail points',
                    ),
                    value: settings.breadcrumbTrackerEnabled,
                    onChanged: (v) => ctrl.updateSettings(
                      settings.copyWith(
                        breadcrumbTrackerEnabled: v,
                        offlineGpsEnabled: v ? true : settings.offlineGpsEnabled,
                      ),
                    ),
                  ),
                  SwitchListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: const Text('SOS Distress Beacon & Receiver Alarm'),
                    value: settings.sosBeaconEnabled,
                    onChanged: (v) => ctrl.updateSettings(
                      settings.copyWith(sosBeaconEnabled: v),
                    ),
                  ),
                  if (settings.sosBeaconEnabled) ...[
                    const SizedBox(height: 6),
                    _PublicDisasterSosButton(
                      isSelfSosActive: ctrl.isSelfSosActive,
                      isPublicActive: ctrl.isSelfSosActive &&
                          ctrl.meshEngine.activeSelfSosScope ==
                              SosScope.publicAll,
                      onTriggerPublicSos: () =>
                          ctrl.triggerSos(scope: SosScope.publicAll),
                      onStopSos: ctrl.stopSos,
                    ),
                    const SizedBox(height: 4),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  List<RadarPeerPin> _prioritizeCanvasPins(
    List<RadarPeerPin> allPins,
    double? centerLat,
    double? centerLng,
  ) {
    if (allPins.length <= _maxCanvasPins) return allPins;
    final sorted = List<RadarPeerPin>.from(allPins);
    sorted.sort((a, b) {
      int score(RadarPeerPin p) {
        if (p.username == '_focused_target') return 4;
        if (p.isSos) return 3;
        if (p.username == _selectedPeerUsername) return 2;
        return 1;
      }
      final sCmp = score(b).compareTo(score(a));
      if (sCmp != 0) return sCmp;
      if (centerLat != null && centerLng != null) {
        final dA = OfflineLocationHelper.distanceMeters(
          centerLat,
          centerLng,
          a.lat,
          a.lng,
        );
        final dB = OfflineLocationHelper.distanceMeters(
          centerLat,
          centerLng,
          b.lat,
          b.lng,
        );
        final dCmp = dA.compareTo(dB);
        if (dCmp != 0) return dCmp;
      }
      return b.lastSeenMs.compareTo(a.lastSeenMs);
    });
    return sorted.take(_maxCanvasPins).toList();
  }

  Widget _buildRadarRoster(
    BuildContext context,
    AppController ctrl,
    GpsFix? ownGps,
    List<RadarPeerPin> pins,
  ) {
    final theme = Theme.of(context);
    if (pins.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Text(
            ownGps == null
                ? 'Waiting for GPS fix or nearby peer GPS beacons.\nTeammate pins & chat locations appear automatically here.'
                : 'No peer coordinates plotted yet.\nWhen teammates have Tactical Radar ON or share a GPS pin, they appear on your radar.',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      );
    }

    final q = _rosterQuery.trim().toLowerCase();
    final filtered = q.isEmpty
        ? pins
        : pins
            .where(
              (p) =>
                  p.displayName.toLowerCase().contains(q) ||
                  p.username.toLowerCase().contains(q) ||
                  p.shortTag.toLowerCase().contains(q) ||
                  '#${p.shortTag.toLowerCase()}'.contains(q),
            )
            .toList();

    return Column(
      children: [
        if (pins.length > 8 || q.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 2),
            child: TextField(
              controller: _rosterSearchCtrl,
              onChanged: (v) => setState(() => _rosterQuery = v),
              decoration: InputDecoration(
                hintText: 'Filter ${pins.length} radar nodes (name, #tag)...',
                isDense: true,
                prefixIcon: const Icon(Icons.search, size: 18),
                suffixIcon: _rosterQuery.isNotEmpty
                    ? IconButton(
                        tooltip: 'Clear filter',
                        icon: const Icon(Icons.close, size: 16),
                        onPressed: () {
                          _rosterSearchCtrl.clear();
                          setState(() => _rosterQuery = '');
                        },
                      )
                    : null,
              ),
            ),
          ),
        if (pins.length > _maxCanvasPins)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 2),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'Radar scope showing top $_maxCanvasPins priority/nearest nodes out of ${pins.length}.',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
        Expanded(
          child: filtered.isEmpty
              ? Center(
                  child: Text(
                    'No radar nodes match "$q".',
                    style: theme.textTheme.bodySmall,
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.all(10),
                  itemCount: filtered.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 6),
                  itemBuilder: (context, index) {
                    final pin = filtered[index];
                    final isSelected = _selectedPeerUsername == pin.username;
                    final isFocusMarker = pin.username == '_focused_target';
                    String distText = '--';
                    String bearingText = '';
                    if (ownGps != null &&
                        OfflineLocationHelper.isValidCoordinate(
                            ownGps.lat, ownGps.lng) &&
                        OfflineLocationHelper.isValidCoordinate(
                            pin.lat, pin.lng)) {
                      final dist =
                          OfflineLocationHelper.stabilizedDisplayDistanceMeters(
                        ownGps.lat,
                        ownGps.lng,
                        pin.lat,
                        pin.lng,
                      );
                      final deg = OfflineLocationHelper.initialBearingDegrees(
                        ownGps.lat,
                        ownGps.lng,
                        pin.lat,
                        pin.lng,
                      );
                      distText = OfflineLocationHelper.formatDistance(dist);
                      bearingText =
                          '${deg.round()}° ${OfflineLocationHelper.cardinalDirectionBilingual(deg)}';
                    }

                    return Card(
                      color: pin.isSos
                          ? theme.colorScheme.errorContainer
                          : isSelected
                              ? theme.colorScheme.primaryContainer
                                  .withValues(alpha: 0.5)
                              : null,
                      child: ListTile(
                        dense: true,
                        onTap: () => setState(() {
                          _selectedPeerUsername =
                              isSelected ? null : pin.username;
                        }),
                        leading: CircleAvatar(
                          backgroundColor: pin.isSos
                              ? theme.colorScheme.error
                              : isFocusMarker
                                  ? Colors.amber.shade700
                                  : theme.colorScheme.primary,
                          foregroundColor: Colors.white,
                          child: Icon(
                            pin.isSos
                                ? Icons.sos
                                : isFocusMarker
                                    ? Icons.flag
                                    : Icons.person_pin_circle,
                            size: 20,
                          ),
                        ),
                        title: isFocusMarker
                            ? Text(
                                pin.displayName,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                ),
                              )
                            : PeerIdentityTitle(
                                displayName: pin.isSos
                                    ? 'SOS • ${pin.displayName}'
                                    : pin.displayName,
                                shortTag: pin.shortTag,
                                isVerified: ctrl.isVerifiedPeer(pin.username),
                                compactBadge: true,
                                style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  color: pin.isSos
                                      ? theme.colorScheme.onErrorContainer
                                      : null,
                                ),
                              ),
                        subtitle: Text(
                          '$distText${bearingText.isNotEmpty ? " • $bearingText" : ""}'
                          ' • ${OfflineLocationHelper.formatAge(pin.lastSeenMs)}'
                          '${pin.batteryPercent != null ? " • 🔋${pin.batteryPercent}%" : ""}'
                          '${pin.hopCount > 1 ? " • ${pin.hopCount} hops" : ""}',
                        ),
                        trailing: IconButton(
                          tooltip: 'Open Coordinates',
                          icon: const Icon(Icons.navigation_outlined, size: 18),
                          onPressed: () => PlatformBridge.openMapLocation(
                            lat: pin.lat,
                            lng: pin.lng,
                            label: pin.displayName,
                          ),
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

class _TacticalRadarPainter extends CustomPainter {
  final double? centerLat;
  final double? centerLng;
  final bool hasOwnFix;
  final double compassHeading;
  final double deviceHeading;
  final double rangeMeters;
  final List<RadarPeerPin> pins;
  final List<BreadcrumbPoint> breadcrumbs;
  final String? selectedUsername;
  final double pulseValue;

  _TacticalRadarPainter({
    required this.centerLat,
    required this.centerLng,
    required this.hasOwnFix,
    required this.compassHeading,
    required this.deviceHeading,
    required this.rangeMeters,
    required this.pins,
    required this.breadcrumbs,
    required this.selectedUsername,
    required this.pulseValue,
  });

  Offset? _projectLatLng(
    double lat,
    double lng,
    Offset center,
    double radius, {
    bool clampToEdge = false,
  }) {
    if (centerLat == null || centerLng == null) return null;
    final dist = OfflineLocationHelper.stabilizedDisplayDistanceMeters(
      centerLat!,
      centerLng!,
      lat,
      lng,
    );
    final bearingDeg = OfflineLocationHelper.initialBearingDegrees(
      centerLat!,
      centerLng!,
      lat,
      lng,
    );
    final relAngleRad = ((bearingDeg - compassHeading) - 90.0) * math.pi / 180.0;
    var r = (dist / rangeMeters) * radius;
    if (clampToEdge && r > radius - 12) {
      r = radius - 12;
    }
    return Offset(
      center.dx + r * math.cos(relAngleRad),
      center.dy + r * math.sin(relAngleRad),
    );
  }

  @override
  void paint(Canvas canvas, Size size) {
    final side = math.min(size.width, size.height);
    final radius = (side / 2) - 18;
    if (radius <= 20) return;
    final center = Offset(size.width / 2, size.height / 2);

    // Dark tactical circular background
    final bgPaint = Paint()
      ..shader = RadialGradient(
        colors: [
          const Color(0xFF0A2422),
          const Color(0xFF051316),
          const Color(0xFF02090B),
        ],
      ).createShader(Rect.fromCircle(center: center, radius: radius));
    canvas.drawCircle(center, radius, bgPaint);

    // Radar sweep cone
    final sweepAngle = (pulseValue * 2 * math.pi) - (math.pi / 2);
    final sweepPaint = Paint()
      ..shader = SweepGradient(
        startAngle: 0,
        endAngle: math.pi / 3,
        colors: [
          const Color(0x0018E299),
          const Color(0x3818E299),
        ],
        transform: GradientRotation(sweepAngle),
      ).createShader(Rect.fromCircle(center: center, radius: radius));
    canvas.drawCircle(center, radius, sweepPaint);

    final ringPaint = Paint()
      ..color = const Color(0xFF28D7A0).withValues(alpha: 0.25)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;

    // 4 concentric rings
    for (var i = 1; i <= 4; i++) {
      final rr = radius * (i / 4);
      canvas.drawCircle(center, rr, ringPaint);
      final ringDist = rangeMeters * (i / 4);
      final ringLabel = ringDist >= 1000
          ? '${(ringDist / 1000).toStringAsFixed(ringDist % 1000 == 0 ? 0 : 1)}km'
          : '${ringDist.round()}m';
      _drawText(
        canvas,
        ringLabel,
        Offset(center.dx + 4, center.dy - rr + 2),
        color: const Color(0xFF7BE8C4).withValues(alpha: 0.72),
        fontSize: 10,
      );
    }

    // Crosshairs
    canvas.drawLine(
      Offset(center.dx - radius, center.dy),
      Offset(center.dx + radius, center.dy),
      ringPaint,
    );
    canvas.drawLine(
      Offset(center.dx, center.dy - radius),
      Offset(center.dx, center.dy + radius),
      ringPaint,
    );

    // Outer border
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..color = const Color(0xFF28D7A0).withValues(alpha: 0.6)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6,
    );

    // Rotating cardinal bearings N / E / S / W
    const cardinals = [('N', 0.0), ('E', 90.0), ('S', 180.0), ('W', 270.0)];
    for (final (lbl, deg) in cardinals) {
      final rad = ((deg - compassHeading) - 90.0) * math.pi / 180.0;
      final pt = Offset(
        center.dx + (radius + 11) * math.cos(rad),
        center.dy + (radius + 11) * math.sin(rad),
      );
      _drawText(
        canvas,
        lbl,
        Offset(pt.dx - 5, pt.dy - 6),
        color: lbl == 'N' ? Colors.redAccent : const Color(0xFF9DF2D6),
        fontSize: 11.5,
        bold: true,
      );
    }

    // Breadcrumb trail polyline with Start / End directional arrow markers
    canvas.save();
    canvas.clipPath(
      Path()..addOval(Rect.fromCircle(center: center, radius: radius)),
    );
    if (breadcrumbs.isNotEmpty && centerLat != null && centerLng != null) {
      final path = Path();
      final pts = <Offset>[];
      for (final b in breadcrumbs) {
        final pt = _projectLatLng(b.lat, b.lng, center, radius);
        if (pt != null) {
          pts.add(pt);
          if (pts.length == 1) {
            path.moveTo(pt.dx, pt.dy);
          } else {
            path.lineTo(pt.dx, pt.dy);
          }
        }
      }
      if (pts.length >= 2) {
        canvas.drawPath(
          path,
          Paint()
            ..color = Colors.cyanAccent.withValues(alpha: 0.88)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.8
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round,
        );
        final dotPaint = Paint()..color = Colors.cyanAccent;
        for (var i = 1; i < pts.length - 1; i++) {
          canvas.drawCircle(pts[i], 2.2, dotPaint);
        }
        // Directional chevrons along trail segments
        final arrowStroke = Paint()
          ..color = Colors.white.withValues(alpha: 0.92)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6
          ..strokeCap = StrokeCap.round;
        var distSinceArrow = 0.0;
        for (var i = 1; i < pts.length; i++) {
          final a = pts[i - 1];
          final b = pts[i];
          final segLen = (b - a).distance;
          distSinceArrow += segLen;
          if (segLen >= 10 && (distSinceArrow >= 30 || i == pts.length - 1)) {
            distSinceArrow = 0.0;
            final mid = Offset((a.dx + b.dx) / 2, (a.dy + b.dy) / 2);
            final ang = math.atan2(b.dy - a.dy, b.dx - a.dx);
            final wing1 = Offset(
              mid.dx - 5.5 * math.cos(ang - 0.55),
              mid.dy - 5.5 * math.sin(ang - 0.55),
            );
            final wing2 = Offset(
              mid.dx - 5.5 * math.cos(ang + 0.55),
              mid.dy - 5.5 * math.sin(ang + 0.55),
            );
            canvas.drawLine(wing1, mid, arrowStroke);
            canvas.drawLine(wing2, mid, arrowStroke);
          }
        }
      }

      if (pts.isNotEmpty) {
        final startPt = pts.first;
        canvas.drawCircle(startPt, 5.0, Paint()..color = const Color(0xFF28E070));
        canvas.drawCircle(
          startPt,
          5.0,
          Paint()
            ..color = Colors.white
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.4,
        );
        _drawText(
          canvas,
          'START',
          Offset(startPt.dx + 6, startPt.dy - 6),
          color: const Color(0xFF7BFFB0),
          fontSize: 9.0,
          bold: true,
        );
      }

      if (pts.length >= 2) {
        final prevPt = pts[pts.length - 2];
        final endPt = pts.last;
        final headingRad = math.atan2(endPt.dy - prevPt.dy, endPt.dx - prevPt.dx);
        final endArrow = Path()
          ..moveTo(
            endPt.dx + 7.0 * math.cos(headingRad),
            endPt.dy + 7.0 * math.sin(headingRad),
          )
          ..lineTo(
            endPt.dx + 5.5 * math.cos(headingRad + 2.35),
            endPt.dy + 5.5 * math.sin(headingRad + 2.35),
          )
          ..lineTo(
            endPt.dx + 5.5 * math.cos(headingRad - 2.35),
            endPt.dy + 5.5 * math.sin(headingRad - 2.35),
          )
          ..close();
        canvas.drawPath(endArrow, Paint()..color = Colors.cyanAccent);
        canvas.drawPath(
          endArrow,
          Paint()
            ..color = Colors.white
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.0,
        );
      }
    }
    canvas.restore();

    // Teammate & SOS pins
    for (final pin in pins) {
      final pt = _projectLatLng(
        pin.lat,
        pin.lng,
        center,
        radius,
        clampToEdge: true,
      );
      if (pt == null) continue;

      final isSelected = selectedUsername == pin.username;
      final isFocused = pin.username == '_focused_target';
      final color = pin.isSos
          ? Colors.redAccent
          : isFocused
              ? Colors.amberAccent
              : const Color(0xFF39FF88);

      if (pin.isSos || isSelected) {
        final ringR = 10.0 + pulseValue * 14.0;
        canvas.drawCircle(
          pt,
          ringR,
          Paint()
            ..color = color.withValues(alpha: (1.0 - pulseValue) * 0.7)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.2,
        );
      }

      canvas.drawCircle(pt, isSelected ? 7.5 : 6.0, Paint()..color = color);
      canvas.drawCircle(
        pt,
        isSelected ? 7.5 : 6.0,
        Paint()
          ..color = Colors.white
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5,
      );

      final dist = centerLat != null && centerLng != null
          ? OfflineLocationHelper.formatDistance(
              OfflineLocationHelper.stabilizedDisplayDistanceMeters(
                centerLat!,
                centerLng!,
                pin.lat,
                pin.lng,
              ),
            )
          : '';
      final shortTagLabel =
          pin.username == '_focused_target' ? '' : ' #${pin.shortTag}';
      final tag = pin.isSos
          ? 'SOS ${pin.displayName}$shortTagLabel ($dist)'
          : '${pin.displayName}$shortTagLabel${dist.isNotEmpty ? " ($dist)" : ""}';
      _drawText(
        canvas,
        tag,
        Offset(pt.dx + 9, pt.dy - 7),
        color: Colors.white,
        fontSize: 10.5,
        bold: pin.isSos || isSelected,
      );
    }

    // Center self chevron
    final selfAngleRad = ((deviceHeading - compassHeading) - 90.0) * math.pi / 180.0;
    final triPath = Path();
    const triSize = 10.0;
    triPath.moveTo(
      center.dx + triSize * math.cos(selfAngleRad),
      center.dy + triSize * math.sin(selfAngleRad),
    );
    triPath.lineTo(
      center.dx + (triSize * 0.75) * math.cos(selfAngleRad + 2.35),
      center.dy + (triSize * 0.75) * math.sin(selfAngleRad + 2.35),
    );
    triPath.lineTo(
      center.dx + (triSize * 0.75) * math.cos(selfAngleRad - 2.35),
      center.dy + (triSize * 0.75) * math.sin(selfAngleRad - 2.35),
    );
    triPath.close();

    canvas.drawPath(
      triPath,
      Paint()..color = hasOwnFix ? const Color(0xFF00F0B5) : Colors.amber,
    );
  }

  void _drawText(
    Canvas canvas,
    String text,
    Offset offset, {
    required Color color,
    double fontSize = 10,
    bool bold = false,
  }) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: color,
          fontSize: fontSize,
          fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
          shadows: const [Shadow(color: Colors.black, blurRadius: 3)],
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, offset);
  }

  @override
  bool shouldRepaint(covariant _TacticalRadarPainter oldDelegate) => true;
}

class _PublicDisasterSosButton extends StatefulWidget {
  final bool isSelfSosActive;
  final bool isPublicActive;
  final Future<void> Function() onTriggerPublicSos;
  final Future<void> Function() onStopSos;

  const _PublicDisasterSosButton({
    required this.isSelfSosActive,
    required this.isPublicActive,
    required this.onTriggerPublicSos,
    required this.onStopSos,
  });

  @override
  State<_PublicDisasterSosButton> createState() =>
      _PublicDisasterSosButtonState();
}

class _PublicDisasterSosButtonState extends State<_PublicDisasterSosButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _holdCtrl;
  bool _holding = false;
  bool _fired = false;

  @override
  void initState() {
    super.initState();
    _holdCtrl = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 3),
    )..addStatusListener((status) {
        if (status == AnimationStatus.completed && !_fired) {
          _fired = true;
          _holding = false;
          widget.onTriggerPublicSos();
          if (mounted) setState(() {});
        }
      });
  }

  @override
  void dispose() {
    _holdCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.isPublicActive) {
      return SizedBox(
        width: double.infinity,
        child: FilledButton.icon(
          style: FilledButton.styleFrom(
            backgroundColor: Colors.red.shade900,
            foregroundColor: Colors.white,
          ),
          onPressed: widget.onStopSos,
          icon: const Icon(Icons.stop_circle_outlined),
          label: const Text('Stop Public Disaster SOS Broadcast'),
        ),
      );
    }

    return GestureDetector(
      onLongPressStart: (_) {
        _fired = false;
        setState(() => _holding = true);
        _holdCtrl.forward(from: 0);
      },
      onLongPressEnd: (_) {
        if (!_fired) {
          _holdCtrl.reset();
          setState(() => _holding = false);
        }
      },
      onLongPressCancel: () {
        _holdCtrl.reset();
        setState(() => _holding = false);
      },
      child: AnimatedBuilder(
        animation: _holdCtrl,
        builder: (context, _) {
          return Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: _holding
                  ? Colors.red.shade800
                  : Colors.red.shade700.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: Colors.red.shade700.withValues(alpha: 0.65),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.campaign_rounded,
                      size: 18,
                      color: _holding ? Colors.white : Colors.red.shade700,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _holding
                            ? 'Hold to Broadcast Public Disaster SOS...'
                            : 'Hold 3s: Public Disaster SOS (Alert Everyone Nearby)',
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 12.5,
                          color: _holding ? Colors.white : Colors.red.shade800,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  'Unlike the floating SOS button (Friends-Only), this alerts every nearby MeshChat device & rescue cluster.',
                  style: TextStyle(
                    fontSize: 11,
                    color: _holding
                        ? Colors.white70
                        : Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
                if (_holding) ...[
                  const SizedBox(height: 6),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: _holdCtrl.value,
                      backgroundColor: Colors.white24,
                      valueColor:
                          const AlwaysStoppedAnimation<Color>(Colors.amber),
                    ),
                  ),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}

