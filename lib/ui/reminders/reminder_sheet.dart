import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/days.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/responsive.dart';
import '../../data/models/models.dart';
import '../../services/notifier.dart';
import '../../state/app_controller.dart';
import '../../state/reminder_times.dart';
import '../../state/zones.dart';
import 'reminder_actions.dart';
import 'reminder_chip.dart';

/// A sheet from the bottom on a phone, a dialog on a wider screen.
Future<void> openReminderSheet(BuildContext context, Note note, {String? blockId, Reminder? edit}) {
  final body = ReminderSheet(note: note, blockId: blockId, edit: edit);
  if (context.isPhone) {
    return showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
        child: SafeArea(child: body),
      ),
    );
  }
  return showDialog<void>(
    context: context,
    builder: (_) => Dialog(
      clipBehavior: Clip.antiAlias,
      insetPadding: const EdgeInsets.all(24),
      child: SizedBox(
        width: 460,
        child: Padding(padding: const EdgeInsets.only(top: 20), child: body),
      ),
    ),
  );
}

Future<TimeOfDay?> pickClock(BuildContext context, TimeOfDay initial) =>
    showTimePicker(context: context, initialTime: initial);

Future<DateTime?> _pickDay(BuildContext context, DateTime initial) {
  final today = dayOf(DateTime.now());
  return showDatePicker(
    context: context,
    initialDate: initial.isBefore(today) ? today : initial,
    firstDate: today,
    lastDate: DateTime(today.year + 50, 12, 31),
  );
}

/// A day, then a time.
Future<DateTime?> pickMoment(BuildContext context, DateTime initial) async {
  final day = await _pickDay(context, initial);
  if (day == null || !context.mounted) return null;
  final time = await pickClock(context, TimeOfDay.fromDateTime(initial));
  return time == null ? null : DateTime(day.year, day.month, day.day, time.hour, time.minute);
}

class ReminderSheet extends StatefulWidget {
  final Note note;

  /// One line of it; null for the note, whose sheet lists its lines' reminders too.
  final String? blockId;
  final Reminder? edit;

  const ReminderSheet({super.key, required this.note, this.blockId, this.edit});

  @override
  State<ReminderSheet> createState() => _ReminderSheetState();
}

class _ReminderSheetState extends State<ReminderSheet> {
  late final AppController _app = context.read<AppController>();
  List<ReminderItem> _items = const [];
  String? _lineText;
  bool _canAll = false;
  bool _everyone = false;

