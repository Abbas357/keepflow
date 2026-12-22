import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../data/models/models.dart';
import '../../state/app_controller.dart';
import '../../state/reminder_times.dart';
import '../parts.dart';
import '../widgets/common.dart';
import '../widgets/part.dart';

/// The bell: what rings for [note], or for one line of it, and setting another. [edit] opens on changing that one.
Future<void> showReminders(BuildContext context, Note note, {String? blockId, Reminder? edit}) async {
  if (!await loadPart(context, remindersPart) || !context.mounted) return;
  await openReminders(context, note, blockId: blockId, edit: edit);
}

const _days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

String weekdayName(int d) => _days[d - 1];

String repeatText(Repeat r) => switch (r.kind) {
  RepeatKind.daily => 'Every day',
  RepeatKind.weekdays => 'Every weekday',
  RepeatKind.weekly => r.weekdays.isEmpty ? 'Every week' : 'Every week on ${r.weekdays.map(weekdayName).join(', ')}',
  RepeatKind.monthly => 'Every month on day ${r.day}',
  RepeatKind.yearly => 'Every year on ${r.day} ${_months[r.month - 1]}',
  RepeatKind.days => r.every == 1 ? 'Every day' : 'Every ${r.every} days',
  RepeatKind.weeks => r.every == 1 ? 'Every week' : 'Every ${r.every} weeks',
};

/// Where a repeat's days and time are read, when the clock there differs from here: "09:00 AM in Karachi".
String? otherZone(Reminder r) {
  final there = r.zoneClock.read(r.at);
  final here = r.at.toLocal();
  if (r.repeat == null || there.hour == here.hour && there.minute == here.minute && there.day == here.day) return null;
  final minutes = r.minutes;
  return '${Fmt.time(DateTime(2026, 1, 1, 0, minutes))} in ${zonePlace(r.zone!)}';
}

String zonePlace(String zone) => zone.split('/').last.replaceAll('_', ' ');

/// How it repeats and whom it rings for; empty for a single one of one's own.
String reminderNotes(Reminder r) {
  final rule = Repeat.parse(r.repeat);
  final until = r.until == null ? null : DateTime.tryParse(r.until!);
  return [
    if (rule != null)
      '${repeatText(rule)}${until == null ? '' : ' until ${Fmt.dayShort(until)}'}${otherZone(r) == null ? '' : ' (${otherZone(r)})'}',
    if (r.snoozedUntil != null && r.doneAt == null) 'Snoozed',
    if (r.forEveryone) 'For everyone',
  ].join('  ·  ');
}

Future<void> markDone(BuildContext context, Reminder r) async {
  final app = context.read<AppController>();
  final messenger = ScaffoldMessenger.of(context);
  final before = await app.doneReminder(r.id, rang: r.at);
  if (before == null) return;
  final now = await app.reminders.find(r.id);
  final next = now?.doneAt == null ? now : null;
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(next == null ? 'Reminder done' : 'Done. Next: ${Fmt.due(next.at)}'),
        duration: const Duration(seconds: 6),
        action: SnackBarAction(label: 'Undo', onPressed: () => app.undoDone(before)),
      ),
    );
}

/// Done, and the snoozes, for a reminder that has rung.
class RangButtons extends StatelessWidget {
  final Reminder reminder;

  const RangButtons(this.reminder, {super.key});

  Future<void> _snooze(BuildContext context, DateTime? until) async {
    final app = context.read<AppController>();
    if (until == null) {
      if (!await loadPart(context, remindersPart) || !context.mounted) return;
      until = await chooseMoment(context, DateTime.now().add(const Duration(hours: 1)));
      if (until == null || !context.mounted) return;
      if (!until.isAfter(DateTime.now())) return toast(context, 'That time has passed. Choose a later one.');
    }
    await app.snoozeReminder(reminder.id, until);
    if (context.mounted) toast(context, 'Snoozed until ${Fmt.due(until)}');
  }

  @override
  Widget build(BuildContext context) {
    final app = context.read<AppController>();
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (app.canChangeReminder(reminder))
          IconButton(
            tooltip: 'Done',
            onPressed: () => markDone(context, reminder),
            icon: Icon(Icons.check_circle_outline_rounded, color: Theme.of(context).colorScheme.primary),
          ),
        PopupMenuButton<DateTime?>(
          tooltip: 'Snooze',
          icon: const Icon(Icons.snooze_rounded),
          itemBuilder: (_) => [
            for (final (label, at) in snoozeTimes(DateTime.now(), app.settings.dayTimes))
              PopupMenuItem(
                height: menuRowHeight,
                onTap: () => _snooze(context, at),
                child: _Choice(label, Fmt.time(at)),
              ),
            PopupMenuItem(
              height: menuRowHeight,
              onTap: () => _snooze(context, null),
              child: const _Choice('Pick a time', ''),
            ),
          ],
        ),
      ],
    );
  }
}

class _Choice extends StatelessWidget {
  final String label;
  final String time;

  const _Choice(this.label, this.time);

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(child: Text(label)),
      const SizedBox(width: 24),
      Text(time, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: context.tone.muted)),
    ],
  );
}

/// Change, done and remove, behind the three dots of a reminder in a list. Nothing for one this person only reads.
class ReminderMenu extends StatelessWidget {
  final Reminder reminder;
  final VoidCallback onChange;

  const ReminderMenu(this.reminder, {super.key, required this.onChange});

  @override
  Widget build(BuildContext context) {
    final app = context.read<AppController>();
    if (!app.canChangeReminder(reminder)) return const SizedBox(width: 48);
    final done = reminder.doneAt != null;
    return PopupMenuButton<VoidCallback>(
      tooltip: 'More',
      icon: const Icon(Icons.more_vert_rounded),
      onSelected: (act) => act(),
      itemBuilder: (_) => [
        for (final (icon, label, act) in <(IconData, String, VoidCallback)>[
          (Icons.edit_outlined, done ? 'Set again' : 'Change', onChange),
          if (!done) (Icons.check_circle_outline_rounded, 'Done', () => markDone(context, reminder)),
          (Icons.delete_outline_rounded, 'Remove', () => app.removeReminder(reminder)),
        ])
          PopupMenuItem(
            value: act,
            height: menuRowHeight,
            child: MoreRow(leading: Icon(icon), title: Text(label)),
          ),
      ],
    );
  }
}
