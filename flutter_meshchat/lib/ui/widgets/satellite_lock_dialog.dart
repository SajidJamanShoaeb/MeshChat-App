import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';

import '../../core/location/offline_location_helper.dart';
import '../../models/mesh_models.dart';
import '../../network/platform_bridge.dart';
import '../../state/app_controller.dart';

class LocationPickResult {
  final double lat;
  final double lng;
  final double accuracy;
  final String label;

  const LocationPickResult({
    required this.lat,
    required this.lng,
    this.accuracy = 0.0,
    required this.label,
  });
}

Future<LocationPickResult?> showSatelliteLockShareDialog(
  BuildContext context,
  AppController controller, {
  bool startManual = false,
}) async {
  if (startManual) {
    return showManualLocationEntryDialog(context);
  }
  if (!Platform.isAndroid) {
    return _showDesktopOrManualLocationDialog(context, controller);
  }
  final result = await showDialog<Object?>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => _AndroidSatelliteLockDialog(controller: controller),
  );
  if (result is LocationPickResult) {
    return result;
  }
  if (result == 'manual' && context.mounted) {
    return showManualLocationEntryDialog(context);
  }
  return null;
}

class _AndroidSatelliteLockDialog extends StatefulWidget {
  final AppController controller;
  const _AndroidSatelliteLockDialog({required this.controller});

  @override
  State<_AndroidSatelliteLockDialog> createState() =>
      _AndroidSatelliteLockDialogState();
}

class _AndroidSatelliteLockDialogState
    extends State<_AndroidSatelliteLockDialog> {
  static const int _maxWaitSeconds = 90;

  final _labelCtrl = TextEditingController(text: 'Offline GPS Pin');
  StreamSubscription<GpsFix>? _sub;
  Timer? _timer;
  int _elapsedSeconds = 0;
  GpsFix? _bestFix;

  @override
  void initState() {
    super.initState();
    _bestFix = widget.controller.latestOwnGps;
    unawaited(_initGpsLock());
  }

  Future<void> _initGpsLock() async {
    await PlatformBridge.startGpsPolling();
    _sub = PlatformBridge.gpsLocationStream().listen((fix) {
      if (!mounted) return;
      setState(() {
        if (_bestFix == null ||
            fix.accuracy <= _bestFix!.accuracy ||
            fix.timestampMs - _bestFix!.timestampMs > 4000) {
          _bestFix = fix;
        }
      });
    });

    final immediate = await PlatformBridge.getCurrentGpsFix();
    if (mounted && immediate != null) {
      setState(() {
        _bestFix ??= immediate;
      });
    }

    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      if (_elapsedSeconds >= _maxWaitSeconds) {
        t.cancel();
        setState(() {});
        return;
      }
      setState(() => _elapsedSeconds++);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _sub?.cancel();
    _labelCtrl.dispose();
    super.dispose();
  }

  String _formatClock(int secs) {
    final m = (secs ~/ 60).toString().padLeft(2, '0');
    final s = (secs % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final fix = _bestFix;
    final acc = fix?.accuracy ?? 999.0;
    final hasFix = fix != null;
    final isHighPrecision = hasFix && acc <= 15.0;
    final isModerate = hasFix && acc > 15.0 && acc <= 40.0;
    final timedOut = _elapsedSeconds >= _maxWaitSeconds;

    final Color badgeColor = isHighPrecision
        ? Colors.green
        : isModerate
            ? Colors.amber.shade800
            : theme.colorScheme.primary;

    final String statusHeadline = isHighPrecision
        ? 'High-Precision Lock (±${acc.round()}m)'
        : hasFix
            ? 'Refining Lock (±${acc.round()}m)'
            : timedOut
                ? 'No GPS Lock Within 90s'
                : 'Acquiring GPS Satellites...';

    return AlertDialog(
      title: Row(
        children: [
          Icon(
            isHighPrecision ? Icons.gps_fixed : Icons.satellite_alt,
            color: badgeColor,
          ),
          const SizedBox(width: 10),
          const Expanded(child: Text('Offline Satellite Lock')),
        ],
      ),
      content: SizedBox(
        width: 360,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: badgeColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: badgeColor.withValues(alpha: 0.45)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            statusHeadline,
                            style: theme.textTheme.titleSmall?.copyWith(
                              color: badgeColor,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: theme.colorScheme.surface,
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Text(
                            '${_formatClock(_elapsedSeconds)} / 01:30',
                            style: theme.textTheme.labelSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    LinearProgressIndicator(
                      value: isHighPrecision
                          ? 1.0
                          : (_elapsedSeconds / _maxWaitSeconds).clamp(0.05, 1.0),
                      color: badgeColor,
                    ),
                    const SizedBox(height: 8),
                    if (fix != null) ...[
                      Text(
                        'Lat ${fix.lat.toStringAsFixed(6)}, Lng ${fix.lng.toStringAsFixed(6)}',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        'Accuracy: ±${fix.accuracy.toStringAsFixed(1)} m'
                        '${fix.altitude != 0 ? ' • Alt ${fix.altitude.round()} m' : ''}'
                        '${fix.satellites > 0 ? ' • ${fix.satellites}/${fix.visibleSatellites} sats' : ''}',
                        style: theme.textTheme.bodySmall,
                      ),
                    ] else
                      Text(
                        timedOut
                            ? 'Cold-start GNSS needed clear sky. You can enter coordinates manually or retry outdoors.'
                            : 'Listening directly to GNSS hardware (zero internet / A-GPS needed). Move near clear sky for <15m lock.',
                        style: theme.textTheme.bodySmall,
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _labelCtrl,
                decoration: const InputDecoration(
                  labelText: 'Pin Label',
                  prefixIcon: Icon(Icons.label_outline),
                  isDense: true,
                ),
              ),
              if (!isHighPrecision && !timedOut) ...[
                const SizedBox(height: 8),
                Text(
                  hasFix
                      ? 'Target precision: <15m. You can send immediately or keep waiting for sharper lock.'
                      : 'Waiting for first satellite fix...',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(null),
          child: const Text('Cancel'),
        ),
        if (!hasFix || timedOut)
          OutlinedButton(
            onPressed: () => Navigator.of(context).pop('manual'),
            child: const Text('Manual Coords'),
          ),
        if (hasFix)
          FilledButton.icon(
            style: isHighPrecision
                ? FilledButton.styleFrom(
                    backgroundColor: Colors.green.shade700,
                    foregroundColor: Colors.white,
                  )
                : null,
            onPressed: () {
              Navigator.of(context).pop(
                LocationPickResult(
                  lat: fix.lat,
                  lng: fix.lng,
                  accuracy: fix.accuracy,
                  label: _labelCtrl.text.trim().isEmpty
                      ? 'Offline GPS Pin'
                      : _labelCtrl.text.trim(),
                ),
              );
            },
            icon: Icon(isHighPrecision ? Icons.gps_fixed : Icons.send),
            label: Text(
              isHighPrecision ? 'Send High-Precision' : 'Send Immediately',
            ),
          ),
      ],
    );
  }
}

Future<LocationPickResult?> _showDesktopOrManualLocationDialog(
  BuildContext context,
  AppController controller,
) async {
  final relayed = controller.relayedPhoneGps;
  if (relayed != null) {
    final labelCtrl = TextEditingController(
      text: 'Relayed via @${relayed.relayedFromPeer ?? "phone"}',
    );
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.phonelink_ring_outlined),
            SizedBox(width: 8),
            Expanded(child: Text('Relayed via Phone GPS')),
          ],
        ),
        content: SizedBox(
          width: 350,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Theme.of(ctx)
                      .colorScheme
                      .primaryContainer
                      .withValues(alpha: 0.55),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Relayed via Phone GPS (@${relayed.relayedFromPeer ?? "phone"})',
                      style: Theme.of(ctx).textTheme.labelLarge?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${relayed.lat.toStringAsFixed(6)}, ${relayed.lng.toStringAsFixed(6)}',
                      style: Theme.of(ctx).textTheme.bodyMedium,
                    ),
                    Text(
                      'Accuracy ±${relayed.accuracy.round()}m • Updated ${OfflineLocationHelper.formatAge(relayed.timestampMs)}',
                      style: Theme.of(ctx).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: labelCtrl,
                decoration: const InputDecoration(
                  labelText: 'Location Label',
                  isDense: true,
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop('cancel'),
            child: const Text('Cancel'),
          ),
          OutlinedButton(
            onPressed: () => Navigator.of(ctx).pop('manual'),
            child: const Text('Manual Coords'),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.of(ctx).pop('send_relayed'),
            icon: const Icon(Icons.send),
            label: const Text('Send Relayed Pin'),
          ),
        ],
      ),
    );
    final label = labelCtrl.text.trim().isEmpty
        ? 'Relayed via Phone GPS'
        : labelCtrl.text.trim();
    labelCtrl.dispose();
    if (choice == 'send_relayed') {
      return LocationPickResult(
        lat: relayed.lat,
        lng: relayed.lng,
        accuracy: relayed.accuracy,
        label: label,
      );
    }
    if (choice != 'manual') {
      return null;
    }
  }

  if (!context.mounted) return null;
  return showManualLocationEntryDialog(
    context,
    hasRelayedCandidate: relayed != null,
  );
}

