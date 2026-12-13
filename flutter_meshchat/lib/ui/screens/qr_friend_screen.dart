import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../models/mesh_models.dart';
import '../../services/permission_service.dart';
import '../../state/app_controller.dart';
import '../widgets/identity_badge.dart';
import '../widgets/user_avatar.dart';

class MeshQrInvite {
  final String username;
  final String displayName;
  final String publicKeyBase64;

  const MeshQrInvite({
    required this.username,
    required this.displayName,
    this.publicKeyBase64 = '',
  });
}

String buildMeshInviteUri(LocalAccount account) {
  return Uri(
    scheme: 'meshchat',
    host: 'add',
    queryParameters: <String, String>{
      'id': account.username.trim().toLowerCase(),
      'name': account.displayName.trim(),
      if (account.publicKeyBase64.isNotEmpty) 'key': account.publicKeyBase64,
    },
  ).toString();
}

MeshQrInvite? parseMeshInvitePayload(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;

  final uri = Uri.tryParse(trimmed);
  if (uri != null && uri.scheme.toLowerCase() == 'meshchat') {
    final rawId = (uri.queryParameters['id'] ??
            uri.queryParameters['username'] ??
            '')
        .trim()
        .toLowerCase()
        .replaceAll('@', '')
        .replaceAll(' ', '');
    if (rawId.length >= 2) {
      final name = (uri.queryParameters['name'] ?? rawId).trim();
      final key = (uri.queryParameters['key'] ?? '').trim();
      return MeshQrInvite(
        username: rawId,
        displayName: name.isEmpty ? rawId : name,
        publicKeyBase64: key,
      );
    }
  }

  if (trimmed.startsWith('{') && trimmed.endsWith('}')) {
    try {
      final decoded = jsonDecode(trimmed);
      if (decoded is Map) {
        final rawId = (decoded['id'] ?? decoded['username'] ?? '')
            .toString()
            .trim()
            .toLowerCase()
            .replaceAll('@', '')
            .replaceAll(' ', '');
        if (rawId.length >= 2) {
          final name = (decoded['name'] ?? decoded['displayName'] ?? rawId)
              .toString()
              .trim();
          final key =
              (decoded['key'] ?? decoded['publicKeyBase64'] ?? '').toString();
          return MeshQrInvite(
            username: rawId,
            displayName: name.isEmpty ? rawId : name,
            publicKeyBase64: key,
          );
        }
      }
    } catch (_) {}
  }

  final handle = trimmed
      .replaceFirst(RegExp(r'^@+'), '')
      .replaceAll(' ', '')
      .toLowerCase();
  if (handle.length >= 3 && RegExp(r'^[a-z0-9._-]+$').hasMatch(handle)) {
    return MeshQrInvite(
      username: handle,
      displayName: handle,
    );
  }
  return null;
}

class QrFriendScreen extends StatefulWidget {
  final AppController controller;
  final int initialTab;

  const QrFriendScreen({
    super.key,
    required this.controller,
    this.initialTab = 0,
  });

  @override
  State<QrFriendScreen> createState() => _QrFriendScreenState();
}

