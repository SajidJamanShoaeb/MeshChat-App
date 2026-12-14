import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../network/platform_bridge.dart';
import '../../services/offline_app_share_server.dart';
import '../../state/app_controller.dart';

class ShareAppScreen extends StatefulWidget {
  final AppController controller;
  const ShareAppScreen({super.key, required this.controller});

  @override
  State<ShareAppScreen> createState() => _ShareAppScreenState();
}

class _ShareAppScreenState extends State<ShareAppScreen> {
  final OfflineAppShareServer _server = OfflineAppShareServer();
  final TextEditingController _ssidCtrl = TextEditingController();
  final TextEditingController _passCtrl = TextEditingController();

  bool _startingHotspot = false;
  bool _sendingBluetooth = false;
  bool _sendingOsShare = false;
  bool _showWifiQrEditor = false;
  String? _hotspotHint;

  @override
  void initState() {
    super.initState();
    _server.addListener(_onServerChanged);
    unawaited(_server.start());
  }

  void _onServerChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _server.removeListener(_onServerChanged);
    _server.dispose();
    _ssidCtrl.dispose();
    _passCtrl.dispose();
    super.dispose();
  }

  String _buildWifiQrPayload() {
    final ssid = _ssidCtrl.text.trim();
    if (ssid.isEmpty) return '';
    final pass = _passCtrl.text.trim();
    String esc(String v) => v
        .replaceAll('\\', '\\\\')
        .replaceAll(';', '\\;')
        .replaceAll(',', '\\,')
        .replaceAll(':', '\\:');
    if (pass.isEmpty) {
      return 'WIFI:T:nopass;S:${esc(ssid)};;';
    }
    return 'WIFI:T:WPA;S:${esc(ssid)};P:${esc(pass)};;';
  }

  Future<void> _startBuiltInHotspot() async {
    if (_startingHotspot) return;
    setState(() {
      _startingHotspot = true;
      _hotspotHint = null;
    });

    if (Platform.isAndroid) {
      final res = await PlatformBridge.startLocalOnlyHotspot();
      await _server.refreshNetworkInterfaces();
      if (!mounted) return;
      final started = res['started'] == true;
      if (started) {
        final ssid = (res['ssid'] as String? ?? '').trim();
        final pwd = (res['passphrase'] as String? ?? '').trim();
        final ip = (res['ip'] as String? ?? '192.168.43.1').trim();
        _ssidCtrl.text = ssid;
        _passCtrl.text = pwd;
        if (ip.isNotEmpty) _server.selectIp(ip);
        setState(() {
          _showWifiQrEditor = true;
          _hotspotHint = ssid.isNotEmpty
              ? 'Built-in hotspot active: $ssid'
              : 'Built-in hotspot started on $ip';
          _startingHotspot = false;
        });
      } else {
        setState(() {
          _hotspotHint =
              'Device restricted built-in AP; turn on Personal Hotspot manually via Hotspot Settings.';
          _startingHotspot = false;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Could not auto-start hotspot — tap "Hotspot Settings" to turn on your phone Hotspot.',
            ),
          ),
        );
      }
      return;
    }

    if (Platform.isLinux) {
      await widget.controller.meshEngine.startLinuxHotspot();
      await _server.refreshNetworkInterfaces();
      if (!mounted) return;
      _ssidCtrl.text = 'MeshChat-Node';
      _passCtrl.text = 'meshchat1234';
      _server.selectIp('10.42.0.1');
      setState(() {
        _showWifiQrEditor = true;
        _hotspotHint = 'Linux Hotspot: MeshChat-Node (10.42.0.1)';
        _startingHotspot = false;
      });
      return;
    }

    // Windows: open Mobile Hotspot settings and suggest 192.168.137.1
    await PlatformBridge.openWifiHotspotSettings();
    await _server.refreshNetworkInterfaces();
    if (!mounted) return;
    setState(() {
      _hotspotHint =
          'Enable Windows Mobile Hotspot, then tap Refresh IP to pick 192.168.137.1.';
      _startingHotspot = false;
    });
  }

  Future<void> _pickCustomApkFile() async {
    try {
      final res = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['apk', 'exe', 'AppImage', 'zip', 'tar'],
      );
      final path = res?.files.single.path;
      if (path == null || path.isEmpty) return;
      await _server.setCustomInstallerFile(path);
      if (!_server.isRunning) {
        await _server.start(customFilePath: path);
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Hosting ${_server.hostedFileName} offline')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not open file: $e')),
      );
    }
  }

  Future<void> _sendViaClassicBluetooth() async {
    if (_sendingBluetooth) return;
    setState(() => _sendingBluetooth = true);
    final res = await PlatformBridge.shareOfflineAppViaBluetooth(
      desktopFilePath: _server.hostedFilePath,
    );
    if (!mounted) return;
    setState(() => _sendingBluetooth = false);
    final ok = res['ok'] == true;
    final mode = res['mode'] as String? ?? '';
    final msg = !ok
        ? 'Bluetooth share unavailable: ${res['error'] ?? 'Unknown error'}'
        : mode == 'windows_bluetooth_wizard'
            ? 'Opened Windows Bluetooth File Transfer wizard.'
            : mode == 'linux_bluetooth_sendto'
                ? 'Opened Bluetooth OBEX file push.'
                : 'Ready to send MeshChat over Classic Bluetooth.';
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _sendViaOsShareSheet() async {
    if (_sendingOsShare) return;
    setState(() => _sendingOsShare = true);
    final res = await widget.controller.shareOfflineInstaller();
    if (!mounted) return;
    setState(() => _sendingOsShare = false);
    final ok = res['ok'] == true;
    final msg = ok
        ? (res['mode'] == 'desktop_folder_opened'
            ? 'Opened installer folder: ${res['path'] ?? ''}'
            : 'APK share sheet opened.')
        : 'Could not share installer: ${res['error'] ?? 'Unknown error'}';
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _copyUrl(String url) async {
    await Clipboard.setData(ClipboardData(text: url));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Copied $url')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final wifiQr = _buildWifiQrPayload();
    final downloadUrl = _server.directDownloadUrl;
    final sizeLabel =
        OfflineAppShareServer.formatBytes(_server.hostedFileSizeBytes);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Share MeshChat App'),
        actions: [
          IconButton(
            tooltip: 'Refresh Wi-Fi & Hotspot IP',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: _server.refreshNetworkInterfaces,
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 36),
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildStatusHeaderCard(theme, scheme, sizeLabel),
                  const SizedBox(height: 14),
                  _buildStep1HotspotCard(theme, scheme, wifiQr),
                  const SizedBox(height: 14),
                  _buildStep2DownloadQrCard(
                    theme,
                    scheme,
                    downloadUrl,
                    sizeLabel,
                  ),
                  const SizedBox(height: 14),
                  _buildBluetoothFallbackCard(theme, scheme),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStatusHeaderCard(
    ThemeData theme,
    ColorScheme scheme,
    String sizeLabel,
  ) {
    final running = _server.isRunning;
    final statusColor = running ? Colors.green.shade700 : scheme.error;

    return Card(
      clipBehavior: Clip.antiAlias,
      child: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              scheme.primaryContainer.withValues(alpha: 0.55),
              scheme.secondaryContainer.withValues(alpha: 0.35),
              scheme.surface,
            ],
          ),
        ),
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: scheme.primary.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    Icons.wifi_tethering_rounded,
                    color: scheme.primary,
                    size: 26,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'SHAREit-Style Offline App Transfer',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      Text(
                        'Send MeshChat to phones that do NOT have the app yet — zero internet required.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    color: statusColor.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: statusColor.withValues(alpha: 0.45),
                    ),
                  ),
                  child: Text(
                    _server.isStarting
                        ? 'STARTING'
                        : running
                            ? 'LIVE :${_server.port}'
                            : 'OFFLINE',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: statusColor,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 10,
              runSpacing: 6,
              children: [
                Chip(
                  avatar: Icon(
                    _server.isApk ? Icons.android_rounded : Icons.computer,
                    size: 16,
                  ),
                  label: Text(
                    '${_server.downloadRouteName} ($sizeLabel • v${_server.versionName})',
                  ),
                ),
                if (_server.activeTransfers > 0)
                  Chip(
                    avatar: const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    label: Text(
                      'Sending to ${_server.activeTransfers} device(s)...',
                    ),
                  )
                else if (_server.downloadsCompleted > 0)
                  Chip(
                    avatar: const Icon(
                      Icons.check_circle,
                      color: Colors.green,
                      size: 16,
                    ),
                    label: Text(
                      'Sent ${_server.downloadsCompleted} time(s)${_server.lastClientIp != null ? " • Last: ${_server.lastClientIp}" : ""}',
                    ),
                  ),
              ],
            ),
            if (_server.error != null) ...[
              const SizedBox(height: 8),
              Text(
                _server.error!,
                style: TextStyle(color: scheme.error, fontSize: 12.5),
              ),
            ],
            if (!Platform.isAndroid && !_server.isApk) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.amber.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: Colors.amber.shade700.withValues(alpha: 0.4),
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.info_outline,
                      size: 18,
                      color: Colors.amber.shade800,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Currently hosting desktop binary (${_server.hostedFileName}). To install on Android phones, pick a MeshChat .apk file below.',
                        style: theme.textTheme.bodySmall,
                      ),
                    ),
                    TextButton(
                      onPressed: _pickCustomApkFile,
                      child: const Text('Pick .apk'),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildStep1HotspotCard(
    ThemeData theme,
    ColorScheme scheme,
    String wifiQr,
  ) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  radius: 15,
                  backgroundColor: scheme.primary,
                  foregroundColor: scheme.onPrimary,
                  child: const Text(
                    '1',
                    style: TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Step 1: Connect Receiver to Your Wi-Fi Hotspot',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              Platform.isAndroid
                  ? 'Turn on your Wi-Fi Hotspot (or tap Start Built-In Hotspot) and ask the receiver phone to connect to it—or share the same Wi-Fi.'
                  : Platform.isLinux
                      ? 'Start the Linux MeshChat-Node Hotspot (10.42.0.1) or connect both PC and receiver phone to the same local Wi-Fi.'
                      : 'Turn on Windows Mobile Hotspot (192.168.137.1) or connect both PC and receiver phone to the same local Wi-Fi.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (Platform.isAndroid || Platform.isLinux)
                  FilledButton.tonalIcon(
                    onPressed: _startingHotspot ? null : _startBuiltInHotspot,
                    icon: _startingHotspot
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.wifi_tethering_rounded),
                    label: Text(
                      Platform.isLinux
                          ? 'Start Hotspot (MeshChat-Node)'
                          : 'Start Built-In Hotspot',
                    ),
                  ),
                OutlinedButton.icon(
                  onPressed: () async {
                    await PlatformBridge.openWifiHotspotSettings();
                  },
                  icon: const Icon(Icons.settings_input_antenna_rounded),
                  label: Text(
                    Platform.isWindows
                        ? 'Open Mobile Hotspot Settings'
                        : 'Hotspot Settings',
                  ),
                ),
                TextButton.icon(
                  onPressed: () =>
                      setState(() => _showWifiQrEditor = !_showWifiQrEditor),
                  icon: const Icon(Icons.qr_code_rounded, size: 18),
                  label: Text(
                    _showWifiQrEditor ? 'Hide Wi-Fi QR' : 'Show Wi-Fi QR',
                  ),
                ),
              ],
            ),
            if (_hotspotHint != null) ...[
              const SizedBox(height: 8),
              Text(
                _hotspotHint!,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.primary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
            if (_showWifiQrEditor) ...[
              const Divider(height: 22),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _ssidCtrl,
                      onChanged: (_) => setState(() {}),
                      decoration: const InputDecoration(
                        labelText: 'Hotspot Name (SSID)',
                        hintText: 'MeshChat-Node',
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: _passCtrl,
                      onChanged: (_) => setState(() {}),
                      decoration: const InputDecoration(
                        labelText: 'Password (optional)',
                        hintText: 'meshchat1234',
                        isDense: true,
                      ),
                    ),
                  ),
                ],
              ),
              if (wifiQr.isNotEmpty) ...[
                const SizedBox(height: 12),
                Center(
                  child: Column(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: scheme.outlineVariant),
                        ),
                        child: QrImageView(
                          data: wifiQr,
                          version: QrVersions.auto,
                          size: 165,
                          backgroundColor: Colors.white,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Scan with receiver camera to auto-join Wi-Fi: ${_ssidCtrl.text.trim()}',
                        style: theme.textTheme.labelSmall,
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildStep2DownloadQrCard(
    ThemeData theme,
    ColorScheme scheme,
    String downloadUrl,
    String sizeLabel,
  ) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  radius: 15,
                  backgroundColor: Colors.green.shade700,
                  foregroundColor: Colors.white,
                  child: const Text(
                    '2',
                    style: TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Step 2: Scan Download QR Code',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                if (!Platform.isAndroid)
                  TextButton.icon(
                    onPressed: _pickCustomApkFile,
                    icon: const Icon(Icons.folder_open_rounded, size: 18),
                    label: const Text('Select .apk'),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              'Ask the receiver to point their normal Phone Camera (or Google Lens / QR scanner) at this QR code to open their browser and download MeshChat directly at full Wi-Fi speed.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 16),
            Center(
              child: Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(18),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.08),
                      blurRadius: 14,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: QrImageView(
                  data: downloadUrl,
                  version: QrVersions.auto,
                  size: 220,
                  backgroundColor: Colors.white,
                ),
              ),
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHighest.withValues(alpha: 0.6),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  const Icon(Icons.link_rounded, size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: SelectableText(
                      downloadUrl,
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontFamily: 'monospace',
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Copy Download Link',
                    onPressed: () => _copyUrl(downloadUrl),
                    icon: const Icon(Icons.copy_rounded, size: 18),
                  ),
                ],
              ),
            ),
            if (_server.candidateIps.length > 1) ...[
              const SizedBox(height: 10),
              Text(
                'Active Local IP Addresses (tap if phone is on a different subnet):',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: _server.candidateIps.map((ip) {
                  final selected = ip == _server.selectedIp;
                  return ChoiceChip(
                    label: Text(ip),
                    selected: selected,
                    onSelected: (_) => _server.selectIp(ip),
                  );
                }).toList(),
              ),
            ],
            const SizedBox(height: 10),
            Text(
              'Landing page also available at ${_server.landingPageUrl} • ${_server.downloadRouteName} ($sizeLabel)',
              style: theme.textTheme.labelSmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBluetoothFallbackCard(ThemeData theme, ColorScheme scheme) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.bluetooth_searching_rounded,
                  color: scheme.primary,
                  size: 20,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Classic Bluetooth File Push Fallback',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'If the receiver phone has no Wi-Fi or camera scanner, push the MeshChat installer directly over Classic Bluetooth (OBEX) or the system share sheet.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              children: [
                FilledButton.tonalIcon(
                  onPressed:
                      _sendingBluetooth ? null : _sendViaClassicBluetooth,
                  icon: _sendingBluetooth
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.bluetooth_rounded),
                  label: const Text('Send via Classic Bluetooth'),
                ),
                OutlinedButton.icon(
                  onPressed: _sendingOsShare ? null : _sendViaOsShareSheet,
                  icon: const Icon(Icons.ios_share_rounded),
                  label: Text(
                    Platform.isAndroid
                        ? 'System Share Sheet'
                        : 'Open Installer Folder',
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
