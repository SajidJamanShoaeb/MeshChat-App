import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import '../../models/mesh_models.dart';
import '../../network/platform_bridge.dart';
import '../../services/app_lock_service.dart';
import '../../services/storage_manager_service.dart';
import '../../state/app_controller.dart';
import '../widgets/about_developer_card.dart';
import '../widgets/identity_badge.dart';
import '../widgets/manage_storage_files_dialog.dart';
import '../widgets/network_health_card.dart';
import '../widgets/user_avatar.dart';
import 'help_about_screen.dart';
import 'share_app_screen.dart';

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
  bool _batteryExempt = false;
  bool _sharingApk = false;
  bool _loadingStorage = false;
  StorageBreakdown _storage = const StorageBreakdown();

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(
      text: widget.controller.account?.displayName ?? '',
    );
    _checkBiometrics();
    _refreshBatteryStatus();
    _refreshStorage();
  }

  void _openHelpAbout() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => HelpAboutScreen(controller: widget.controller),
      ),
    );
  }

  Future<void> _checkBiometrics() async {
    final ok = await AppLockService.isBiometricAvailable();
    if (!mounted) return;
    setState(() => _biometricAvailable = ok);
  }

  Future<void> _refreshBatteryStatus() async {
    final ok = await PlatformBridge.isIgnoringBatteryOptimizations();
    if (!mounted) return;
    setState(() => _batteryExempt = ok);
  }

  Future<void> _refreshStorage() async {
    if (_loadingStorage) return;
    setState(() => _loadingStorage = true);
    final breakdown = await widget.controller.getStorageBreakdown();
    if (!mounted) return;
    setState(() {
      _storage = breakdown;
      _loadingStorage = false;
    });
  }

  Future<void> _handleShareOfflineApp() async {
    if (_sharingApk) return;
    setState(() => _sharingApk = true);
    final res = await widget.controller.shareOfflineInstaller();
    if (!mounted) return;
    setState(() => _sharingApk = false);
    final ok = res['ok'] == true;
    final msg = ok
        ? (res['mode'] == 'desktop_folder_opened'
            ? 'Opened installer folder: ${res['path'] ?? ''}'
            : 'APK ready to share offline!')
        : 'Could not export installer: ${res['error'] ?? 'Unknown error'}';
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    await _refreshStorage();
  }

  Future<void> _confirmClearMediaCache() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Clear Offline Media Cache?'),
        content: Text(
          'This frees ${_storage.formattedTotal} by removing cached photos, videos, voice notes, stories, and temporary share APKs from disk. Text messages and contacts stay untouched.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
              foregroundColor: Theme.of(ctx).colorScheme.onError,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Clear Cache'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final result = await widget.controller.clearMediaCache();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Cleared ${result.deletedFiles} files (${StorageManagerService.formatBytes(result.freedBytes)} freed).',
        ),
      ),
    );
    await _refreshStorage();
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
        NetworkHealthCard(controller: ctrl),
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
                        ? 'ON: Blindly relays encrypted packets for any nearby MeshChat device (strangers included).'
                        : 'OFF: Direct chats only — saves battery & CPU.',
                  ),
                  value: settings.meshExtenderEnabled,
                  onChanged: (v) => ctrl.updateSettings(
                    settings.copyWith(meshExtenderEnabled: v),
                  ),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Unlimited Multi-Hop Relay'),
                  subtitle: Text(
                    settings.isUnlimitedHops
                        ? 'ON: Unlimited hops via shortest healthy path (5,000-ID 5m loop cache • 50 pkt/s throttle).'
                        : 'OFF: Capped at ${settings.hopLimit.clamp(1, 100)} hops max.',
                  ),
                  value: settings.isUnlimitedHops,
                  onChanged: (v) => ctrl.updateSettings(
                    settings.copyWith(
                      hopLimit: v ? MeshPacket.unlimitedHopLimit : 25,
                    ),
                  ),
                ),
                if (!settings.isUnlimitedHops) ...[
                  const SizedBox(height: 6),
                  Text(
                    'Custom Max Hop Limit: ${settings.hopLimit.clamp(1, 100)} hops',
                  ),
                  Slider(
                    min: 1,
                    max: 100,
                    divisions: 99,
                    label: '${settings.hopLimit.clamp(1, 100)} hops',
                    value: settings.hopLimit.clamp(1, 100).toDouble(),
                    onChanged: (v) => ctrl.updateSettings(
                      settings.copyWith(hopLimit: v.round().clamp(1, 100)),
                    ),
                  ),
                ],
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (ctrl.meshEngine.isManualHotspotActive ||
                        ctrl.meshEngine.isWifiGroupOwner)
                      FilledButton.tonalIcon(
                        onPressed: ctrl.stopManualOfflineHotspot,
                        icon: const Icon(Icons.portable_wifi_off, size: 18),
                        label: const Text('Stop Offline Hotspot'),
                      )
                    else
                      OutlinedButton.icon(
                        onPressed: ctrl.startManualOfflineHotspot,
                        icon: const Icon(Icons.wifi_tethering, size: 18),
                        label: const Text('Start Offline Hotspot'),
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
                    title: const Text('Always-On Silent Relay (Low Battery Mode)'),
                    subtitle: Text(
                      settings.disasterRescueModeEnabled
                          ? 'Active Rescue Mode: keeps foreground relay & wake lock alive continuously.'
                          : 'Normal Everyday Mode (<2–4%/day): CPU sleeps on hardware BLE wakeup filter until incoming message/call/SOS.',
                    ),
                    value: settings.backgroundRunningEnabled,
                    onChanged: (v) => ctrl.updateSettings(
                      settings.copyWith(backgroundRunningEnabled: v),
                    ),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Disaster / Active Rescue Mode'),
                    subtitle: const Text(
                      'Forces continuous active multi-hop relaying & wake-lock during blackouts. Auto-reverts to Normal Mode below 20% battery unless charging.',
                    ),
                    value: settings.disasterRescueModeEnabled,
                    onChanged: (v) => ctrl.updateSettings(
                      settings.copyWith(
                        disasterRescueModeEnabled: v,
                        backgroundRunningEnabled:
                            v ? true : settings.backgroundRunningEnabled,
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () async {
                            await PlatformBridge.requestIgnoreBatteryOptimizations();
                            await Future<void>.delayed(
                              const Duration(milliseconds: 600),
                            );
                            await _refreshBatteryStatus();
                          },
                          icon: const Icon(Icons.battery_saver),
                          label: const Text('Allow Unrestricted Background Battery'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Chip(
                        avatar: Icon(
                          _batteryExempt ? Icons.check_circle : Icons.warning_amber,
                          size: 16,
                          color: _batteryExempt ? Colors.green : Colors.orange,
                        ),
                        label: Text(
                          _batteryExempt ? 'Granted' : 'Restricted',
                          style: const TextStyle(fontSize: 11),
                        ),
                      ),
                    ],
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
                const Divider(height: 20),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Emergency-Only Internet SOS Bridge'),
                  subtitle: Text(
                    ctrl.meshEngine.internetSosBridgeConnected
                        ? 'Connected: bridges signed SOS alerts only between isolated offline clusters (never chats or media).'
                        : 'Bridges signed SOS alerts only when internet is temporarily available (never sends chats, photos, or peer lists).',
                  ),
                  value: settings.internetSosBridgeEnabled,
                  onChanged: (v) => ctrl.updateSettings(
                    settings.copyWith(internetSosBridgeEnabled: v),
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
                      Icons.notifications_active_outlined,
                      color: theme.colorScheme.primary,
                      size: 20,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Notifications & Sounds',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Incoming Message Notifications'),
                  subtitle: const Text(
                    'Show heads-up system notifications when new messages arrive while outside the conversation.',
                  ),
                  value: settings.messageNotificationsEnabled,
                  onChanged: (v) => ctrl.updateSettings(
                    settings.copyWith(messageNotificationsEnabled: v),
                  ),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Notification & Chat Sounds'),
                  subtitle: const Text(
                    'Play notification chimes and Messenger/WhatsApp-style soft send & receive chat pops.',
                  ),
                  value: settings.chatSoundsEnabled,
                  onChanged: (v) => ctrl.updateSettings(
                    settings.copyWith(chatSoundsEnabled: v),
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
                      Icons.verified_user_outlined,
                      color: theme.colorScheme.primary,
                      size: 20,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Cryptographic Integrity & Blocked Nodes',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.green.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: const Text(
                        'Ed25519 Signed',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: Colors.green,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  'All outgoing messages, group chats, GPS pins, and SOS alerts are cryptographically signed with your device Ed25519 key to prevent identity spoofing.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 10),
                if (ctrl.blockedPeers.isEmpty)
                  Text(
                    'No blocked nodes. You can block abusive users from any chat menu or Mesh Radar.',
                    style: theme.textTheme.bodySmall,
                  )
                else
                  ...ctrl.blockedPeers.map(
                    (b) => ListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      leading: const Icon(Icons.block, color: Colors.red),
                      title: Text(b.displayName),
                      subtitle: Text('@${b.blockedUsername}'),
                      trailing: OutlinedButton(
                        onPressed: () => ctrl.unblockUser(b.blockedUsername),
                        child: const Text('Unblock'),
                      ),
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
                      Icons.ios_share_rounded,
                      color: theme.colorScheme.primary,
                      size: 20,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      'Offline App Sharing',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  Platform.isAndroid
                      ? 'Send MeshChat to phones without the app using a built-in Wi-Fi QR Web Server (SHAREit Mode) or Classic Bluetooth — zero internet required.'
                      : 'Host the MeshChat APK/installer over your PC Wi-Fi Hotspot QR server (SHAREit Mode) or push via Classic Bluetooth / USB.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      onPressed: () {
                        Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => ShareAppScreen(controller: ctrl),
                          ),
                        );
                      },
                      icon: const Icon(Icons.qr_code_2_rounded),
                      label: const Text('Share App (SHAREit Mode)'),
                    ),
                    OutlinedButton.icon(
                      onPressed: _sharingApk ? null : _handleShareOfflineApp,
                      icon: _sharingApk
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.share_rounded),
                      label: Text(
                        Platform.isAndroid
                            ? 'Quick APK Share'
                            : 'Open Binary Folder',
                      ),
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
                      Icons.storage_rounded,
                      color: theme.colorScheme.primary,
                      size: 20,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Storage Manager & Media Cache',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    Text(
                      _storage.formattedTotal,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: theme.colorScheme.primary,
                      ),
                    ),
                    IconButton(
                      tooltip: 'Recalculate storage',
                      onPressed: _loadingStorage ? null : _refreshStorage,
                      icon: const Icon(Icons.refresh, size: 18),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                _StorageBreakdownRow(
                  icon: Icons.photo_outlined,
                  label: 'Photos (${_storage.photosCount})',
                  size: StorageManagerService.formatBytes(_storage.photosBytes),
                ),
                _StorageBreakdownRow(
                  icon: Icons.videocam_outlined,
                  label: 'Videos & Thumbs (${_storage.videosCount})',
                  size: StorageManagerService.formatBytes(_storage.videosBytes),
                ),
                _StorageBreakdownRow(
                  icon: Icons.mic_none_rounded,
                  label: 'Voice Notes (${_storage.voiceCount})',
                  size: StorageManagerService.formatBytes(_storage.voiceBytes),
                ),
                _StorageBreakdownRow(
                  icon: Icons.folder_copy_outlined,
                  label: 'Stories & Files (${_storage.storiesAndDocsCount})',
                  size: StorageManagerService.formatBytes(
                    _storage.storiesAndDocsBytes,
                  ),
                ),
                if (_storage.cacheApkCount > 0)
                  _StorageBreakdownRow(
                    icon: Icons.android_outlined,
                    label: 'Temp Share APKs (${_storage.cacheApkCount})',
                    size: StorageManagerService.formatBytes(
                      _storage.cacheApkBytes,
                    ),
                  ),
                const SizedBox(height: 6),
                Text(
                  'Partial/incomplete downloads are kept safely for 14 days so you can resume or delete them anytime.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.tonalIcon(
                      onPressed: () async {
                        final changed = await ManageStorageFilesDialog.show(
                          context,
                          ctrl,
                        );
                        if (changed) {
                          await _refreshStorage();
                        }
                      },
                      icon: const Icon(Icons.checklist_rtl, size: 18),
                      label: const Text('Manage & Select Files to Delete'),
                    ),
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: theme.colorScheme.error,
                      ),
                      onPressed: _storage.totalFiles == 0
                          ? null
                          : _confirmClearMediaCache,
                      icon: const Icon(Icons.cleaning_services_outlined),
                      label: const Text('Clear Media Cache'),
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
        const SizedBox(height: 12),
        Card(
          child: ListTile(
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 6,
            ),
            leading: Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: theme.colorScheme.primaryContainer,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(
                Icons.help_outline_rounded,
                color: theme.colorScheme.onPrimaryContainer,
              ),
            ),
            title: Text(
              'Help & User Guide (বাংলা / English)',
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            subtitle: const Text(
              'Step-by-step offline mesh setup, multi-hop relay, radar & SOS manual.',
            ),
            trailing: FilledButton.tonalIcon(
              onPressed: _openHelpAbout,
              icon: const Icon(Icons.menu_book_rounded, size: 18),
              label: const Text('Help & Guide'),
            ),
            onTap: _openHelpAbout,
          ),
        ),
        const SizedBox(height: 14),
        OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
            foregroundColor: theme.colorScheme.error,
          ),
          onPressed: ctrl.logout,
          icon: const Icon(Icons.logout),
          label: const Text('Log Out & Disconnect Wi-Fi Mesh'),
        ),
        const SizedBox(height: 16),
        AboutDeveloperCard(
          controller: ctrl,
          compact: true,
          onOpenGuide: _openHelpAbout,
        ),
      ],
    );
  }
}

class _StorageBreakdownRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final String size;

  const _StorageBreakdownRow({
    required this.icon,
    required this.label,
    required this.size,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Icon(icon, size: 16, color: theme.colorScheme.onSurfaceVariant),
          const SizedBox(width: 8),
          Expanded(
            child: Text(label, style: theme.textTheme.bodySmall),
          ),
          Text(
            size,
            style: theme.textTheme.bodySmall?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}
