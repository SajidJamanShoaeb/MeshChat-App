import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:zxing2/qrcode.dart' as zxing;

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
  if (uri != null &&
      (uri.scheme.toLowerCase() == 'meshchat' || uri.hasScheme)) {
    final paramId = (uri.queryParameters['id'] ??
            uri.queryParameters['username'] ??
            uri.queryParameters['user'] ??
            uri.queryParameters['peer'] ??
            '')
        .trim()
        .toLowerCase()
        .replaceAll('@', '')
        .replaceAll(' ', '');
    final segmentId = paramId.isNotEmpty
        ? paramId
        : (uri.pathSegments.isNotEmpty
            ? uri.pathSegments.last
                .trim()
                .toLowerCase()
                .replaceAll('@', '')
                .replaceAll(' ', '')
            : '');
    final sanitizedUriId =
        segmentId.replaceAll(RegExp(r'[^a-z0-9._-]'), '');
    if (sanitizedUriId.length >= 2) {
      final name = (uri.queryParameters['name'] ??
              uri.queryParameters['displayName'] ??
              sanitizedUriId)
          .trim();
      final key = (uri.queryParameters['key'] ??
              uri.queryParameters['publicKey'] ??
              '')
          .trim();
      return MeshQrInvite(
        username: sanitizedUriId,
        displayName: name.isEmpty ? sanitizedUriId : name,
        publicKeyBase64: key,
      );
    }
  }

  if (trimmed.startsWith('{') && trimmed.endsWith('}')) {
    try {
      final decoded = jsonDecode(trimmed);
      if (decoded is Map) {
        final rawId = (decoded['id'] ??
                decoded['username'] ??
                decoded['user'] ??
                decoded['peerId'] ??
                '')
            .toString()
            .trim()
            .toLowerCase()
            .replaceAll('@', '')
            .replaceAll(' ', '');
        final cleanId = rawId.replaceAll(RegExp(r'[^a-z0-9._-]'), '');
        if (cleanId.length >= 2) {
          final name = (decoded['name'] ?? decoded['displayName'] ?? cleanId)
              .toString()
              .trim();
          final key =
              (decoded['key'] ?? decoded['publicKeyBase64'] ?? '').toString();
          return MeshQrInvite(
            username: cleanId,
            displayName: name.isEmpty ? cleanId : name,
            publicKeyBase64: key,
          );
        }
      }
    } catch (_) {}
  }

  final normalized = trimmed
      .replaceFirst(RegExp(r'^@+'), '')
      .replaceAll(RegExp(r'\s+'), '_')
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9._-]'), '');
  if (normalized.length >= 2) {
    return MeshQrInvite(
      username: normalized,
      displayName: trimmed.replaceFirst(RegExp(r'^@+'), ''),
    );
  }
  return null;
}

