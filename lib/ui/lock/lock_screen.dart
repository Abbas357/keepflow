import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../services/cloud_sync.dart';
import '../../services/files.dart';
import '../../services/phone_check.dart';
import '../../state/app_controller.dart';
import '../navigation/app_menu.dart' show BrandMark;
import '../navigation/profile_footer.dart' show unsentWords;
import '../widgets/common.dart';
import 'lock_actions.dart';
import 'pin_check.dart';

/// All there is to see of KeepFlow while it is locked.
class LockScreen extends StatefulWidget {
  /// Closes every open note, before what is on the device goes.
  final Future<void> Function() beforeErase;

  const LockScreen({super.key, required this.beforeErase});

  @override
  State<LockScreen> createState() => _LockScreenState();
}

class _LockScreenState extends State<LockScreen> {
  late final _app = context.read<AppController>();
  late final AppLifecycleListener _life;
  bool _missing = false;
  bool _wentAway = false;
  bool _erasing = false;
  String? _trouble;

  @override
  void initState() {
    super.initState();
    _life = AppLifecycleListener(
      onStateChange: (s) {
        // The phone's own check may take the whole screen: coming back from that asks for nothing.
        if (s == AppLifecycleState.hidden && !_app.lock.checking) _wentAway = true;
        if (s != AppLifecycleState.resumed || !_wentAway) return;
        _wentAway = false;
        unawaited(_askPhone());
      },
    );
    WidgetsBinding.instance.addPostFrameCallback((_) => _askPhone());
  }

  @override
  void dispose() {
    _life.dispose();
    super.dispose();
  }

  Future<void> _askPhone() async {
    final lock = _app.lock;
    final state = WidgetsBinding.instance.lifecycleState;
    if (!mounted || !lock.byPhone || lock.checking || !lock.locked) return;
    if (state != null && state != AppLifecycleState.resumed) return setState(() => _wentAway = true);
    await lock.check(() async {
      final answer = await PhoneCheck.ask('To open KeepFlow');
      if (mounted) setState(() => _missing = answer == PhoneAnswer.missing);
      return answer == PhoneAnswer.passed;
    });
  }

  Future<void> _forgotten() async {
    final cloud = context.read<CloudSync?>();
    final signedIn = _app.settings.cloudUserId != null && cloud != null;
    if (signedIn) {
      final files = context.read<Files?>();
      final lost = unsentWords(await cloud.unsaved(), files);
      if (!mounted) return;
      final ok = await confirm(
        context,
        title: 'Erase this device and sign in again?',
        message:
            'The copy of your notes on this device and the PIN are removed, and you are signed out. '
            'Your notes stay in the cloud and come back when you sign in again.$lost',
        confirmLabel: 'Erase this device',
      );
      if (!ok) return;
    } else if (await showDialog<bool>(context: context, builder: (_) => const _EraseForGood()) != true) {
      return;
    }
    if (!mounted) return;
    setState(() {
      _erasing = true;
      _trouble = null;
    });
    // Signing out sends the last changes first, which a bad connection can hold up for long.
    final slow = Timer(const Duration(seconds: 15), () {
      if (mounted) setState(() => _trouble = 'Still sending your last changes. Without internet it goes on by itself.');
    });
    try {
      await widget.beforeErase();
      if (!mounted) return;
      signedIn ? await cloud.signOut() : await eraseDevice(context);
      await _app.settings.clearSearches();
      // Last, so the notes are gone before anything opens.
      await _app.lock.removePin();
    } on Object catch (e) {
      debugPrint('KeepFlow: this device was not erased (${e.runtimeType})');
      if (mounted) setState(() => _trouble = 'That did not work. Try again.');
    } finally {
      slow.cancel();
      if (mounted) setState(() => _erasing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final lock = _app.lock;
    return Material(
      color: Theme.of(context).scaffoldBackgroundColor,
      child: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
            child: Column(
              children: [
                const BrandMark(size: 64),
                const SizedBox(height: 16),
                Semantics(
                  header: true,
                  child: Text('KeepFlow is locked', style: t.titleLarge, textAlign: TextAlign.center),
                ),
                const SizedBox(height: 4),
                Text(
                  _erasing
                      ? 'Erasing this device'
                      : lock.byPhone
                      ? 'Unlock it the way you unlock your phone'
                      : 'Enter your PIN',
                  style: t.bodyMedium?.copyWith(color: context.tone.muted),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 20),
                if (_trouble case final words?)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 16),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 340),
                      child: Text(words, textAlign: TextAlign.center, style: t.bodyMedium),
                    ),
                  ),
                if (_erasing)
                  const CircularProgressIndicator()
                else if (lock.byPhone) ...[
                  FilledButton.icon(
                    onPressed: _askPhone,
                    icon: const Icon(Icons.lock_open_rounded),
                    label: const Text('Unlock'),
                  ),
                  if (_missing)
                    Padding(
                      padding: const EdgeInsets.only(top: 16),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 340),
                        child: Text(noScreenLock, textAlign: TextAlign.center, style: t.bodyMedium),
                      ),
                    ),
                ] else ...[
                  PinCheck(lock: lock, onPassed: () => unawaited(lock.check(() async => true))),
                  TextButton(onPressed: _forgotten, child: const Text('Forgotten your PIN?')),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Signed out, nothing brings the notes back but a backup file: the person types a word, so no slip does it.
class _EraseForGood extends StatefulWidget {
  const _EraseForGood();

  @override
  State<_EraseForGood> createState() => _EraseForGoodState();
}

class _EraseForGoodState extends State<_EraseForGood> {
  static const _word = 'ERASE';
  final _typed = TextEditingController();

  @override
  void dispose() {
    _typed.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Nobody can open it without the PIN'),
    content: SizedBox(
      width: 400,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'You are not signed in, so your notes are on this device only. To use KeepFlow here again, erase '
              'everything on this device. Only a backup file you saved can bring your notes back.',
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _typed,
              autocorrect: false,
              textCapitalization: TextCapitalization.characters,
              decoration: const InputDecoration(labelText: 'Type $_word', helperText: 'To go on'),
              onChanged: (_) => setState(() {}),
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
      FilledButton(
        style: FilledButton.styleFrom(
          backgroundColor: AppTheme.errorColor,
          foregroundColor: Colors.white,
          minimumSize: const Size(88, 44),
        ),
        onPressed: _typed.text.trim().toUpperCase() == _word ? () => Navigator.pop(context, true) : null,
        child: const Text('Erase everything'),
      ),
    ],
  );
}
