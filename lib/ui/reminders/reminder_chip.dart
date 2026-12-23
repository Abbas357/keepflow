import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../data/models/models.dart';

/// Builds again when the next of [at] passes, so what is due turns red while it is on screen, and at midnight, when
/// "tomorrow" becomes "today".
class AtTime extends StatefulWidget {
  final Iterable<DateTime> at;
  final WidgetBuilder builder;

  const AtTime({super.key, required this.at, required this.builder});

  @override
  State<AtTime> createState() => _AtTimeState();
}

class _AtTimeState extends State<AtTime> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _wait();
  }

  @override
  void didUpdateWidget(AtTime old) {
    super.didUpdateWidget(old);
    _wait();
  }

  void _wait() {
    _timer?.cancel();
    final now = DateTime.now();
    var next = DateTime(now.year, now.month, now.day + 1);
    for (final t in widget.at) {
      if (t.isAfter(now) && t.isBefore(next)) next = t;
    }
    _timer = Timer(next.difference(now) + const Duration(milliseconds: 20), () {
      if (!mounted) return;
      setState(() {});
      _wait();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context);
}

/// When a reminder rings, small: on a card, under a note's title and under a line. Red once it is overdue.
class ReminderChip extends StatelessWidget {
  final Reminder reminder;

  /// How many more there are.
  final int more;

  /// On a coloured note: its ink.
  final Color? ink;
  final VoidCallback? onTap;

  const ReminderChip(this.reminder, {super.key, this.more = 0, this.ink, this.onTap});

  static String label(Reminder r, {int more = 0}) => [
    r.overdue(DateTime.now()) ? 'Overdue reminder' : 'Reminder',
    Fmt.due(r.due),
    if (r.repeat != null) 'repeats',
    if (r.forEveryone) 'for everyone',
    if (more > 0) 'and $more more',
  ].join(', ');

  @override
  Widget build(BuildContext context) => AtTime(
    at: [reminder.due],
    builder: (context) {
      final late = reminder.overdue(DateTime.now());
      final color = late ? Colors.white : ink ?? Theme.of(context).colorScheme.onSurface;
      final style = Theme.of(context).textTheme.labelSmall?.copyWith(color: color, fontWeight: FontWeight.w600);
      Widget icon(IconData i) => Icon(i, size: 13, color: color);
      final chip = Material(
        color: late ? AppTheme.errorColor : color.withValues(alpha: 0.09),
        shape: const StadiumBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: 8, vertical: onTap == null ? 3 : 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                icon(reminder.snoozedUntil == null ? Icons.notifications_none_rounded : Icons.snooze_rounded),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    Fmt.due(reminder.due, short: onTap == null),
                    maxLines: onTap == null ? 1 : 2,
                    overflow: TextOverflow.ellipsis,
                    style: style,
                  ),
                ),
                if (reminder.repeat != null) ...[const SizedBox(width: 4), icon(Icons.repeat_rounded)],
                if (reminder.forEveryone) ...[const SizedBox(width: 4), icon(Icons.group_outlined)],
                if (more > 0) ...[const SizedBox(width: 4), Text('+$more', style: style)],
              ],
            ),
          ),
        ),
      );
      final said = Semantics(
        label: label(reminder, more: more),
        button: onTap != null,
        excludeSemantics: true,
        onTap: onTap,
        child: chip,
      );
      return onTap == null ? said : Tooltip(message: 'Change reminder', excludeFromSemantics: true, child: said);
    },
  );
}
