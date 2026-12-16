import 'dart:io';
import 'package:flutter/material.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart';

import 'core/theme/app_theme.dart';
import 'state/app_controller.dart';
import 'ui/screens/app_lock_screen.dart';
import 'ui/screens/auth_screen.dart';
import 'ui/screens/home_shell.dart';
import 'ui/widgets/silent_relay_onboarding_dialog.dart';
import 'ui/widgets/welcome_onboarding_dialog.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  if (Platform.isLinux || Platform.isWindows || Platform.isMacOS) {
    try {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
    } catch (_) {}
  }

  final controller = AppController();
  await controller.initialize();

  if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
    try {
      await windowManager.ensureInitialized();
      const options = WindowOptions(
        size: Size(1120, 740),
        minimumSize: Size(640, 520),
        title: 'MeshChat • Offline Wi-Fi Mesh',
      );
      await windowManager.waitUntilReadyToShow(options, () async {
        await windowManager.show();
        await windowManager.focus();
      });
      if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
        await windowManager.setPreventClose(true);
      }
    } catch (_) {}
  }

  runApp(MeshChatRootApp(controller: controller));
}

class MeshChatRootApp extends StatefulWidget {
  final AppController controller;
  const MeshChatRootApp({super.key, required this.controller});

  @override
  State<MeshChatRootApp> createState() => _MeshChatRootAppState();
}

class _MeshChatRootAppState extends State<MeshChatRootApp>
    with WidgetsBindingObserver, WindowListener, TrayListener {
  final GlobalKey<NavigatorState> _navKey = GlobalKey<NavigatorState>();
  bool _firstLaunchDialogOpen = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.controller.addListener(_onChanged);
    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      windowManager.addListener(this);
    }
    if (Platform.isWindows) {
      trayManager.addListener(this);
      _initSystemTray();
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _maybeShowFirstLaunchRelayDialog();
    });
  }

  Future<void> _maybeShowFirstLaunchRelayDialog() async {
    if (!mounted || _firstLaunchDialogOpen) return;
    final needsWelcome = widget.controller.shouldShowWelcomeOnboarding;
    final needsRelay = Platform.isAndroid &&
        widget.controller.shouldShowFirstLaunchRelayPrompt;
    if (!needsWelcome && !needsRelay) return;

    final navCtx = _navKey.currentContext;
    if (navCtx == null) return;
    _firstLaunchDialogOpen = true;
    try {
      if (widget.controller.shouldShowWelcomeOnboarding && navCtx.mounted) {
        await showDialog<void>(
          context: navCtx,
          barrierDismissible: false,
          builder: (_) => WelcomeOnboardingDialog(
            controller: widget.controller,
          ),
        );
      }
      if (mounted &&
          Platform.isAndroid &&
          widget.controller.shouldShowFirstLaunchRelayPrompt &&
          navCtx.mounted) {
        await showDialog<void>(
          context: navCtx,
          barrierDismissible: false,
          builder: (_) => SilentRelayOnboardingDialog(
            controller: widget.controller,
          ),
        );
      }
    } finally {
      _firstLaunchDialogOpen = false;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.controller.removeListener(_onChanged);
    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      windowManager.removeListener(this);
    }
    if (Platform.isWindows) {
      trayManager.removeListener(this);
    }
    super.dispose();
  }

  Future<void> _initSystemTray() async {
    try {
      await trayManager.setToolTip('MeshChat • Offline Wi-Fi Mesh');
      await trayManager.setContextMenu(
        Menu(
          items: [
            MenuItem(key: 'show_window', label: 'Open MeshChat'),
            MenuItem(key: 'exit_app', label: 'Exit & Stop Mesh'),
          ],
        ),
      );
    } catch (_) {}
  }

  void _onChanged() {
    if (mounted) {
      setState(() {});
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _maybeShowFirstLaunchRelayDialog();
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      widget.controller.setAppForeground(true);
    } else if (state == AppLifecycleState.paused) {
      widget.controller.setAppForeground(false);
    } else if (state == AppLifecycleState.detached) {
      widget.controller.onAppDetached();
    }
  }

  @override
  Future<void> onWindowClose() async {
    if (Platform.isWindows &&
        widget.controller.settings.windowsMinimizeToTray) {
      await windowManager.hide();
    } else {
      try {
        await widget.controller.meshEngine
            .stopMesh()
            .timeout(const Duration(milliseconds: 800));
      } catch (_) {}
      await windowManager.destroy();
    }
  }

  @override
  Future<void> onTrayIconMouseDown() async {
    await windowManager.show();
    await windowManager.focus();
  }

  @override
  Future<void> onTrayMenuItemClick(MenuItem menuItem) async {
    if (menuItem.key == 'show_window') {
      await windowManager.show();
      await windowManager.focus();
    } else if (menuItem.key == 'exit_app') {
      try {
        await widget.controller.meshEngine
            .stopMesh()
            .timeout(const Duration(milliseconds: 800));
      } catch (_) {}
      await windowManager.destroy();
    }
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: _navKey,
      title: 'MeshChat',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: widget.controller.themeMode,
      home: widget.controller.account == null
          ? AuthScreen(controller: widget.controller)
          : widget.controller.isAppLocked
              ? AppLockScreen(controller: widget.controller)
              : HomeShell(controller: widget.controller),
    );
  }
}
