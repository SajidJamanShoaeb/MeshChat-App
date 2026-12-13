import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import '../../models/mesh_models.dart';
import '../../network/platform_bridge.dart';
import '../../services/app_lock_service.dart';
import '../../state/app_controller.dart';
import '../widgets/identity_badge.dart';
import '../widgets/user_avatar.dart';

class SettingsScreen extends StatefulWidget {
  final AppController controller;
  const SettingsScreen({super.key, required this.controller});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late final TextEditingController _nameCtrl;
  final _picker = ImagePicker();
  bool _biometricAvailable = false;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(
      text: widget.controller.account?.displayName ?? '',
    );
    _checkBiometrics();
  }

  Future<void> _checkBiometrics() async {
    final ok = await AppLockService.isBiometricAvailable();
    if (!mounted) return;
    setState(() => _biometricAvailable = ok);
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickAvatar() async {
    final picked = await _picker.pickImage(source: ImageSource.gallery);
    if (picked == null) return;
    await widget.controller.updateAvatarFromPath(picked.path);
  }

  Future<void> _showSetPinDialog() async {
    final pin1 = TextEditingController();
    final pin2 = TextEditingController();
    String? err;
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text(
            widget.controller.settings.hasAppPin
                ? 'Change 4-Digit App PIN'
                : 'Set 4-Digit App PIN',
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: pin1,
                keyboardType: TextInputType.number,
                obscureText: true,
                maxLength: 4,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: const InputDecoration(
                  labelText: 'New 4-Digit PIN',
                  prefixIcon: Icon(Icons.pin),
                ),
              ),
              TextField(
                controller: pin2,
                keyboardType: TextInputType.number,
                obscureText: true,
                maxLength: 4,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: const InputDecoration(
                  labelText: 'Confirm 4-Digit PIN',
                  prefixIcon: Icon(Icons.pin_outlined),
                ),
              ),
              if (err != null)
                Text(
                  err!,
                  style: TextStyle(color: Theme.of(ctx).colorScheme.error),
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () async {
                final a = pin1.text.trim();
                final b = pin2.text.trim();
                if (a.length != 4 || b.length != 4) {
                  setDialogState(() => err = 'Enter exactly 4 digits.');
                  return;
                }
                if (a != b) {
                  setDialogState(() => err = 'PINs do not match.');
                  return;
                }
                Navigator.of(ctx).pop();
                await widget.controller.setAppPin(a);
                if (!mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('4-digit App Lock PIN saved & enabled.'),
                  ),
                );
              },
              child: const Text('Save PIN'),
            ),
          ],
        ),
      ),
    );
    pin1.dispose();
    pin2.dispose();
  }

  Future<void> _showChangePasswordDialog() async {
    final currCtrl = TextEditingController();
    final newCtrl = TextEditingController();
    final confirmCtrl = TextEditingController();
    String? err;
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Change Account Password'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: currCtrl,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'Current Password',
                  prefixIcon: Icon(Icons.lock_outline),
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: newCtrl,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'New Password (4+ chars)',
                  prefixIcon: Icon(Icons.password),
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: confirmCtrl,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'Confirm New Password',
                  prefixIcon: Icon(Icons.password_outlined),
                ),
              ),
              if (err != null) ...[
                const SizedBox(height: 8),
                Text(
                  err!,
                  style: TextStyle(color: Theme.of(ctx).colorScheme.error),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () async {
                if (newCtrl.text != confirmCtrl.text) {
                  setDialogState(() => err = 'New passwords do not match.');
                  return;
                }
                final result = await widget.controller.updateAccountPassword(
                  currentPassword: currCtrl.text,
                  newPassword: newCtrl.text,
                );
                if (!ctx.mounted) return;
                if (result != null) {
                  setDialogState(() => err = result);
                  return;
                }
                Navigator.of(ctx).pop();
                if (!mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Offline account password updated.'),
                  ),
                );
              },
              child: const Text('Update Password'),
            ),
          ],
        ),
      ),
    );
    currCtrl.dispose();
    newCtrl.dispose();
    confirmCtrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = widget.controller;
    final settings = ctrl.settings;
    final account = ctrl.account;
    final theme = Theme.of(context);
    final hasAvatar = (account?.avatarBase64 ?? '').isNotEmpty;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 92),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Offline Profile (@${account?.username ?? ""})',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (account != null) ...[
                  const SizedBox(height: 4),
                  PeerIdentityTitle(
                    displayName: account.displayName,
                    shortTag: account.shortTag,
                    isVerified: true,
                    compactBadge: true,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
                const SizedBox(height: 14),
                Row(
                  children: [
                    UserAvatar(
                      displayName: account?.displayName ?? '?',
                      avatarBase64: account?.avatarBase64 ?? '',
                      radius: 30,
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          FilledButton.tonalIcon(
                            onPressed: _pickAvatar,
                            icon: const Icon(Icons.photo_camera_outlined),
                            label: Text(hasAvatar ? 'Change Photo' : 'Add Photo'),
                          ),
                          if (hasAvatar)
                            OutlinedButton.icon(
                              onPressed: ctrl.clearAvatar,
                              icon: const Icon(Icons.delete_outline),
                              label: const Text('Remove'),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _nameCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Broadcast Display Name',
                          isDense: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    FilledButton(
                      onPressed: () => ctrl.updateDisplayName(_nameCtrl.text),
                      child: const Text('Save'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.security,
                      color: theme.colorScheme.primary,
                      size: 20,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      'App Lock & Credentials',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Lock MeshChat on Launch & Resume'),
                  subtitle: Text(
                    settings.appLockEnabled
                        ? 'ON: Requires PIN, biometrics, or password on launch and after 45s in background.'
                        : 'OFF: Opens directly into your chats.',
                  ),
                  value: settings.appLockEnabled,
                  onChanged: (v) async {
                    if (v &&
                        !settings.hasAppPin &&
                        !settings.biometricLockEnabled) {
                      await _showSetPinDialog();
                      return;
                    }
                    await ctrl.updateSettings(
                      settings.copyWith(appLockEnabled: v),
                    );
                  },
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Fingerprint / Biometric Unlock'),
                  subtitle: Text(
                    _biometricAvailable
                        ? (settings.biometricLockEnabled
                            ? 'ON: Hardware fingerprint / face unlock armed.'
                            : 'OFF: Use 4-digit PIN or password only.')
                        : 'No OS biometric sensor available on this device.',
                  ),
                  value: settings.biometricLockEnabled && _biometricAvailable,
                  onChanged: !_biometricAvailable
                      ? null
                      : (v) async {
                          if (v) {
                            final verified =
                                await AppLockService.authenticateBiometric(
                              reason: 'Confirm biometrics to enable App Lock',
                            );
                            if (!verified) return;
                            await ctrl.updateSettings(
                              settings.copyWith(
                                biometricLockEnabled: true,
                                appLockEnabled: true,
                              ),
                            );
                          } else {
                            await ctrl.updateSettings(
                              settings.copyWith(biometricLockEnabled: false),
                            );
                          }
                        },
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.pin_outlined),
                  title: Text(
                    settings.hasAppPin
                        ? '4-Digit Security PIN (Set)'
                        : 'Set 4-Digit Security PIN',
                  ),
                  subtitle: Text(
                    settings.hasAppPin
                        ? 'Tap to change or remove your offline SHA-256 PIN.'
                        : 'Protect chats with an instant 4-digit PIN pad.',
                  ),
                  trailing: Wrap(
                    spacing: 4,
                    children: [
                      if (settings.hasAppPin)
                        TextButton(
                          onPressed: ctrl.clearAppPin,
                          child: const Text('Remove'),
                        ),
                      FilledButton.tonal(
                        onPressed: _showSetPinDialog,
                        child: Text(settings.hasAppPin ? 'Change' : 'Set PIN'),
                      ),
                    ],
                  ),
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.password_outlined),
                  title: Text('Account Password (@${account?.username ?? ""})'),
                  subtitle: const Text(
                    'Offline PBKDF2-SHA256 credential used for login & fallback unlock.',
                  ),
                  trailing: OutlinedButton(
                    onPressed: _showChangePasswordDialog,
                    child: const Text('Change'),
                  ),
                ),
                if (settings.hasAppPin || settings.biometricLockEnabled) ...[
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: ctrl.lockAppNow,
                    icon: const Icon(Icons.lock),
                    label: const Text('Lock App Now'),
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Meshtastic Wi-Fi Signal Extender',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 6),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Wi-Fi + BLE Mesh Radio'),
                  subtitle: Text(
                    settings.meshEnabled
                        ? 'ON: Discovering nearby peers and sending 3s heartbeats.'
                        : 'OFF: Disconnected from mesh and broadcast PEER_OFFLINE.',
                  ),
                  value: settings.meshEnabled,
                  onChanged: (v) => ctrl.updateSettings(
                    settings.copyWith(meshEnabled: v),
                  ),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Mesh Extender / Repeater Mode'),
                  subtitle: Text(
                    settings.meshExtenderEnabled
                        ? 'ON: Automatically relays encrypted multi-hop packets for nearby users.'
                        : 'OFF: Direct chats only — saves battery & CPU.',
                  ),
                  value: settings.meshExtenderEnabled,
                  onChanged: (v) => ctrl.updateSettings(
                    settings.copyWith(meshExtenderEnabled: v),
                  ),
                ),
                const SizedBox(height: 8),
                Text('Max HopCount TTL: ${settings.hopLimit} hops'),
                Slider(
                  min: 1,
                  max: 7,
                  divisions: 6,
                  label: '${settings.hopLimit} hops',
                  value: settings.hopLimit.toDouble(),
                  onChanged: (v) => ctrl.updateSettings(
                    settings.copyWith(hopLimit: v.round()),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.emergency_outlined,
                      color: theme.colorScheme.error,
                      size: 20,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      'Emergency & Radar Controls',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Offline GPS & Location Sharing'),
                  subtitle: Text(
                    settings.offlineGpsEnabled
                        ? 'ON: Hardware GNSS active and syncing cached coordinates to local mesh.'
                        : 'OFF: GPS hardware polling stopped completely to save battery.',
                  ),
                  value: settings.offlineGpsEnabled,
                  onChanged: (v) => ctrl.updateSettings(
                    settings.copyWith(
                      offlineGpsEnabled: v,
                      breadcrumbTrackerEnabled:
                          v ? settings.breadcrumbTrackerEnabled : false,
                    ),
                  ),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Tactical Radar & Live Beacon'),
                  subtitle: Text(
                    settings.tacticalRadarEnabled
                        ? 'ON: Live teammate pins, distance rings & compass heading active.'
                        : 'OFF: Tactical Radar display and live position beacon paused.',
                  ),
                  value: settings.tacticalRadarEnabled,
                  onChanged: (v) => ctrl.updateSettings(
                    settings.copyWith(tacticalRadarEnabled: v),
                  ),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Breadcrumb Path Tracker'),
                  subtitle: Text(
                    settings.breadcrumbTrackerEnabled
                        ? 'ON: Recording walking trail every 10 seconds (${ctrl.breadcrumbs.length} pts).'
                        : 'OFF: Walking breadcrumb trail paused.',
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
                  contentPadding: EdgeInsets.zero,
                  title: const Text('SOS Distress Beacon & Receiver Alarm'),
                  subtitle: Text(
                    settings.sosBeaconEnabled
                        ? 'ON: SOS trigger button visible and incoming SOS siren alarm armed.'
                        : 'OFF: SOS trigger hidden and incoming SOS alarm muted.',
                  ),
                  value: settings.sosBeaconEnabled,
                  onChanged: (v) => ctrl.updateSettings(
                    settings.copyWith(sosBeaconEnabled: v),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Background Running & OS Power Control',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 6),
                if (Platform.isAndroid) ...[
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Background Foreground Service'),
                    subtitle: const Text(
                      'When OFF, all Wi-Fi Direct/mDNS sockets and relay listeners stop when minimized.',
                    ),
                    value: settings.backgroundRunningEnabled,
                    onChanged: (v) => ctrl.updateSettings(
                      settings.copyWith(backgroundRunningEnabled: v),
                    ),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: PlatformBridge.requestIgnoreBatteryOptimizations,
                    icon: const Icon(Icons.battery_saver),
                    label: const Text('Allow Unrestricted Background Battery'),
                  ),
                ] else ...[
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Minimize to Windows System Tray'),
                    subtitle: const Text(
                      'Keep Windows PC running as a Mesh Repeater in tray; turn OFF to exit on window close.',
                    ),
                    value: settings.windowsMinimizeToTray,
                    onChanged: (v) => ctrl.updateSettings(
                      settings.copyWith(windowsMinimizeToTray: v),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Appearance (Material Design 3)',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 12),
                SegmentedButton<AppThemeOption>(
                  segments: const [
                    ButtonSegment(
                      value: AppThemeOption.system,
                      label: Text('System'),
                      icon: Icon(Icons.brightness_auto),
                    ),
                    ButtonSegment(
                      value: AppThemeOption.light,
                      label: Text('Light'),
                      icon: Icon(Icons.light_mode),
                    ),
                    ButtonSegment(
                      value: AppThemeOption.dark,
                      label: Text('Dark'),
                      icon: Icon(Icons.dark_mode),
                    ),
                  ],
                  selected: {settings.themeOption},
                  onSelectionChanged: (sel) => ctrl.updateSettings(
                    settings.copyWith(themeOption: sel.first),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 18),
        OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
            foregroundColor: theme.colorScheme.error,
          ),
          onPressed: ctrl.logout,
          icon: const Icon(Icons.logout),
          label: const Text('Log Out & Disconnect Wi-Fi Mesh'),
        ),
      ],
    );
  }
}
