import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../state/bills_controller.dart';
import 'bills_widgets.dart';

Color dayMarkColor(BuildContext context, DayMark mark) => switch (mark) {
  DayMark.paid => context.cash.inText,
  DayMark.skipped => context.cash.muted,
  DayMark.overdue => context.cash.outText,
  DayMark.due => warnColor(context),
};

class MonthView extends StatelessWidget {
  final BillsBook book;

  final DateTime month;
  final DateTime? selected;

  final int weekStart;
  final ValueChanged<DateTime?> onDay;
  final ValueChanged<DateTime> onMonth;

  const MonthView({
    super.key,
    required this.book,
    required this.month,
    required this.selected,
    required this.weekStart,
    required this.onDay,
    required this.onMonth,
  });

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final scheme = Theme.of(context).colorScheme;
    final first = DateTime(month.year, month.month);
    final last = DateTime(month.year, month.month + 1, 0);
    final today = book.today;
    final marks = book.marks(first, last);
    final byDay = <int, List<DayMark>>{};
    for (final (_, day, mark, _) in marks) {
      (byDay[day.day] ??= []).add(mark);
    }
    final total = marks.where((m) => m.$3 != DayMark.skipped).fold(0.0, (s, m) => s + m.$4);
    final bills = {for (final m in marks) m.$1.bill.id}.length;
    final lead = (first.weekday - weekStart) % 7;
    final cells = lead + last.day;
    final thisMonth = first.year == today.year && first.month == today.month;

    Widget cell(int day) {
      final date = DateTime(first.year, first.month, day);
      final dots = byDay[day] ?? const [];
      final isToday = date.isAtSameMomentAs(today);
      final isPicked = selected != null && date.isAtSameMomentAs(selected!);
      return Semantics(
        button: dots.isNotEmpty,
        selected: isPicked,
        label:
            '${Fmt.day(date)}, ${dots.isEmpty ? 'no bills' : '${dots.length} ${dots.length == 1 ? 'bill' : 'bills'}'}',
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: dots.isEmpty ? null : () => onDay(isPicked ? null : date),
          child: Container(
            margin: const EdgeInsets.all(2),
            decoration: BoxDecoration(
              color: isPicked ? scheme.primary.withValues(alpha: 0.14) : null,
              borderRadius: BorderRadius.circular(10),
              border: isToday ? Border.all(color: scheme.primary, width: 1.5) : null,
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  '$day',
                  style: t.bodyMedium?.copyWith(
                    fontWeight: dots.isEmpty ? FontWeight.w400 : FontWeight.w700,
                    color: dots.isEmpty ? c.muted : scheme.onSurface,
                  ),
                ),
                const SizedBox(height: 3),
                SizedBox(
                  height: 7,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      for (final m in dots.take(3))
                        Container(
                          width: 7,
                          height: 7,
                          margin: const EdgeInsets.symmetric(horizontal: 1),
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: m == DayMark.due ? null : dayMarkColor(context, m),
                            border: m == DayMark.due ? Border.all(color: dayMarkColor(context, m), width: 1.6) : null,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            IconButton(
              tooltip: 'Month before',
              icon: const Icon(Icons.chevron_left_rounded),
              onPressed: () => onMonth(DateTime(first.year, first.month - 1)),
            ),
            Expanded(
              child: Text(Fmt.month(first), style: t.titleMedium, textAlign: TextAlign.center),
            ),
            if (!thisMonth) TextButton(onPressed: () => onMonth(today), child: const Text('Today')),
            IconButton(
              tooltip: 'Month after',
              icon: const Icon(Icons.chevron_right_rounded),
              onPressed: () => onMonth(DateTime(first.year, first.month + 1)),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Row(
          children: [
            for (var i = 0; i < 7; i++)
              Expanded(
                child: Text(
                  const ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'][(weekStart - 1 + i) % 7],
                  textAlign: TextAlign.center,
                  style: t.labelSmall?.copyWith(color: c.muted),
                ),
              ),
          ],
        ),
        const SizedBox(height: 4),
        for (var row = 0; row * 7 < cells; row++)
          SizedBox(
            height: 46,
            child: Row(
              children: [
                for (var col = 0; col < 7; col++)
                  Expanded(
                    child: () {
                      final i = row * 7 + col - lead;
                      return i < 0 || i >= last.day ? const SizedBox() : cell(i + 1);
                    }(),
                  ),
              ],
            ),
          ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 14,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (final (mark, label) in [
              (DayMark.paid, 'Paid'),
              (DayMark.due, 'To pay'),
              (DayMark.overdue, 'Late'),
              (DayMark.skipped, 'Skipped'),
            ])
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 9,
                    height: 9,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: mark == DayMark.due ? null : dayMarkColor(context, mark),
                      border: mark == DayMark.due ? Border.all(color: dayMarkColor(context, mark), width: 1.6) : null,
                    ),
                  ),
                  const SizedBox(width: 5),
                  Text(label, style: t.labelMedium),
                ],
              ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          bills == 0
              ? 'No bills fall in ${Fmt.month(first)}.'
              : '${Fmt.money(total)} in ${Fmt.month(first)}, $bills ${bills == 1 ? 'bill' : 'bills'}',
          style: t.bodySmall?.copyWith(color: c.muted),
        ),
      ],
    );
  }
}