String? _decodeQrFromImageBytesIsolate(Uint8List bytes) {
  final decoded = img.decodeImage(bytes);
  if (decoded == null) return null;

  var working = decoded;
  const maxDim = 1400;
  if (working.width > maxDim || working.height > maxDim) {
    working = working.width >= working.height
        ? img.copyResize(working, width: maxDim)
        : img.copyResize(working, height: maxDim);
  }

  final w = working.width;
  final h = working.height;
  final pixels = Int32List(w * h);
  var idx = 0;
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final p = working.getPixel(x, y);
      final a = p.a.toInt().clamp(0, 255);
      final r = p.r.toInt().clamp(0, 255);
      final g = p.g.toInt().clamp(0, 255);
      final b = p.b.toInt().clamp(0, 255);
      pixels[idx++] = (a << 24) | (r << 16) | (g << 8) | b;
    }
  }

  final source = zxing.RGBLuminanceSource(w, h, pixels);
  final reader = zxing.QRCodeReader();

  try {
    final result = reader.decode(
      zxing.BinaryBitmap(zxing.HybridBinarizer(source)),
    );
    if (result.text.trim().isNotEmpty) {
      return result.text.trim();
    }
  } catch (_) {}

  try {
    final result = reader.decode(
      zxing.BinaryBitmap(zxing.GlobalHistogramBinarizer(source)),
    );
    if (result.text.trim().isNotEmpty) {
      return result.text.trim();
    }
  } catch (_) {}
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
  final ImagePicker _imagePicker = ImagePicker();

  bool _isProcessingScan = false;
  bool _isDecodingImage = false;
  String? _statusError;

  @override
  void initState() {
    super.initState();
    _tabCtrl = TabController(
      length: 2,
      vsync: this,
      initialIndex: widget.initialTab.clamp(0, 1),
    );
  }

  @override
  void dispose() {
    _tabCtrl.dispose();
    _pasteCtrl.dispose();
    super.dispose();
  }

  Future<void> _openFullScreenQrScanner() async {
    if (!Platform.isAndroid || _isProcessingScan) return;
    setState(() => _statusError = null);
    final raw = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => const QrCameraScannerPage(),
      ),
    );
    if (!mounted || raw == null || raw.trim().isEmpty) return;
    await _handlePayload(raw);
  }

  Future<void> _pickAndDecodeQrImage() async {
    if (_isDecodingImage || _isProcessingScan) return;
    setState(() {
      _isDecodingImage = true;
      _statusError = null;
    });

    try {
      String? filePath;
      if (Platform.isAndroid) {
        final XFile? picked = await _imagePicker.pickImage(
          source: ImageSource.gallery,
        );
        filePath = picked?.path;
      } else {
        final res = await FilePicker.platform.pickFiles(
          type: FileType.image,
          allowMultiple: false,
        );
        filePath = res?.files.single.path;
      }

      if (!mounted) return;
      if (filePath == null || filePath.isEmpty) {
        setState(() => _isDecodingImage = false);
        return;
      }

      String? decodedRaw;
      if (Platform.isAndroid) {
        final tempCtrl = MobileScannerController(autoStart: false);
        try {
          final capture = await tempCtrl.analyzeImage(filePath);
          if (capture != null && capture.barcodes.isNotEmpty) {
            for (final b in capture.barcodes) {
              if (b.rawValue != null && b.rawValue!.trim().isNotEmpty) {
                decodedRaw = b.rawValue!.trim();
                break;
              }
            }
          }
        } catch (_) {
        } finally {
          await tempCtrl.dispose();
        }
      }

      if (decodedRaw == null || decodedRaw.isEmpty) {
        final bytes = await File(filePath).readAsBytes();
        decodedRaw = await compute(_decodeQrFromImageBytesIsolate, bytes);
      }

      if (!mounted) return;
      setState(() => _isDecodingImage = false);

      if (decodedRaw == null || decodedRaw.isEmpty) {
        setState(() {
          _statusError =
              'No QR code found in the selected image. Try a clearer crop of the QR card.';
        });
        return;
      }

      await _handlePayload(decodedRaw);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isDecodingImage = false;
        _statusError = 'Could not read selected QR image: $e';
      });
    }
  }

  Future<void> _copyMyInviteLink() async {
    final account = widget.controller.account;
    if (account == null) return;
    final inviteUri = buildMeshInviteUri(account);
    await Clipboard.setData(ClipboardData(text: inviteUri));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Invite link copied to clipboard!')),
    );
  }

  Future<void> _pasteAndAddFromClipboard() async {
    final data = await Clipboard.getData('text/plain');
    final text = data?.text?.trim() ?? '';
    if (text.isEmpty) {
      if (!mounted) return;
      setState(() {
        _statusError = 'Clipboard is empty — copy a friend invite link first.';
      });
      return;
    }
    _pasteCtrl.text = text;
    await _handlePayload(text);
  }

  Future<void> _handlePayload(String raw) async {
    if (_isProcessingScan) return;
    final invite = parseMeshInvitePayload(raw);
    if (invite == null) {
      setState(() {
        _statusError =
            'Unrecognized QR or invite code. Expect meshchat://add?id=... or @username.';
      });
      return;
    }

    setState(() {
      _isProcessingScan = true;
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
        _isProcessingScan = false;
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
                    Wrap(
                      spacing: 10,
                      runSpacing: 8,
                      alignment: WrapAlignment.center,
                      children: [
                        FilledButton.icon(
                          onPressed: _copyMyInviteLink,
                          icon: const Icon(Icons.copy),
                          label: const Text('Copy Invite Link'),
                        ),
                        OutlinedButton.icon(
                          onPressed: Platform.isAndroid
                              ? _openFullScreenQrScanner
                              : () => _tabCtrl.animateTo(1),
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
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                children: [
                  Container(
                    width: 64,
                    height: 64,
                    decoration: BoxDecoration(
                      color: theme.colorScheme.primaryContainer,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      Icons.qr_code_scanner_rounded,
                      size: 34,
                      color: theme.colorScheme.onPrimaryContainer,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Scan Friend QR Card',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Opens a dedicated full-screen camera scanner to read any MeshChat QR code offline and exchange public keys immediately.',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed:
                          _isProcessingScan ? null : _openFullScreenQrScanner,
                      icon: const Icon(Icons.camera_alt_rounded),
                      label: const Text('Open Live Camera Scanner'),
                    ),
                  ),
                ],
              ),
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
                  'Scan QR from Image or Invite Link',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  Platform.isAndroid
                      ? 'Pick a QR screenshot from Gallery, or paste a meshchat://add?id=... invite link.'
                      : 'Pick a QR PNG/JPG image from disk, or paste a meshchat://add?id=... invite link.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  children: [
                    FilledButton.tonalIcon(
                      onPressed: (_isDecodingImage || _isProcessingScan)
                          ? null
                          : _pickAndDecodeQrImage,
                      icon: _isDecodingImage
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.add_photo_alternate_outlined),
                      label: Text(
                        _isDecodingImage ? 'Decoding QR...' : 'Pick QR Image',
                      ),
                    ),
                    OutlinedButton.icon(
                      onPressed: _copyMyInviteLink,
                      icon: const Icon(Icons.copy_rounded, size: 18),
                      label: const Text('Copy My Invite Link'),
                    ),
                    OutlinedButton.icon(
                      onPressed: _isProcessingScan
                          ? null
                          : _pasteAndAddFromClipboard,
                      icon: const Icon(Icons.content_paste_go_rounded, size: 18),
                      label: const Text('Paste & Add Link'),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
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
                      onPressed: _isProcessingScan
                          ? null
                          : () => _handlePayload(_pasteCtrl.text),
                      icon: _isProcessingScan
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

class QrCameraScannerPage extends StatefulWidget {
  const QrCameraScannerPage({super.key});

  @override
  State<QrCameraScannerPage> createState() => _QrCameraScannerPageState();
}

class _QrCameraScannerPageState extends State<QrCameraScannerPage>
    with WidgetsBindingObserver {
  MobileScannerController? _controller;
  bool _checkingPermission = true;
  bool _permissionGranted = false;
  bool _permanentlyDenied = false;
  bool _handled = false;
  bool _torchEnabled = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _verifyPermissionAndStart();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !_handled) {
      _syncPermissionAfterResume();
    }
  }

  Future<void> _syncPermissionAfterResume() async {
    try {
      final status = await Permission.camera.status;
      if (!mounted) return;
      if (status.isGranted && !_permissionGranted) {
        _initController();
        setState(() {
          _permissionGranted = true;
          _permanentlyDenied = false;
          _checkingPermission = false;
        });
      }
    } catch (_) {}
  }

  void _initController() {
    _controller?.dispose();
    _controller = MobileScannerController(
      detectionSpeed: DetectionSpeed.unrestricted,
      facing: CameraFacing.back,
    );
  }

  Future<void> _verifyPermissionAndStart() async {
    if (mounted) {
      setState(() => _checkingPermission = true);
    }
    var granted = false;
    var permDenied = false;
    try {
      var status = await Permission.camera.status;
      if (!status.isGranted) {
        status = await Permission.camera.request();
      }
      granted = status.isGranted;
      permDenied = status.isPermanentlyDenied;
    } catch (_) {
      granted = await PermissionService.requestCameraPermission();
    }
    if (!mounted) return;
    if (granted) {
      _initController();
    }
    setState(() {
      _permissionGranted = granted;
      _permanentlyDenied = permDenied;
      _checkingPermission = false;
    });
  }

  Future<void> _restartScanner() async {
    if (!_permissionGranted) {
      await _verifyPermissionAndStart();
      return;
    }
    try {
      await _controller?.stop();
    } catch (_) {}
    _initController();
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        title: const Text('Scan Friend QR Code'),
        backgroundColor: Colors.black.withValues(alpha: 0.8),
        foregroundColor: Colors.white,
        actions: [
          if (_permissionGranted && _controller != null) ...[
            IconButton(
              tooltip: _torchEnabled ? 'Turn Flash Off' : 'Turn Flash On',
              onPressed: () async {
                await _controller?.toggleTorch();
                if (!mounted) return;
                setState(() => _torchEnabled = !_torchEnabled);
              },
              icon: Icon(
                _torchEnabled
                    ? Icons.flashlight_off_rounded
                    : Icons.flashlight_on_rounded,
              ),
            ),
            IconButton(
              tooltip: 'Switch Camera',
              onPressed: () => _controller?.switchCamera(),
              icon: const Icon(Icons.cameraswitch_rounded),
            ),
            IconButton(
              tooltip: 'Restart Camera',
              onPressed: _restartScanner,
              icon: const Icon(Icons.refresh_rounded),
            ),
          ],
        ],
      ),
      body: _checkingPermission
          ? const Center(
              child: CircularProgressIndicator(color: Colors.white),
            )
          : (!_permissionGranted || _controller == null)
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.camera_alt_outlined,
                          size: 56,
                          color: theme.colorScheme.primary,
                        ),
                        const SizedBox(height: 16),
                        Text(
                          _permanentlyDenied
                              ? 'Camera permission is permanently denied in Android Settings. Enable it to scan QR codes.'
                              : 'Camera permission is required to scan friend QR cards.',
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: Colors.white),
                        ),
                        const SizedBox(height: 18),
                        Wrap(
                          spacing: 12,
                          runSpacing: 10,
                          alignment: WrapAlignment.center,
                          children: [
                            FilledButton.icon(
                              onPressed: _verifyPermissionAndStart,
                              icon: const Icon(Icons.videocam),
                              label: const Text('Grant Camera Permission'),
                            ),
                            if (_permanentlyDenied)
                              OutlinedButton.icon(
                                onPressed: openAppSettings,
                                icon: const Icon(Icons.settings),
                                label: const Text('Open Settings'),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                )
              : Stack(
                  fit: StackFit.expand,
                  children: [
                    MobileScanner(
                      controller: _controller!,
                      fit: BoxFit.cover,
                      onDetect: (BarcodeCapture capture) {
                        if (_handled) return;
                        for (final barcode in capture.barcodes) {
                          final raw = barcode.rawValue?.trim();
                          if (raw != null && raw.isNotEmpty) {
                            _handled = true;
                            Navigator.of(context).pop(raw);
                            break;
                          }
                        }
                      },
                      errorBuilder: (ctx, error, child) {
                        return Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.videocam_off_outlined,
                                  size: 48,
                                  color: theme.colorScheme.error,
                                ),
                                const SizedBox(height: 12),
                                Text(
                                  'Camera error (${error.errorCode.name}). Tap Restart Camera to reinitialize.',
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(color: Colors.white),
                                ),
                                const SizedBox(height: 14),
                                FilledButton.icon(
                                  onPressed: _restartScanner,
                                  icon: const Icon(Icons.refresh),
                                  label: const Text('Restart Camera'),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                    IgnorePointer(
                      child: Center(
                        child: Container(
                          width: 240,
                          height: 240,
                          decoration: BoxDecoration(
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.92),
                              width: 3,
                            ),
                            borderRadius: BorderRadius.circular(20),
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      left: 24,
                      right: 24,
                      bottom: 36,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.65),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: const Text(
                          'Align the friend\'s MeshChat QR card inside the frame',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: Colors.white),
                        ),
                      ),
                    ),
                  ],
                ),
    );
  }
}