class _QrFriendScreenState extends State<QrFriendScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabCtrl;
  final TextEditingController _pasteCtrl = TextEditingController();
  MobileScannerController? _scannerCtrl;
  bool _cameraGranted = !Platform.isAndroid;
  bool _checkingPermission = false;
  bool _processingCode = false;
  String? _statusError;

  @override
  void initState() {
    super.initState();
    _tabCtrl = TabController(
      length: 2,
      vsync: this,
      initialIndex: widget.initialTab.clamp(0, 1),
    )..addListener(_handleTabChanged);
    if (_tabCtrl.index == 1 && Platform.isAndroid) {
      _initAndroidCamera();
    }
  }

  void _handleTabChanged() {
    if (_tabCtrl.index == 1 && Platform.isAndroid && _scannerCtrl == null) {
      _initAndroidCamera();
    }
  }

  Future<void> _initAndroidCamera() async {
    if (_checkingPermission || !Platform.isAndroid) return;
    setState(() {
      _checkingPermission = true;
      _statusError = null;
    });
    final granted = await PermissionService.requestCameraPermission();
    if (!mounted) return;
    if (granted) {
      _scannerCtrl ??= MobileScannerController();
    }
    setState(() {
      _cameraGranted = granted;
      _checkingPermission = false;
    });
  }

  @override
  void dispose() {
    _tabCtrl.removeListener(_handleTabChanged);
    _tabCtrl.dispose();
    _pasteCtrl.dispose();
    _scannerCtrl?.dispose();
    super.dispose();
  }

  Future<void> _handlePayload(String raw) async {
    if (_processingCode) return;
    final invite = parseMeshInvitePayload(raw);
    if (invite == null) {
      setState(() {
        _statusError =
            'Unrecognized QR or invite code. Expect meshchat://add?id=... or @username.';
      });
      return;
    }

    setState(() {
      _processingCode = true;
      _statusError = null;
    });

    final error = await widget.controller.addFriendFromQr(
      username: invite.username,
      displayName: invite.displayName,
      publicKeyBase64: invite.publicKeyBase64,
      openAfterAdd: true,
    );

    if (!mounted) return;
    if (error != null) {
      setState(() {
        _processingCode = false;
        _statusError = error;
      });
      return;
    }

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Saved ${invite.displayName} (@${invite.username}) to Friends & Saved Chats',
        ),
      ),
    );
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final account = widget.controller.account;
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Offline QR Friend Add'),
        bottom: TabBar(
          controller: _tabCtrl,
          tabs: const [
            Tab(icon: Icon(Icons.qr_code_2), text: 'My QR'),
            Tab(icon: Icon(Icons.qr_code_scanner), text: 'Scan / Add'),
          ],
        ),
      ),
      body: account == null
          ? const Center(child: Text('Sign in to share your offline QR card.'))
          : TabBarView(
              controller: _tabCtrl,
              children: [
                _buildMyQrTab(context, theme, account),
                _buildScanAddTab(context, theme),
              ],
            ),
    );
  }

  Widget _buildMyQrTab(
    BuildContext context,
    ThemeData theme,
    LocalAccount account,
  ) {
    final inviteUri = buildMeshInviteUri(account);
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  children: [
                    UserAvatar(
                      displayName: account.displayName,
                      avatarBase64: account.avatarBase64,
                      radius: 28,
                    ),
                    const SizedBox(height: 10),
                    PeerIdentityTitle(
                      displayName: account.displayName,
                      shortTag: account.shortTag,
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      '@${account.username}',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.primary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 18),
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(
                          color: theme.colorScheme.outlineVariant,
                        ),
                      ),
                      child: QrImageView(
                        data: inviteUri,
                        version: QrVersions.auto,
                        size: 220,
                        backgroundColor: Colors.white,
                        errorCorrectionLevel: QrErrorCorrectLevel.M,
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'Let a nearby friend scan this QR offline to exchange public keys and save your handle immediately — works with zero internet.',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 14),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: SelectableText(
                        inviteUri,
                        maxLines: 2,
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontFamily: 'monospace',
                          fontSize: 11,
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        FilledButton.icon(
                          onPressed: () async {
                            await Clipboard.setData(
                              ClipboardData(text: inviteUri),
                            );
                            if (!context.mounted) return;
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text('Offline QR invite copied!'),
                              ),
                            );
                          },
                          icon: const Icon(Icons.copy),
                          label: const Text('Copy Invite Code'),
                        ),
                        const SizedBox(width: 10),
                        OutlinedButton.icon(
                          onPressed: () => _tabCtrl.animateTo(1),
                          icon: const Icon(Icons.qr_code_scanner),
                          label: const Text('Scan Friend'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildScanAddTab(BuildContext context, ThemeData theme) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (Platform.isAndroid) ...[
          Card(
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                SizedBox(
                  height: 270,
                  width: double.infinity,
                  child: _checkingPermission
                      ? const Center(child: CircularProgressIndicator())
                      : (!_cameraGranted || _scannerCtrl == null)
                          ? Center(
                              child: Padding(
                                padding: const EdgeInsets.all(20),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(
                                      Icons.camera_alt_outlined,
                                      size: 42,
                                    ),
                                    const SizedBox(height: 8),
                                    const Text(
                                      'Camera permission lets you scan friend QR cards directly.',
                                      textAlign: TextAlign.center,
                                    ),
                                    const SizedBox(height: 12),
                                    FilledButton.icon(
                                      onPressed: _initAndroidCamera,
                                      icon: const Icon(Icons.qr_code_scanner),
                                      label:
                                          const Text('Enable Camera Scanner'),
                                    ),
                                  ],
                                ),
                              ),
                            )
                          : Stack(
                              fit: StackFit.expand,
                              children: [
                                MobileScanner(
                                  controller: _scannerCtrl!,
                                  onDetect: (capture) {
                                    for (final barcode in capture.barcodes) {
                                      final raw = barcode.rawValue;
                                      if (raw != null && raw.trim().isNotEmpty) {
                                        _handlePayload(raw);
                                        break;
                                      }
                                    }
                                  },
                                ),
                                IgnorePointer(
                                  child: Center(
                                    child: Container(
                                      width: 190,
                                      height: 190,
                                      decoration: BoxDecoration(
                                        border: Border.all(
                                          color: Colors.white70,
                                          width: 2.5,
                                        ),
                                        borderRadius: BorderRadius.circular(18),
                                      ),
                                    ),
                                  ),
                                ),
                                Positioned(
                                  right: 10,
                                  bottom: 10,
                                  child: IconButton.filledTonal(
                                    tooltip: 'Toggle Scanner Flash',
                                    onPressed: () =>
                                        _scannerCtrl?.toggleTorch(),
                                    icon: const Icon(Icons.flashlight_on),
                                  ),
                                ),
                              ],
                            ),
                ),
                Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  child: Row(
                    children: [
                      const Icon(Icons.info_outline, size: 16),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Point camera at a MeshChat QR card to add & open chat immediately.',
                          style: theme.textTheme.bodySmall,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  Platform.isAndroid
                      ? 'Or Paste QR / Invite Code'
                      : 'Paste Friend QR / Invite Code (Desktop)',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'Paste a meshchat://add?id=... invite string or @username to save them permanently offline.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _pasteCtrl,
                  minLines: 1,
                  maxLines: 3,
                  decoration: InputDecoration(
                    labelText: 'QR Payload or @username',
                    hintText: 'meshchat://add?id=alice&name=Alice&key=...',
                    prefixIcon: const Icon(Icons.link),
                    suffixIcon: IconButton(
                      tooltip: 'Paste from clipboard',
                      icon: const Icon(Icons.content_paste),
                      onPressed: () async {
                        final data = await Clipboard.getData('text/plain');
                        if (data?.text != null) {
                          _pasteCtrl.text = data!.text!;
                        }
                      },
                    ),
                  ),
                ),
                if (_statusError != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    _statusError!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.error,
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    FilledButton.icon(
                      onPressed: _processingCode
                          ? null
                          : () => _handlePayload(_pasteCtrl.text),
                      icon: _processingCode
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.person_add_alt_1),
                      label: const Text('Add Friend Offline'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
