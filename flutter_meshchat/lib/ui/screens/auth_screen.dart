import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import '../../core/media/image_compression_service.dart';
import '../../state/app_controller.dart';
import '../widgets/user_avatar.dart';

class AuthScreen extends StatefulWidget {
  final AppController controller;
  const AuthScreen({super.key, required this.controller});

  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  bool _isRegister = true;
  final _displayCtrl = TextEditingController();
  final _userCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  final _picker = ImagePicker();
  String _avatarBase64 = '';

  @override
  void dispose() {
    _displayCtrl.dispose();
    _userCtrl.dispose();
    _passCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickProfilePhoto() async {
    final picked = await _picker.pickImage(source: ImageSource.gallery);
    if (picked == null) return;
    final b64 = await ImageCompressionService.compressAvatarToBase64(picked.path);
    if (b64 != null && mounted) {
      setState(() => _avatarBase64 = b64);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ctrl = widget.controller;

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          CircleAvatar(
                            radius: 26,
                            backgroundColor: theme.colorScheme.primaryContainer,
                            child: Icon(
                              Icons.wifi_tethering,
                              color: theme.colorScheme.onPrimaryContainer,
                              size: 28,
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'MeshChat Offline',
                                  style: theme.textTheme.headlineSmall?.copyWith(
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                Text(
                                  'Wi-Fi Direct, Hotspot & BLE • Zero Internet',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: theme.colorScheme.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 20),
                      SegmentedButton<bool>(
                        segments: const [
                          ButtonSegment(value: true, label: Text('Create Account')),
                          ButtonSegment(value: false, label: Text('Sign In')),
                        ],
                        selected: {_isRegister},
                        onSelectionChanged: (val) =>
                            setState(() => _isRegister = val.first),
                      ),
                      const SizedBox(height: 18),
                      if (_isRegister) ...[
                        Row(
                          children: [
                            InkWell(
                              onTap: _pickProfilePhoto,
                              borderRadius: BorderRadius.circular(32),
                              child: UserAvatar(
                                displayName: _displayCtrl.text.isNotEmpty
                                    ? _displayCtrl.text
                                    : 'M',
                                avatarBase64: _avatarBase64,
                                radius: 28,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Row(
                                children: [
                                  OutlinedButton.icon(
                                    onPressed: _pickProfilePhoto,
                                    icon: const Icon(Icons.add_a_photo_outlined, size: 18),
                                    label: Text(
                                      _avatarBase64.isEmpty
                                          ? 'Optional Photo'
                                          : 'Change Photo',
                                    ),
                                  ),
                                  if (_avatarBase64.isNotEmpty) ...[
                                    const SizedBox(width: 6),
                                    IconButton(
                                      tooltip: 'Clear photo',
                                      onPressed: () =>
                                          setState(() => _avatarBase64 = ''),
                                      icon: const Icon(Icons.close),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        TextField(
                          controller: _displayCtrl,
                          onChanged: (_) => setState(() {}),
                          decoration: const InputDecoration(
                            labelText: 'Display Name',
                            prefixIcon: Icon(Icons.badge_outlined),
                          ),
                        ),
                        const SizedBox(height: 12),
                      ],
                      TextField(
                        controller: _userCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Unique Username / ID',
                          prefixText: '@',
                          prefixIcon: Icon(Icons.alternate_email),
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _passCtrl,
                        obscureText: true,
                        decoration: const InputDecoration(
                          labelText: 'Local Password (PBKDF2-SHA256)',
                          prefixIcon: Icon(Icons.lock_outline),
                        ),
                      ),
                      if (ctrl.authError != null) ...[
                        const SizedBox(height: 12),
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: theme.colorScheme.errorContainer,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            ctrl.authError!,
                            style: TextStyle(color: theme.colorScheme.onErrorContainer),
                          ),
                        ),
                      ],
                      const SizedBox(height: 20),
                      FilledButton.icon(
                        onPressed: ctrl.isBusy
                            ? null
                            : () {
                                if (_isRegister) {
                                  ctrl.register(
                                    displayName: _displayCtrl.text,
                                    username: _userCtrl.text,
                                    password: _passCtrl.text,
                                    avatarBase64: _avatarBase64,
                                  );
                                } else {
                                  ctrl.login(
                                    username: _userCtrl.text,
                                    password: _passCtrl.text,
                                  );
                                }
                              },
                        icon: Icon(_isRegister ? Icons.person_add : Icons.login),
                        label: Text(
                          ctrl.isBusy
                              ? 'Creating X25519 Offline Identity...'
                              : (_isRegister
                                  ? 'Create Offline Account'
                                  : 'Unlock Local Account'),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        'Stored purely offline in local SQLite on this device.',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
