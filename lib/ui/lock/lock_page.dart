import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../state/app_controller.dart';
import '../../state/app_lock.dart';
import '../widgets/common.dart';
import 'lock_actions.dart';

/// Settings, Lock: whether KeepFlow asks who it is, how soon again, and the PIN where it has one.
class LockPage extends StatelessWidget {
  const LockPage({super.key});

  Future<void> _turn(BuildContext context, AppLock lock, bool on) async {
    if (await passCheck(context, reason: on ? 'To turn the lock on' : 'To turn the lock off')) await lock.setAppOn(on);
  }

  Future<void> _after(BuildContext context, AppLock lock, int minutes) async {
    // Asking less often is for the person themselves to choose.
    final looser = minutes > lock.after && lock.ready;
    if (!looser || await passCheck(context, reason: 'To ask less often')) await lock.setAfter(minutes);
  }

  Future<void> _change(BuildContext context, AppLock lock) async {
    if (!await passCheck(context, reason: 'The one you have now', action: 'Next') || !context.mounted) return;
    if (await setUpPin(context) && context.mounted) toast(context, 'Your PIN is changed');
  }

  Future<void> _remove(BuildContext context, AppLock lock) async {
    if (!await passCheck(context, reason: 'To remove it', action: 'Next') || !context.mounted) return;
    final ok = await confirm(
      context,
      title: 'Remove the PIN?',
      message:
          'KeepFlow no longer locks on this device. Private notes stay closed until a PIN is set again, and whoever '
          'uses KeepFlow here then can set one.',
      confirmLabel: 'Remove',
    );
    if (ok) await lock.removePin();
  }

  @override
  Widget build(BuildContext context) {
    context.watch<AppController>();
    final lock = context.read<AppController>().lock;
    final t = Theme.of(context).textTheme;
    final signedIn = lock.settings.cloudUserId != null;
    final by = lock.byPhone ? 'your fingerprint, face or screen lock' : 'your PIN';
    Widget point(IconData icon, String text) => Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: context.tone.muted),
          const SizedBox(width: 12),
          Expanded(child: Text(text, style: t.bodyMedium)),
        ],
      ),
    );

    return Scaffold(
      appBar: AppBar(title: const Text('Lock and private notes')),
      body: PageBody(
        maxWidth: 680,
        children: [
          Card(
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                SwitchListTile(
                  secondary: const Icon(Icons.lock_outline_rounded),
                  title: const Text('Lock KeepFlow'),
                  subtitle: Text('Ask for $by when you open it or come back to it'),
                  value: lock.appOn,
                  onChanged: (v) => _turn(context, lock, v),
                ),
                ListTile(
                  leading: const Icon(Icons.timer_outlined),
                  title: const Text('Ask again after'),
                  subtitle: const Text('Time away from KeepFlow. Private notes close then too'),
                  trailing: DropdownButton<int>(
                    value: lock.after,
                    underline: const SizedBox.shrink(),
                    items: [
                      for (final m in AppLock.minutes)
                        DropdownMenuItem(
                          value: m,
                          child: Text(m == 0 ? 'At once' : (m == 1 ? '1 minute' : '$m minutes')),
                        ),
                    ],
                    onChanged: (v) => v == null || v == lock.after ? null : _after(context, lock, v),
                  ),
                ),
                if (lock.hasPin && !lock.byPhone) ...[
                  ListTile(
                    leading: const Icon(Icons.pin_outlined),
                    title: const Text('Change the PIN'),
                    onTap: () => _change(context, lock),
                  ),
                  ListTile(
                    leading: const Icon(Icons.no_encryption_gmailerrorred_outlined),
                    title: const Text('Remove the PIN'),
                    onTap: () => _remove(context, lock),
                  ),
                ],
                if (lock.guards)
                  ListTile(
                    leading: const Icon(Icons.lock_clock_outlined),
                    title: Text(lock.appOn ? 'Lock now' : 'Close private notes now'),
                    onTap: lock.lockNow,
                  ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          SectionCard(
            title: 'What it does',
            child: Column(
              children: [
                point(
                  Icons.visibility_off_outlined,
                  'While KeepFlow is locked nothing of a note is on the screen, and a reminder says only "A reminder".'
                  '${lock.byPhone ? ' The app switcher shows an empty card.' : ''}',
                ),
                point(
                  Icons.sticky_note_2_outlined,
                  'Make private, in the menu of a note, hides what one note says: its card shows the title and a lock, '
                  'and it opens after the same check, with the lock on or off.',
                ),
                point(
                  Icons.group_outlined,
                  'In a shared category a private note is private for everyone. Each person passes the check of their '
                  'own device.',
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          SectionCard(
            title: 'What it does not do',
            child: Column(
              children: [
                point(
                  Icons.no_encryption_outlined,
                  'It guards the screen. It is not encryption: your notes are stored as before, on this device and in '
                  'the cloud. Someone who can open the files of this device, or your account, can still read them.',
                ),
                point(Icons.save_alt_rounded, 'A backup file holds private notes as plain text.'),
                if (!lock.byPhone)
                  point(
                    Icons.pin_outlined,
                    signedIn
                        ? 'The PIN is for this device only. If you forget it, erase this device from the lock screen and '
                              'sign in again: your notes come back from the cloud.'
                        : 'The PIN is for this device only. If you forget it while you are signed out, there is no way '
                              'back to your notes without a backup file.',
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