Future<LocationPickResult?> showManualLocationEntryDialog(
  BuildContext context, {
  bool hasRelayedCandidate = false,
}) async {
  final latCtrl = TextEditingController();
  final lngCtrl = TextEditingController();
  final labelCtrl = TextEditingController(text: 'Basecamp Pin');
  final submitted = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Share Coordinates'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            !hasRelayedCandidate && !Platform.isAndroid
                ? 'No relayed Phone GPS fix received yet. Pair/connect your Android MeshChat phone to relay GPS automatically, or enter coordinates manually:'
                : 'Enter manual latitude & longitude coordinates:',
            style: const TextStyle(fontSize: 12.5),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: labelCtrl,
            decoration: const InputDecoration(labelText: 'Label'),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: latCtrl,
            keyboardType: const TextInputType.numberWithOptions(
              decimal: true,
              signed: true,
            ),
            decoration:
                const InputDecoration(labelText: 'Latitude (e.g. 23.8103)'),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: lngCtrl,
            keyboardType: const TextInputType.numberWithOptions(
              decimal: true,
              signed: true,
            ),
            decoration:
                const InputDecoration(labelText: 'Longitude (e.g. 90.4125)'),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop(true),
          child: const Text('Send'),
        ),
      ],
    ),
  );
  final lat = double.tryParse(latCtrl.text.trim());
  final lng = double.tryParse(lngCtrl.text.trim());
  final lbl = labelCtrl.text.trim();
  latCtrl.dispose();
  lngCtrl.dispose();
  labelCtrl.dispose();
  if (submitted == true && lat != null && lng != null) {
    return LocationPickResult(
      lat: lat,
      lng: lng,
      accuracy: 0.0,
      label: lbl.isEmpty ? 'Offline Pin' : lbl,
    );
  }
  return null;
}
