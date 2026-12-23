import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import 'core/routing/app_router.dart';
import 'core/theme/app_theme.dart';
import 'services/capture.dart';
import 'services/capture_io.dart' if (dart.library.js_interop) 'services/capture_web.dart';
import 'services/cloud_sync.dart';
import 'services/update_check.dart';
import 'state/app_controller.dart';
import 'state/settings_controller.dart';
import 'ui/lock/lock_gate.dart';
import 'ui/welcome/welcome_dialog.dart';

class KeepFlowApp extends StatefulWidget {
  final String initialLocation;

  const KeepFlowApp({super.key, this.initialLocation = Routes.home});

  @override
  State<KeepFlowApp> createState() => _KeepFlowAppState();
}

class _KeepFlowAppState extends State<KeepFlowApp> {
  late final AppController _app = context.read<AppController>();
  late final SettingsController _settings = context.read<SettingsController>();
  late final CloudSync? _cloud = context.read<CloudSync?>();
  late final GoRouter _router = buildRouter(_app, initialLocation: widget.initialLocation, shell: _shell);
  final _shell = GlobalKey<NavigatorState>();
  bool _welcomeChecked = false;
  final _messenger = GlobalKey<ScaffoldMessengerState>();
  late final _updates = UpdateCheck(_offerReload);

  @override
  void initState() {
    super.initState();
    _updates.start();
    _cloud?.addListener(_offerPendingJoin);
    _cloud?.onOpenAccount = _openCategory;
    _app.moveFailed.addListener(_sayMoveFailed);
    _app.noticeOpened.addListener(_openFromNotice);
    _openFromNotice();
    listenForCapture(_onCapture);
    _router.routerDelegate.addListener(_queueWelcome);
    _queueWelcome();
  }

  @override
  void dispose() {
    _updates.dispose();
    _cloud?.removeListener(_offerPendingJoin);
    _cloud?.onOpenAccount = null;
    _app.moveFailed.removeListener(_sayMoveFailed);
    _app.noticeOpened.removeListener(_openFromNotice);
    _router.routerDelegate.removeListener(_queueWelcome);
    _router.dispose();
    super.dispose();
  }

  void _queueWelcome() {
    if (_welcomeChecked) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => _welcomeOnFirstOpen());
  }

  void _welcomeOnFirstOpen() {
    if (_welcomeChecked || !mounted) return;
    final path = _router.routerDelegate.currentConfiguration.uri.path;
    final context = _router.routerDelegate.navigatorKey.currentContext;
    if (path.isEmpty || context == null) return;
    _welcomeChecked = true;
    _router.routerDelegate.removeListener(_queueWelcome);
    if (_settings.onboarded) return;
    if ((_cloud?.signedIn ?? false) || _settings.name.trim().isNotEmpty) {
      _settings.setOnboarded();
      return;
    }
    if (Routes.isPlace(path)) showWelcome(context);
  }

  /// A tap on a reminder's notice: its note, at its line. The notice of many opens the Reminders page.
  void _openFromNotice() {
    final asked = _app.noticeOpened.value;
    if (asked == null) return;
    _app.noticeOpened.value = null;
    final (note, line) = asked;
    _router.go(note.isEmpty ? Routes.reminders : Routes.reminder(note, line));
  }

  /// Another app shared something, or a shortcut of the icon was used, while the app runs.
  void _onCapture(String what) {
    if (what != 'share') return _router.go(Routes.forCapture(what));
    final on = _router.routerDelegate.currentConfiguration;
    // Pushed, so what is open under it is there again after.
    if (on.isNotEmpty && on.last.matchedLocation == Routes.capture) {
      sharedAgain.value++;
    } else {
      unawaited(_router.push<void>(Routes.capture));
    }
  }

  void _sayMoveFailed() {
    final what = _app.moveFailed.value;
    if (what == null) return;
    _app.moveFailed.value = null;
    _messenger.currentState?.showSnackBar(SnackBar(content: Text(what), duration: const Duration(seconds: 8)));
  }

  void _openCategory(String id) => _router.go(Routes.category(id));

  /// On the web the Google round trip lands on the start page, so a scanned invitation opens again once signed in.
  void _offerPendingJoin() {
    if (!(_cloud?.signedIn ?? false)) return;
    if (_settings.pendingDeleteAccount) {
      _settings.setPendingDeleteAccount(false);
      _router.go(Routes.deleteAccount);
      return;
    }
    final code = _settings.pendingJoin;
    if (code == null) return;
    _settings.setPendingJoin(null);
    _router.go(Routes.join(code));
  }

  void _offerReload() {
    _messenger.currentState?.showSnackBar(
      const SnackBar(
        content: Text('A new version of KeepFlow is ready'),
        duration: Duration(days: 1),
        action: SnackBarAction(label: 'Reload', onPressed: UpdateCheck.reload),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final mode = context.select<SettingsController, ThemeMode>((s) => s.themeMode);
    return MaterialApp.router(
      title: 'KeepFlow',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme,
      darkTheme: AppTheme.darkTheme,
      themeMode: mode,
      routerConfig: _router,
      scaffoldMessengerKey: _messenger,
      builder: (_, child) => LockGate(
        navigators: [_router.routerDelegate.navigatorKey, _shell],
        goHome: () => _router.go(Routes.home),
        child: child ?? const SizedBox.shrink(),
      ),
    );
  }
}
