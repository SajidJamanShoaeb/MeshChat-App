import 'package:flutter/material.dart';

import '../../state/app_controller.dart';
import '../widgets/user_avatar.dart';

class AppLockScreen extends StatefulWidget {
  final AppController controller;
  const AppLockScreen({super.key, required this.controller});

  @override
  State<AppLockScreen> createState() => _AppLockScreenState();
}

class _AppLockScreenState extends State<AppLockScreen> {
  final TextEditingController _passwordCtrl = TextEditingController();
  String _pin = '';
  bool _passwordMode = false;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _passwordMode = !widget.controller.settings.hasAppPin;
    if (widget.controller.settings.biometricLockEnabled) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _tryBiometric();
      });
    }
  }

  @override
  void dispose() {
    _passwordCtrl.dispose();
    super.dispose();
  }

  Future<void> _tryBiometric() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final ok = await widget.controller.unlockWithBiometrics();
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (!ok) {
        _error = 'Biometric check canceled or unavailable. Enter PIN or password.';
      }
    });
  }

  Future<void> _appendDigit(String digit) async {
    if (_busy || _pin.length >= 4) return;
    final next = '$_pin$digit';
    setState(() {
      _pin = next;
      _error = null;
    });
    if (next.length == 4) {
      setState(() => _busy = true);
      final ok = await widget.controller.unlockWithPin(next);
      if (!mounted) return;
      if (!ok) {
        setState(() {
          _pin = '';
          _busy = false;
          _error = 'Incorrect 4-digit PIN. Try again.';
        });
      }
    }
  }

  void _backspace() {
    if (_busy || _pin.isEmpty) return;
    setState(() {
      _pin = _pin.substring(0, _pin.length - 1);
      _error = null;
    });
  }

  Future<void> _submitPassword() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final ok = await widget.controller.unlockWithPassword(_passwordCtrl.text);
    if (!mounted) return;
    if (!ok) {
      setState(() {
        _busy = false;
        _error = 'Incorrect account password.';
      });
    }
  }

  Widget _buildKeyButton(
    BuildContext context, {
    required String label,
    VoidCallback? onPressed,
    IconData? icon,
  }) {
    final theme = Theme.of(context);
    return SizedBox(
      width: 72,
      height: 58,
      child: Material(
        color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.7),
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: _busy ? null : onPressed,
          child: Center(
            child: icon != null
                ? Icon(icon, size: 22)
                : Text(
                    label,
                    style: theme.textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final account = widget.controller.account;
    final settings = widget.controller.settings;
    final theme = Theme.of(context);

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 380),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Stack(
                        alignment: Alignment.bottomRight,
                        children: [
                          UserAvatar(
                            displayName: account?.displayName ?? 'M',
                            avatarBase64: account?.avatarBase64 ?? '',
                            radius: 34,
                          ),
                          CircleAvatar(
                            radius: 13,
                            backgroundColor: theme.colorScheme.primary,
                            child: const Icon(
                              Icons.lock,
                              size: 14,
                              color: Colors.white,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Text(
                        'MeshChat Locked',
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${account?.displayName ?? ""} (@${account?.username ?? ""})',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 20),
                      if (!_passwordMode && settings.hasAppPin) ...[
                        const Text('Enter 4-Digit Security PIN'),
                        const SizedBox(height: 12),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: List.generate(4, (i) {
                            final filled = i < _pin.length;
                            return Container(
                              margin: const EdgeInsets.symmetric(horizontal: 8),
                              width: 16,
                              height: 16,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: filled
                                    ? theme.colorScheme.primary
                                    : Colors.transparent,
                                border: Border.all(
                                  color: filled
                                      ? theme.colorScheme.primary
                                      : theme.colorScheme.outline,
                                  width: 2,
                                ),
                              ),
                            );
                          }),
                        ),
                        const SizedBox(height: 18),
                        for (final row in const [
                          ['1', '2', '3'],
                          ['4', '5', '6'],
                          ['7', '8', '9'],
                        ]) ...[
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                            children: row
                                .map(
                                  (d) => _buildKeyButton(
                                    context,
                                    label: d,
                                    onPressed: () => _appendDigit(d),
                                  ),
                                )
                                .toList(),
                          ),
                          const SizedBox(height: 10),
                        ],
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                          children: [
                            settings.biometricLockEnabled
                                ? _buildKeyButton(
                                    context,
                                    label: '',
                                    icon: Icons.fingerprint,
                                    onPressed: _tryBiometric,
                                  )
                                : const SizedBox(width: 72, height: 58),
                            _buildKeyButton(
                              context,
                              label: '0',
                              onPressed: () => _appendDigit('0'),
                            ),
                            _buildKeyButton(
                              context,
                              label: '',
                              icon: Icons.backspace_outlined,
                              onPressed: _backspace,
                            ),
                          ],
                        ),
                      ] else ...[
                        TextField(
                          controller: _passwordCtrl,
                          obscureText: true,
                          autofocus: true,
                          onSubmitted: (_) => _submitPassword(),
                          decoration: const InputDecoration(
                            labelText: 'Account Password',
                            prefixIcon: Icon(Icons.password),
                          ),
                        ),
                        const SizedBox(height: 12),
                        SizedBox(
                          width: double.infinity,
                          child: FilledButton.icon(
                            onPressed: _busy ? null : _submitPassword,
                            icon: const Icon(Icons.lock_open),
                            label: const Text('Unlock MeshChat'),
                          ),
                        ),
                      ],
                      if (_error != null) ...[
                        const SizedBox(height: 12),
                        Text(
                          _error!,
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.error,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                      const SizedBox(height: 14),
                      Wrap(
                        alignment: WrapAlignment.center,
                        spacing: 8,
                        children: [
                          if (settings.biometricLockEnabled && _passwordMode)
                            TextButton.icon(
                              onPressed: _tryBiometric,
                              icon: const Icon(Icons.fingerprint, size: 18),
                              label: const Text('Biometric'),
                            ),
                          if (settings.hasAppPin)
                            TextButton(
                              onPressed: () => setState(() {
                                _passwordMode = !_passwordMode;
                                _error = null;
                                _pin = '';
                              }),
                              child: Text(
                                _passwordMode
                                    ? 'Use 4-Digit PIN'
                                    : 'Use Account Password',
                              ),
                            ),
                          TextButton(
                            onPressed: widget.controller.logout,
                            child: const Text('Log Out'),
                          ),
                        ],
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
