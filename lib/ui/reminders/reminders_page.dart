import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/routing/app_router.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/days.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/responsive.dart';
import '../../core/utils/text_direction.dart';
import '../../data/models/models.dart';
import '../../state/app_controller.dart';
import '../notes/note_frame.dart';
import '../widgets/common.dart';
import 'reminder_actions.dart';
import 'reminder_chip.dart';

/// Every reminder of every category: overdue, today, coming up and done. A notice opens its note here too.
class RemindersPage extends StatefulWidget {
  final String? noteId;
  final String? line;

  const RemindersPage({super.key, this.noteId, this.line});

  @override
  State<RemindersPage> createState() => _RemindersPageState();
}

class _RemindersPageState extends State<RemindersPage> {
  List<ReminderItem>? _active;
  List<ReminderItem> _done = const [];
  int _readFor = -1;

  Future<void> _read(AppController app) async {
    if (_readFor == app.revision) return;
    final asked = _readFor = app.revision;
    final active = await app.reminders.active();
    final done = await app.reminders.lastDone();
    if (!mounted || asked != _readFor) return;
    setState(() {
      _active = active;
      _done = done;
    });
  }

  Future<void> _change(ReminderItem i) async {
    final note = await context.read<AppController>().notes.note(i.reminder.noteId);
    if (note == null || !mounted) return;
    await showReminders(context, note, blockId: i.reminder.blockId, edit: i.reminder);
  }

  @override
  Widget build(BuildContext context) {
    final app = context.read<AppController>();
    context.select<AppController, int>((a) => a.revision);
    unawaited(_read(app));
    final active = _active;

    final list = Focus(
      autofocus: true,
      child: Scaffold(
        appBar: AppBar(title: const Text('Reminders')),
        body: active == null
            ? const SizedBox.shrink()
            : active.isEmpty && _done.isEmpty
            ? const EmptyState(
                icon: Icons.notifications_none_rounded,
                title: 'No reminders',
                message: 'Open a note and press the bell to be reminded of it, or of one item in its list.',
              )
            : AtTime(
                at: [for (final i in active) i.reminder.due],
                builder: (context) => _list(context, app, active),
              ),
      ),
    );

    return NoteFrame(
      list: list,
      noteId: widget.noteId,
      line: widget.line,
      onClose: () => context.go(Routes.reminders),
      onGo: (p) => context.go(Routes.place(p)),
    );
  }

  Widget _list(BuildContext context, AppController app, List<ReminderItem> active) {
    final now = DateTime.now();
    final overdue = <ReminderItem>[];
    final today = <ReminderItem>[];
    final coming = <ReminderItem>[];
    for (final i in active) {
      (i.reminder.overdue(now) ? overdue : (daysBetween(now, i.reminder.due) == 0 ? today : coming)).add(i);
    }
    // One flat list, so a long one builds only what is on screen.
    final rows = <Object>[
      for (final (title, items) in [
        ('Overdue', overdue),
        ('Today', today),
        ('Coming up', coming),
        ('Done', _done),
      ])
        if (items.isNotEmpty) ...[(title, items.length), ...items],
    ];
    final pad = context.isPhone ? 4.0 : 16.0;
    return ListView.builder(
      padding: EdgeInsets.fromLTRB(pad, 0, pad, 32).clearOfSystemBars(context),
      itemCount: rows.length,
      itemBuilder: (context, k) => MaxWidth(
        maxWidth: 820,
        child: switch (rows[k]) {
          (final String title, final int n) => _heading(context, title, n),
          final ReminderItem i => _row(context, app, i),
          _ => const SizedBox.shrink(),
        },
      ),
    );
  }

  Widget _heading(BuildContext context, String title, int n) {
    final late = title == 'Overdue';
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
      child: Align(
        alignment: AlignmentDirectional.centerStart,
        child: Semantics(
          header: true,
          child: Text(
            '$title  $n',
            style: Theme.of(context).textTheme.titleSmall?.copyWith(
              color: late ? context.tone.late : context.tone.muted,
            ),
          ),
        ),
      ),
    );
  }

  Widget _row(BuildContext context, AppController app, ReminderItem i) {
    final r = i.reminder;
    final t = Theme.of(context).textTheme;
    final tone = context.tone;
    final done = r.doneAt != null;
    final late = r.overdue(DateTime.now());
    final path = app.tree.path(app.nearest(i.place));
    final notes = reminderNotes(r);
    return ListTile(
      key: ValueKey(r.id),
      // Not `selected`: that paints the words green too, and red must stay red.
      tileColor: widget.noteId == r.noteId ? Theme.of(context).colorScheme.primary.withValues(alpha: 0.08) : null,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      contentPadding: const EdgeInsetsDirectional.only(start: 16, end: 4),
      leading: Icon(
        done
            ? Icons.notifications_off_outlined
            : i.private
            ? Icons.lock_outline_rounded
            : r.blockId == null
            ? Icons.notifications_none_rounded
            : Icons.checklist_rounded,
        color: late ? context.tone.late : tone.muted,
      ),
      title: Text(
        i.title,
        maxLines: context.textGrowth > 1.3 ? 2 : 1,
        overflow: TextOverflow.ellipsis,
        textDirection: directionOf(i.title, Directionality.of(context)),
        style: done ? t.bodyLarge?.copyWith(color: tone.muted) : t.bodyLarge?.copyWith(fontWeight: FontWeight.w500),
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: done ? 'Done ${Fmt.due(r.doneAt!)}' : Fmt.due(r.due),
                  style: late
                      ? TextStyle(color: context.tone.late, fontWeight: FontWeight.w600)
                      : null,
                ),
                if (notes.isNotEmpty) TextSpan(text: '  ·  $notes'),
              ],
            ),
            maxLines: context.textGrowth > 1.3 ? 4 : 2,
            overflow: TextOverflow.ellipsis,
          ),
          Text(
            i.under(path.map((c) => c.name).join(' > ')),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (late) RangButtons(r),
          ReminderMenu(r, onChange: () => _change(i)),
        ],
      ),
      onTap: () => context.go(Routes.reminder(r.noteId, r.blockId)),
    );
  }
}