  /// The form, over the list: a new one when [_editing] is null.
  late bool _form = widget.edit != null;
  late Reminder? _editing = widget.edit;
  int _readFor = -1;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _everyone = widget.edit?.forEveryone ?? false;
    unawaited(
      _app.canRemindAll(widget.note.accountId).then((can) {
        if (mounted) setState(() => _canAll = can);
      }),
    );
    if (widget.note.private) _app.lock.telling.add(this);
    // A private note's lines are not told while it is closed.
    final told = !widget.note.private || _app.lock.open;
    if (widget.blockId case final id? when told) {
      unawaited(
        _app.notes.blocks(widget.note.id).then((all) {
          if (mounted) setState(() => _lineText = all.where((b) => b.id == id).firstOrNull?.text);
        }),
      );
    }
  }

  @override
  void dispose() {
    _app.lock.telling.remove(this);
    super.dispose();
  }

  void _read() {
    if (_readFor == _app.revision) return;
    _readFor = _app.revision;
    unawaited(
      _app.reminders.ofNote(widget.note.id, words: _app.lock.open).then((all) {
        if (!mounted) return;
        setState(
          () => _items = [
            for (final i in all)
              if (widget.blockId == null || i.reminder.blockId == widget.blockId) i,
          ],
        );
      }),
    );
  }

  Future<void> _save(ReminderTime time) async {
    if (_saving) return;
    _saving = true;
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    // Asked from the tap itself: a browser shows its question only then.
    final allowed = Notifier.requestPermission();
    final old = _editing;
    if (old == null) {
      await _app.addReminder(
        accountId: widget.note.accountId,
        noteId: widget.note.id,
        blockId: widget.blockId,
        time: time,
        everyone: _everyone && _canAll,
      );
    } else {
      await _app.changeReminder(old, time, everyone: _canAll ? _everyone : old.forEveryone);
    }
    if (mounted) navigator.pop();
    void say(String text) => messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
    say('Reminder set: ${Fmt.due(time.at)}');
    if (Notifier.supported && !await allowed) {
      say('Reminder set: ${Fmt.due(time.at)}. To see its notice, allow notifications for KeepFlow.');
    }
  }

  void _change(Reminder r) => setState(() {
    _editing = r;
    _everyone = r.forEveryone;
    _form = true;
  });

  @override
  Widget build(BuildContext context) {
    context.select<AppController, int>((a) => a.revision);
    _read();
    final t = Theme.of(context).textTheme;
    final muted = context.tone.muted;
    final about = widget.blockId == null
        ? (widget.note.title.trim().isEmpty ? 'This note' : widget.note.title.trim())
        : (_lineText?.trim().isEmpty ?? true ? 'This item' : _lineText!.trim());
    final everyone = !_canAll
        ? null
        : SwitchListTile(
            secondary: const Icon(Icons.group_outlined),
            title: const Text('For everyone who shares this category'),
            subtitle: const Text('It rings for each of them, and Done by one is done for all'),
            value: _everyone,
            onChanged: (v) => setState(() => _everyone = v),
          );

    return SingleChildScrollView(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _form ? (_editing == null ? 'New reminder' : 'Change reminder') : 'Reminders',
                  style: t.titleMedium,
                ),
                const SizedBox(height: 2),
                Text(
                  about,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t.bodySmall?.copyWith(color: muted),
                ),
              ],
            ),
          ),
          if (_form)
            _ReminderForm(
              key: ValueKey(_editing?.id),
              start: _editing,
              times: _app.settings.dayTimes,
              weekStart: _app.settings.weekStart,
              everyone: everyone,
              onSave: _save,
              onBack: () => widget.edit != null
                  ? Navigator.of(context).pop()
                  : setState(() {
                      _form = false;
                      _editing = null;
                      _everyone = false;
                    }),
            )
          else ...[
            for (final i in _items) _row(context, i),
            if (_items.isNotEmpty) const Divider(height: 17),
            ?everyone,
            for (final (label, at) in quickTimes(DateTime.now(), _app.settings.dayTimes, _app.settings.weekStart))
              ListTile(
                leading: Icon(switch (label) {
                  'Later today' => Icons.schedule_rounded,
                  'Next week' => Icons.next_week_outlined,
                  _ => Icons.wb_sunny_outlined,
                }),
                title: Text(label),
                trailing: Text(Fmt.due(at), style: t.bodySmall?.copyWith(color: muted)),
                onTap: () => _save(ReminderTime(at)),
              ),
            ListTile(
              leading: const Icon(Icons.edit_calendar_outlined),
              title: const Text('Date, time and repeat'),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => setState(() => _form = true),
            ),
          ],
        ],
      ),
    );
  }

  Widget _row(BuildContext context, ReminderItem i) {
    final r = i.reminder;
    final may = _app.canChangeReminder(r);
    final notes = [
      if (widget.blockId == null && i.itemText.trim().isNotEmpty) i.itemText.trim(),
      if (reminderNotes(r) case final s when s.isNotEmpty) s,
    ].join('  ·  ');
    return AtTime(
      at: [r.due],
      builder: (context) {
        final late = r.overdue(DateTime.now());
        return ListTile(
          leading: Icon(
            r.blockId == null ? Icons.notifications_none_rounded : Icons.checklist_rounded,
            color: late ? context.tone.late : null,
          ),
          title: Text(
            Fmt.due(r.due),
            style: late ? TextStyle(color: context.tone.late, fontWeight: FontWeight.w600) : null,
          ),
          subtitle: notes.isEmpty ? null : Text(notes, maxLines: 2, overflow: TextOverflow.ellipsis),
          contentPadding: const EdgeInsetsDirectional.only(start: 16, end: 4),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (late) RangButtons(r),
              ReminderMenu(r, onChange: () => _change(r)),
            ],
          ),
          onTap: may ? () => _change(r) : null,
        );
      },
    );
  }
}

/// Date, time, repeat and its last day.
class _ReminderForm extends StatefulWidget {
  final Reminder? start;
  final DayTimes times;
  final int weekStart;
  final Widget? everyone;
  final ValueChanged<ReminderTime> onSave;
  final VoidCallback onBack;

  const _ReminderForm({
    super.key,
    required this.start,
    required this.times,
    required this.weekStart,
    required this.everyone,
    required this.onSave,
    required this.onBack,
  });

