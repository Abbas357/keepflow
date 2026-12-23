import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../services/screen_guard_io.dart' if (dart.library.js_interop) '../../services/screen_guard_web.dart';
import '../../state/app_controller.dart';
import 'lock_screen.dart';

/// Stands over the whole app, dialogs and all: the lock screen while it is locked, and an empty card while it is out
/// of sight, for the app switcher. What is under it keeps its place, and is neither drawn nor read out.
class LockGate extends StatefulWidget {
  final Widget child;

  /// What may show a private note above its page: dialogs, sheets and the viewer close when private notes do.
  final List<GlobalKey<NavigatorState>> navigators;

  /// Goes to a fresh Home, which closes every note that is open.
  final VoidCallback goHome;

  const LockGate({super.key, required this.child, required this.navigators, required this.goHome});

  @override
  State<LockGate> createState() => _LockGateState();
}

class _LockGateState extends State<LockGate> with WidgetsBindingObserver {
  late final _lock = context.read<AppController>().lock;
  final _locked = GlobalKey<NavigatorState>();
  late final AppLifecycleListener _life;
  bool _covered = false;
  bool _away = false;
  bool _secure = false;
  Timer? _closing;
  bool _emptying = false;
  late bool _wasLocked = _lock.locked;
  late bool _wasOpen = _lock.open;
  FocusNode? _focus;

  @override
  void initState() {
    super.initState();
    _life = AppLifecycleListener(onStateChange: _onState);
    // Before the router's own, so the phone's back button is heard here first.
    WidgetsBinding.instance.addObserver(this);
    _lock.addListener(_onLock);
    _mark();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _lock.removeListener(_onLock);
    _life.dispose();
    _closing?.cancel();
    super.dispose();
  }

  /// Back on the lock screen leaves the app, and never goes back on the pages under it.
  @override
  Future<bool> didPopRoute() async {
    if (!_lock.locked) return false;
    if (!(await _locked.currentState?.maybePop() ?? false)) await SystemNavigator.pop();
    return true;
  }

  void _onState(AppLifecycleState s) {
    if (s == AppLifecycleState.detached) return;
    // A browser may say that a tab lost the focus after it was hidden: that is not coming back.
    if (kIsWeb && _away && s == AppLifecycleState.inactive) return;
    final away = s == AppLifecycleState.hidden || s == AppLifecycleState.paused;
    if (away && !_away) {
      _lock.leave();
      if (_lock.guards) curtain(true, Theme.of(context).scaffoldBackgroundColor.toARGB32());
    } else if (!away && _away) {
      _lock.back();
      unawaited(_lift());
    }
    _away = away;
    // An iPhone takes its picture for the switcher a moment after this.
    final soon = s == AppLifecycleState.inactive && !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;
    _cover(_lock.guards && (away || soon));
  }

  Future<void> _lift() async {
    if (kIsWeb) await _lock.readAgain();
    WidgetsBinding.instance.addPostFrameCallback((_) => curtain(false, 0));
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _cover(bool on) {
    if (on == _covered) return;
    setState(() => _covered = on);
    // Out of sight no frame is drawn unless it is asked for.
    if (on && _away) SchedulerBinding.instance.scheduleForcedFrame();
  }

  void _onLock() {
    _mark();
    if (_lock.locked && !_wasLocked) {
      _focus = FocusManager.instance.primaryFocus;
    } else if (!_lock.locked && _wasLocked) {
      // The line that was being typed in, if it is still there.
      final focus = _focus;
      _focus = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (focus?.context?.mounted ?? false) focus!.requestFocus();
      });
    }
    if (_wasOpen && !_lock.open && _lock.telling.isNotEmpty) _closeOver();
    _wasLocked = _lock.locked;
    _wasOpen = _lock.open;
    if (mounted) setState(() {});
  }

  void _closeOver() {
    var closed = false;
    for (final n in widget.navigators) {
      n.currentState?.popUntil((r) {
        final page = r.settings is Page || r.isFirst;
        closed |= !page;
        return page;
      });
    }
    if (!closed) return;
    // They go with an animation, which nobody is to read.
    _closing?.cancel();
    _closing = Timer(const Duration(milliseconds: 400), () => setState(() => _closing = null));
  }

  /// Closes every note before the device is erased: one left open under the lock would still have its words.
  Future<void> _empty() async {
    setState(() => _emptying = true);
    _closeOver();
    widget.goHome();
    // The pages leave with an animation, and an editor writes what it still holds as it goes.
    await Future<void>.delayed(const Duration(milliseconds: 700));
    if (mounted) setState(() => _emptying = false);
  }

  void _mark() {
    if (_secure == _lock.guards) return;
    _secure = _lock.guards;
    unawaited(secureWindow(_secure));
  }

  @override
  Widget build(BuildContext context) {
    final locked = _lock.locked;
    final covered = _covered || _closing != null;
    final hidden = locked || covered;
    return Stack(
      fit: StackFit.expand,
      children: [
        ExcludeFocus(
          excluding: locked,
          child: Offstage(
            offstage: hidden,
            child: TickerMode(enabled: !hidden || _emptying, child: widget.child),
          ),
        ),
        if (locked)
          Navigator(
            key: _locked,
            onGenerateRoute: (_) => PageRouteBuilder<void>(pageBuilder: (_, _, _) => LockScreen(beforeErase: _empty)),
          ),
        if (covered) ColoredBox(color: Theme.of(context).scaffoldBackgroundColor),
      ],
    );
  }
}
