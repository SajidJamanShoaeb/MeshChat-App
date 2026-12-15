import 'package:flutter/material.dart';

import '../../network/platform_bridge.dart';
import '../../services/permission_service.dart';
import '../../state/app_controller.dart';

/// Automatic one-tap permission & Always-On Silent Relay onboarding modal
/// shown on first launch on Android so users get Bluetooth, Nearby Wi-Fi,
/// Location, Notifications, and Battery Optimization configured seamlessly
/// without visiting Settings.
class SilentRelayOnboardingDialog extends StatefulWidget {
  final AppController controller;
  const SilentRelayOnboardingDialog({
    super.key,
    required this.controller,
  });

  @override
  State<SilentRelayOnboardingDialog> createState() =>
      _SilentRelayOnboardingDialogState();
}

class _SilentRelayOnboardingDialogState
    extends State<SilentRelayOnboardingDialog> with WidgetsBindingObserver {
  bool _activating = false;
  bool _autoStarted = false;
  Map<String, bool> _permSnap = const {};
  bool _batteryExempt = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadStatus();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_autoStarted) {
        _autoStarted = true;
        _onAllowPressed();
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refreshAndCloseIfComplete();
    }
  }

  Future<void> _loadStatus() async {
    final snap = await PermissionService.getSilentRelayPermissionSnapshot();
    final battery = await PlatformBridge.isIgnoringBatteryOptimizations();
    if (!mounted) return;
    setState(() {
      _permSnap = snap;
      _batteryExempt = battery;
    });
  }

  Future<void> _refreshAndCloseIfComplete() async {
    await _loadStatus();
    if (!mounted || _activating) return;
    final allReady = (_permSnap['bluetooth'] ?? false) &&
        (_permSnap['nearbyWifi'] ?? false) &&
        (_permSnap['location'] ?? false) &&
        (_permSnap['notifications'] ?? false) &&
        _batteryExempt;
    if (allReady && mounted) {
      Navigator.of(context).pop();
    }
  }

  Future<void> _onAllowPressed() async {
    if (_activating) return;
    setState(() => _activating = true);
    try {
      await widget.controller.activateSilentRelayFromFirstLaunch();
      await Future.delayed(const Duration(milliseconds: 500));
      await _loadStatus();
    } finally {
      if (mounted) {
        setState(() => _activating = false);
        Navigator.of(context).pop();
      }
    }
  }

  Future<void> _onLaterPressed() async {
    if (_activating) return;
    await widget.controller.dismissFirstLaunchRelayPrompt();
    if (mounted) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PopScope(
      canPop: false,
      child: AlertDialog(
        icon: CircleAvatar(
          radius: 26,
          backgroundColor: theme.colorScheme.primaryContainer,
          child: Icon(
            Icons.bolt,
            size: 28,
            color: theme.colorScheme.onPrimaryContainer,
          ),
        ),
        title: const Text(
          'Activate Always-On Silent Relay',
          textAlign: TextAlign.center,
        ),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 400),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'MeshChat starts in Low Battery Mode (<2–4%/day) with Hardware BLE Wakeup, Data-Mule Relay & Internet SOS Bridge already enabled.',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 14),
                _PermRow(
                  icon: Icons.bluetooth,
                  title: 'Bluetooth',
                  subtitle: 'BLE peer discovery & Hardware Wakeup',
                  granted: _permSnap['bluetooth'] ?? false,
                ),
                _PermRow(
                  icon: Icons.wifi_tethering,
                  title: 'Nearby Wi-Fi Devices',
                  subtitle: 'Direct LAN, Hotspot & Wi-Fi Direct mesh',
                  granted: _permSnap['nearbyWifi'] ?? false,
                ),
                _PermRow(
                  icon: Icons.location_on_outlined,
                  title: 'Location / GPS',
                  subtitle: 'Android Wi-Fi/BLE scans & SOS coordinates',
                  granted: _permSnap['location'] ?? false,
                ),
                _PermRow(
                  icon: Icons.notifications_active_outlined,
                  title: 'Notifications',
                  subtitle: 'Instant message, voice call & SOS alerts',
                  granted: _permSnap['notifications'] ?? false,
                ),
                _PermRow(
                  icon: Icons.battery_saver,
                  title: 'Ignore Battery Optimization',
                  subtitle: 'Keeps Silent Relay reliable in background',
                  granted: _batteryExempt,
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: _activating ? null : _onLaterPressed,
            child: const Text('Not Now'),
          ),
          FilledButton.icon(
            onPressed: _activating ? null : _onAllowPressed,
            icon: _activating
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.check_circle_outline),
            label: Text(_activating ? 'Activating...' : 'Allow'),
          ),
        ],
      ),
    );
  }
}

class _PermRow extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final bool granted;

  const _PermRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.granted,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          Icon(
            icon,
            size: 20,
            color: granted ? Colors.green.shade600 : theme.colorScheme.primary,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  subtitle,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                    fontSize: 11.5,
                  ),
                ),
              ],
            ),
          ),
          Icon(
            granted ? Icons.check_circle : Icons.radio_button_unchecked,
            size: 18,
            color: granted
                ? Colors.green.shade600
                : theme.colorScheme.outlineVariant,
          ),
        ],
      ),
    );
  }
}