  @override
  State<_ReminderForm> createState() => _ReminderFormState();
}

class _ReminderFormState extends State<_ReminderForm> {
  /// Day and time as [_clock] shows them, held as if they were here.
  late DateTime _at;

  /// A repeat set in another time zone is changed on the clock it was set on.
  late final ZoneClock _clock = widget.start?.zoneClock ?? const ZoneClock.here();
  RepeatKind? _kind;

  /// The rule it had: a month's 31st is kept while the day is not changed, though this month's was the 30th.
  Repeat? _had;
  bool _dayChanged = false;
  final _weekdays = <int>{};
  final _every = TextEditingController(text: '2');
  DateTime? _until;

  @override
  void initState() {
    super.initState();
    final r = widget.start;
    if (r == null) {
      _at = quickTimes(DateTime.now(), widget.times, widget.weekStart).first.$2;
    } else {
      final t = _clock.read(r.at);
      _at = DateTime(t.year, t.month, t.day, 0, r.repeat == null ? t.hour * 60 + t.minute : r.minutes);
    }
    _had = Repeat.parse(r?.repeat);
    _kind = _had?.kind;
    _weekdays.addAll(_had?.weekdays ?? const []);
    if (_had case final h? when h.kind == RepeatKind.days || h.kind == RepeatKind.weeks) _every.text = '${h.every}';
    _until = r?.until == null ? null : DateTime.tryParse(r!.until!);
  }

  @override
  void dispose() {
    _every.dispose();
    super.dispose();
  }

  Repeat? get _repeat {
    final had = _dayChanged ? null : _had;
    final n = (int.tryParse(_every.text) ?? 0).clamp(1, Repeat.maxEvery);
    return switch (_kind) {
      null => null,
      RepeatKind.daily => Repeat.daily,
      RepeatKind.weekdays => Repeat.onWeekdays,
      RepeatKind.weekly => Repeat.weekly(_weekdays.isEmpty ? [_at.weekday] : _weekdays),
      RepeatKind.monthly => had?.kind == RepeatKind.monthly ? had : Repeat.monthly(_at.day),
      RepeatKind.yearly => had?.kind == RepeatKind.yearly ? had : Repeat.yearly(_at.month, _at.day),
      RepeatKind.days => Repeat.everyDays(n),
      RepeatKind.weeks => Repeat.everyWeeks(n),
    };
  }

  int get _minutes => _at.hour * 60 + _at.minute;

  /// When it rings first: a repeat goes on from now, a single one must still be to come.
  (DateTime?, String?) _first(Repeat? repeat) {
    final now = DateTime.now();
    final at = _clock.on(_at.year, _at.month, _at.day, _minutes);
    final DateTime first;
    if (repeat == null) {
      if (!at.isAfter(now)) return (null, 'That time has passed. Choose a later one.');
      first = at;
    } else {
      final start = repeat.first(at, clock: _clock);
      first = start.isAfter(now) ? start : repeat.next(start, now, minutes: _minutes, clock: _clock);
    }
    final last = _until;
    if (repeat != null && last != null && dayText(_clock.read(first)).compareTo(dayText(last)) > 0) {
      return (null, 'It would end before it rings. Choose a later last day.');
    }
    return (first, null);
  }

  Future<void> _day() async {
    final d = await _pickDay(context, _at);
    if (d == null) return;
    setState(() {
      _dayChanged = true;
      _at = DateTime(d.year, d.month, d.day, _at.hour, _at.minute);
    });
  }

  Future<void> _time() async {
    final t = await pickClock(context, TimeOfDay.fromDateTime(_at));
    if (t != null) setState(() => _at = DateTime(_at.year, _at.month, _at.day, t.hour, t.minute));
  }

