import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../state/clinic.dart';
import '../dues/due_widgets.dart';

export '../dues/due_widgets.dart';

const newVisitIcon = Icons.person_add_alt_1_rounded;

({Color collect, Color add}) clinicColors(BuildContext context) => dueColors(context);

Color visitColor(BuildContext context, VisitState v) => v.seen ? context.cash.muted : Theme.of(context).colorScheme.primary;

/// The token number on a small square: green while waiting, grey once seen.
class TokenBadge extends StatelessWidget {
  final VisitState visit;
  final double size;

  const TokenBadge(this.visit, {super.key, this.size = 44});

  @override
  Widget build(BuildContext context) {
    final color = visitColor(context, visit);
    final t = Theme.of(context).textTheme;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: visit.seen ? null : color.withValues(alpha: 0.12),
        border: visit.seen ? Border.all(color: context.cash.hairline) : null,
        borderRadius: BorderRadius.circular(size * 0.26),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            'TOKEN',
            style: t.labelSmall?.copyWith(color: color, fontSize: size * 0.17, height: 1, fontWeight: FontWeight.w700, letterSpacing: 0.4),
          ),
          Text(
            '${visit.token}',
            style: t.titleMedium?.copyWith(color: color, fontSize: size * 0.42, height: 1.1, fontWeight: FontWeight.w800),
          ),
        ],
      ),
    );
  }
}

class VisitStatusPill extends StatelessWidget {
  final VisitState visit;

  const VisitStatusPill(this.visit, {super.key});

  @override
  Widget build(BuildContext context) {
    final color = visit.seen ? context.cash.inText : warnColor(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(20)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(visit.seen ? Icons.check_circle_outline_rounded : Icons.hourglass_top_rounded, size: 14, color: color),
          const SizedBox(width: 4),
          Text(visit.status.label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: color)),
        ],
      ),
    );
  }
}

/// A token in the day's queue. [onSeen] marks it seen, or waiting again.
class VisitTile extends StatelessWidget {
  final VisitState visit;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback? onSeen;
  final bool showDoctor;

  const VisitTile({super.key, required this.visit, required this.onTap, this.onSeen, this.selected = false, this.showDoctor = true});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final v = visit;
    final scheme = Theme.of(context).colorScheme;
    final money = v.owing
        ? (Fmt.money(v.owed), v.payText.toLowerCase(), c.outText)
        : (Fmt.money(v.charged), v.payText.toLowerCase(), v.visit.free ? c.muted : null);
    return Material(
      color: selected ? scheme.primary.withValues(alpha: 0.08) : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
          child: Row(
            children: [
              TokenBadge(v),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      v.visit.age == null ? v.name : '${v.name}, ${v.visit.age}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: t.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: v.seen ? c.muted : null,
                      ),
                    ),
                    Text(
                      [if (showDoctor) v.doctorName, Fmt.time(v.at), v.services].join('  ·  '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: t.bodySmall?.copyWith(color: c.muted),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(money.$1, style: moneyStyle(t.titleSmall, color: money.$3)),
                  Text(money.$2, style: t.labelSmall?.copyWith(color: money.$3 ?? c.muted)),
                ],
              ),
              if (onSeen != null)
                IconButton(
                  tooltip: v.seen ? 'Seen. Tap to mark waiting' : 'Mark seen',
                  onPressed: onSeen,
                  icon: Icon(
                    v.seen ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                    color: v.seen ? c.inText : scheme.primary,
                  ),
                )
              else
                const SizedBox(width: 8),
            ],
          ),
        ),
      ),
    );
  }
}

class ClinicSum extends StatelessWidget {
  final String label;
  final String value;
  final bool strong;
  final Color? color;

  const ClinicSum(this.label, this.value, {super.key, this.strong = false, this.color});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final style = strong ? t.titleMedium : t.bodyMedium;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Expanded(child: Text(label, style: style?.copyWith(fontWeight: strong ? FontWeight.w700 : null))),
          Text(value, style: moneyStyle(style, weight: strong ? FontWeight.w800 : FontWeight.w600, color: color)),
        ],
      ),
    );
  }
}

/// A note in a tinted box, with an optional button.
class ClinicNotice extends StatelessWidget {
  final String text;
  final IconData icon;
  final Color? color;
  final Widget? action;

  const ClinicNotice(this.text, {super.key, this.icon = Icons.info_outline_rounded, this.color, this.action});

  @override
  Widget build(BuildContext context) {
    final tone = color ?? Theme.of(context).colorScheme.primary;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
      decoration: BoxDecoration(color: tone.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(AppTheme.radius)),
      child: Row(
        children: [
          Icon(icon, color: tone, size: 20),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: Theme.of(context).textTheme.bodySmall)),
          ?action,
        ],
      ),
    );
  }
}

/// "Today", "Yesterday" or the day.
String dayTitle(DateTime day, DateTime today) {
  final d = daysBetween(day, today);
  if (d == 0) return 'Today';
  if (d == 1) return 'Yesterday';
  if (d == -1) return 'Tomorrow';
  return Fmt.day(day);
}

/// Steps a day back and forth, with the date picker in the middle.
class DayBar extends StatelessWidget {
  final DateTime day;
  final DateTime today;
  final ValueChanged<DateTime> onDay;

  const DayBar({super.key, required this.day, required this.today, required this.onDay});

  Future<void> _pick(BuildContext context) async {
    final d = await showDatePicker(context: context, initialDate: day, firstDate: DateTime(2000), lastDate: today);
    if (d != null) onDay(dayOf(d));
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final isToday = day == today;
    return Row(
      children: [
        IconButton(tooltip: 'Day before', onPressed: () => onDay(dayAfter(day, -1)), icon: const Icon(Icons.chevron_left_rounded)),
        Expanded(
          child: InkWell(
            borderRadius: BorderRadius.circular(AppTheme.radius),
            onTap: () => _pick(context),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Column(
                children: [
                  Text(dayTitle(day, today), style: t.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                  Text(isToday ? Fmt.day(day) : 'Tap to choose a day', style: t.labelSmall?.copyWith(color: c.muted)),
                ],
              ),
            ),
          ),
        ),
        IconButton(
          tooltip: 'Day after',
          onPressed: isToday ? null : () => onDay(dayAfter(day, 1)),
          icon: const Icon(Icons.chevron_right_rounded),
        ),
        if (!isToday) TextButton(onPressed: () => onDay(today), child: const Text('Today')),
      ],
    );
  }
}
