import 'package:flutter/material.dart';
import '../../state/app_controller.dart';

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

  @override
  void dispose() {
    _displayCtrl.dispose();
    _userCtrl.dispose();
    _passCtrl.dispose();
    super.dispose();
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
                                  'Wi-Fi Direct & mDNS • Zero Internet • Zero Bluetooth',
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
                        TextField(
                          controller: _displayCtrl,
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