  Future<void> _end() async {
    final d = await _pickDay(context, _until ?? _at.add(const Duration(days: 30)));
    if (d != null) setState(() => _until = d);
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final repeat = _repeat;
    final (first, problem) = _first(repeat);
    final last = _until;
    final time = first == null
        ? null
        : ReminderTime(
            first,
            repeat: repeat,
            until: repeat == null || last == null ? null : dayText(last),
            minutes: _minutes,
            zone: _clock.isHere ? null : widget.start?.zone,
          );
    var after = first == null ? null : repeat?.next(first, first, minutes: _minutes, clock: _clock);
    if (after != null && last != null && dayText(_clock.read(after)).compareTo(dayText(last)) > 0) after = null;
    final counted = _kind == RepeatKind.days || _kind == RepeatKind.weeks;
    final dayButton = OutlinedButton.icon(
      onPressed: _day,
      icon: const Icon(Icons.event_outlined, size: 18),
      label: Text(Fmt.day(_at), overflow: TextOverflow.ellipsis),
    );
    final timeButton = OutlinedButton.icon(
      onPressed: _time,
      icon: const Icon(Icons.schedule_rounded, size: 18),
      label: Text(Fmt.time(_at), overflow: TextOverflow.ellipsis),
    );

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (context.textGrowth > 1.3) ...[
            dayButton,
            const SizedBox(height: 8),
            timeButton,
          ] else
            Row(
              children: [
                Expanded(flex: 3, child: dayButton),
                const SizedBox(width: 8),
                Expanded(flex: 2, child: timeButton),
              ],
            ),
          if (!_clock.isHere)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                'Day and time as they are in ${zonePlace(widget.start!.zone!)}, where it was set',
                style: t.bodySmall?.copyWith(color: context.tone.muted),
              ),
            ),
          const SizedBox(height: 14),
          DropdownButtonFormField<RepeatKind?>(
            initialValue: _kind,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Repeat', prefixIcon: Icon(Icons.repeat_rounded)),
            items: [
              for (final (kind, label) in const [
                (null, 'Does not repeat'),
                (RepeatKind.daily, 'Every day'),
                (RepeatKind.weekdays, 'Every weekday'),
                (RepeatKind.weekly, 'Every week'),
                (RepeatKind.monthly, 'Every month'),
                (RepeatKind.yearly, 'Every year'),
                (RepeatKind.days, 'Every few days'),
                (RepeatKind.weeks, 'Every few weeks'),
              ])
                DropdownMenuItem(value: kind, child: Text(label, overflow: TextOverflow.ellipsis)),
            ],
            onChanged: (k) => setState(() {
              _kind = k;
              if (k == RepeatKind.weekly && _weekdays.isEmpty) _weekdays.add(_at.weekday);
            }),
          ),
          if (_kind == RepeatKind.weekly) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final d in [for (var i = 0; i < 7; i++) (widget.weekStart - 1 + i) % 7 + 1])
                  FilterChip(
                    label: Text(weekdayName(d)),
                    selected: _weekdays.contains(d),
                    // At least one day stays.
                    onSelected: (on) => setState(
                      () => on ? _weekdays.add(d) : (_weekdays.length > 1 ? _weekdays.remove(d) : false),
                    ),
                  ),
              ],
            ),
          ],
          if (counted) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                const Text('Every'),
                const SizedBox(width: 12),
                SizedBox(
                  width: 84,
                  child: TextField(
                    controller: _every,
                    keyboardType: TextInputType.number,
                    textAlign: TextAlign.center,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(3)],
                    decoration: const InputDecoration(isDense: true),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
                const SizedBox(width: 12),
                Text(_kind == RepeatKind.days ? 'days' : 'weeks'),
              ],
            ),
          ],
          if (_kind != null) ...[
            const SizedBox(height: 4),
            Row(
              children: [
                Expanded(
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: TextButton.icon(
                      onPressed: _end,
                      icon: const Icon(Icons.event_busy_outlined, size: 18),
                      label: Text(last == null ? 'No last day' : 'Until ${Fmt.dayShort(last)}'),
                    ),
                  ),
                ),
                if (last != null)
                  IconButton(
                    tooltip: 'No last day',
                    onPressed: () => setState(() => _until = null),
                    icon: const Icon(Icons.close_rounded, size: 18),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 10),
          Text(
            problem ??
                (repeat == null
                    ? 'Rings ${Fmt.due(first!)}'
                    : 'Rings ${Fmt.due(first!)}${after == null ? '' : ', then ${Fmt.due(after)}'}'),
            style: t.bodySmall?.copyWith(
              color: problem == null ? context.tone.muted : context.tone.late,
            ),
          ),
          if (widget.everyone case final e?)
            // Lines up with the form, whose sides are wider than a list's.
            Transform.translate(offset: const Offset(-4, 0), child: e),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(onPressed: widget.onBack, child: const Text('Cancel')),
              const SizedBox(width: 8),
              FilledButton(
                style: FilledButton.styleFrom(minimumSize: const Size(96, 44)),
                onPressed: time == null ? null : () => widget.onSave(time),
                child: const Text('Save'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
