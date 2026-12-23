import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../data/models/models.dart';
import '../../services/files.dart';
import '../../services/phone_check.dart';
import '../../state/app_controller.dart';
import '../../state/app_lock.dart';
import '../widgets/common.dart';
import 'pin_check.dart';
import 'pin_pad.dart';

const noScreenLock =
    'This phone has no screen lock. Set one up in the settings of the phone first: KeepFlow asks for it.';

/// Asks who it is: the phone's own check, or the PIN, which is set up first where there is none. True once passed.
Future<bool> passCheck(BuildContext context, {required String reason, String action = 'Go on'}) async {
  final lock = context.read<AppController>().lock;
  // A PIN set in another tab is asked for here, not set anew.
  if (!lock.byPhone) await lock.readAgain();
  if (!context.mounted || lock.locked) return false;
  return await lock.check(() async {
    if (lock.byPhone) {
      final answer = await PhoneCheck.ask(reason);
      if (answer == PhoneAnswer.missing && context.mounted) toast(context, noScreenLock);
      return answer == PhoneAnswer.passed;
    }
    return lock.hasPin ? await _askPin(context, lock, reason, action) : await setUpPin(context);
  });
}

/// True when private notes are open, after asking where they are not.
Future<bool> openPrivate(BuildContext context, {String reason = 'To open private notes'}) async {
  final lock = context.read<AppController>().lock;
  if (lock.open) return true;
  if (!await passCheck(context, reason: reason, action: 'Open')) return false;
  lock.openPrivate();
  return true;
}

/// For what shows or sends the words of [n]: at once for a note that is not private.
Future<bool> mayRead(BuildContext context, Note n) async => !n.private || await openPrivate(context);

/// Private from now on, or no more: after the check, so nobody hides a note behind a check they cannot pass.
Future<void> togglePrivate(BuildContext context, Note n) async {
  final app = context.read<AppController>();
  final messenger = ScaffoldMessenger.of(context);
  final private = !n.private;
  final shared = app.tree.account(n.accountId)?.sharedLook ?? false;
  if (!await openPrivate(context, reason: private ? 'To make a note private' : 'To open private notes')) return;
  await app.setPrivate(n, private);
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(
          private
              ? 'This note is private now${shared ? ', for everyone who shares it' : ''}'
              : 'This note is no longer private${shared ? ', for anyone who shares it' : ''}',
        ),
        duration: const Duration(seconds: 6),
        action: SnackBarAction(
          label: 'Undo',
          onPressed: () {
            // Whoever sees this after private notes have closed was not checked.
            if (!private || app.lock.open) unawaited(app.setPrivate(n, !private));
          },
        ),
      ),
    );
}

Future<bool> _dialog(BuildContext context, Widget Function(BuildContext context) body) async =>
    await showDialog<bool>(
      context: context,
      builder: (ctx) => Dialog(
        clipBehavior: Clip.antiAlias,
        insetPadding: const EdgeInsets.all(16),
        child: SizedBox(
          width: 344,
          child: SingleChildScrollView(padding: const EdgeInsets.fromLTRB(20, 20, 20, 12), child: body(ctx)),
        ),
      ),
    ) ??
    false;

Future<bool> _askPin(BuildContext context, AppLock lock, String reason, String action) => _dialog(
  context,
  (ctx) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      Text('Enter your PIN', style: Theme.of(ctx).textTheme.titleLarge),
      const SizedBox(height: 4),
      Text(reason, textAlign: TextAlign.center, style: Theme.of(ctx).textTheme.bodyMedium),
      const SizedBox(height: 12),
      PinCheck(lock: lock, action: action, onPassed: () => Navigator.of(ctx).pop(true)),
      Align(
        alignment: AlignmentDirectional.centerEnd,
        child: TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancel')),
      ),
    ],
  ),
);

/// A new PIN, typed twice. True once it is kept.
Future<bool> setUpPin(BuildContext context) => _dialog(context, (_) => const _NewPin());

class _NewPin extends StatefulWidget {
  const _NewPin();

  @override
  State<_NewPin> createState() => _NewPinState();
}

class _NewPinState extends State<_NewPin> {
  /// Another tab may set one while this one asks: that one stays.
  late final String? _had;
  String? _first;
  bool _differed = false;

  @override
  void initState() {
    super.initState();
    _had = context.read<AppController>().settings.pinHash;
  }

  Future<void> _typed(String pin) async {
    final first = _first;
    if (first == null) return setState(() => _first = pin);
    if (first != pin) {
      return setState(() {
        _first = null;
        _differed = true;
      });
    }
    final lock = context.read<AppController>().lock;
    await lock.readAgain();
    final same = lock.settings.pinHash == _had;
    if (same) await lock.setPin(pin);
    if (mounted) Navigator.of(context).pop(same);
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final signedIn = context.read<AppController>().settings.cloudUserId != null;
    final again = _first != null;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(again ? 'Type the PIN again' : 'Choose a PIN', style: t.titleLarge),
        const SizedBox(height: 4),
        Text(
          again
              ? 'The same digits once more.'
              : '${_differed ? 'The two were not the same. ' : ''}'
                    '${AppLock.pinMin} to ${AppLock.pinMax} digits. It stays on this device.',
          textAlign: TextAlign.center,
          style: t.bodyMedium,
        ),
        const SizedBox(height: 12),
        PinPad(key: ValueKey(again), action: again ? 'Keep this PIN' : 'Next', onDone: _typed),
        const SizedBox(height: 12),
        Text(
          signedIn
              ? 'If you forget it, erase this device and sign in again: your notes come back from the cloud.'
              : 'You are not signed in. If you forget it, there is no way back to your notes without a backup file, '
                    'so save one first in Backup and restore, or sign in.',
          textAlign: TextAlign.center,
          style: t.bodySmall,
        ),
        Align(
          alignment: AlignmentDirectional.centerEnd,
          child: TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Cancel')),
        ),
      ],
    );
  }
}

/// Everything here is gone after this: only for a device that is signed out, where nothing would bring it back.
Future<void> eraseDevice(BuildContext context) async {
  final app = context.read<AppController>();
  final files = context.read<Files?>();
  await app.transfer.end();
  await app.repo.wipe();
  await files?.wipe();
  await app.settings.clearSearches();
  for (final id in app.settings.noteDrafts.keys) {
    await app.settings.setNoteDraft(id, null);
  }
  await app.reload();
}
