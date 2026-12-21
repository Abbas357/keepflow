import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../state/bookings.dart';
import '../dues/due_widgets.dart';

export '../dues/due_widgets.dart';

const newBookingIcon = Icons.event_available_rounded;

({Color collect, Color add}) bookingColors(BuildContext context) => dueColors(context);

Color bookingStatusColor(BuildContext context, BookingState b) {
  final c = context.cash;
  if (b.overbooked || b.late) return c.outText;
  return switch (b.status) {
    BookingStatus.booked => Theme.of(context).colorScheme.primary,
    BookingStatus.out => warnColor(context),
    BookingStatus.returned => b.owing ? c.outText : c.inText,
    BookingStatus.cancelled => c.muted,
  };
}

IconData bookingStatusIcon(BookingState b) {
  if (b.overbooked) return Icons.warning_amber_rounded;
  if (b.late) return Icons.alarm_rounded;
  return switch (b.status) {
    BookingStatus.booked => Icons.event_outlined,
    BookingStatus.out => Icons.local_shipping_outlined,
    BookingStatus.returned => Icons.assignment_turned_in_outlined,
    BookingStatus.cancelled => Icons.event_busy_outlined,
  };
}

class BookingStatusPill extends StatelessWidget {
  final BookingState booking;

  const BookingStatusPill(this.booking, {super.key});

  @override
  Widget build(BuildContext context) {
    final b = booking;
    final color = bookingStatusColor(context, b);
    final label = b.overbooked ? 'Overbooked by ${b.overBy}' : b.statusLabel;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(20)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(bookingStatusIcon(b), size: 14, color: color),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: color),
            ),
          ),
        ],
      ),
    );
  }
}

/// The first day of the booking on a small calendar leaf, in the colour of how it stands.
class BookingBadge extends StatelessWidget {
  final BookingState booking;
  final double size;

  const BookingBadge(this.booking, {super.key, this.size = 44});

  @override
  Widget build(BuildContext context) {
    final color = bookingStatusColor(context, booking);
    final t = Theme.of(context).textTheme;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(size * 0.26)),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            DateFormat('MMM').format(booking.starts).toUpperCase(),
            style: t.labelSmall?.copyWith(color: color, fontSize: size * 0.2, height: 1, fontWeight: FontWeight.w700),
          ),
          Text(
            '${booking.starts.day}',
            style: t.titleMedium?.copyWith(color: color, fontSize: size * 0.4, height: 1.1, fontWeight: FontWeight.w800),
          ),
        ],
      ),
    );
  }
}

class BookingTile extends StatelessWidget {
  final BookingState booking;
  final bool selected;
  final VoidCallback onTap;

  /// What the tile says under the name, in place of the dates.
  final String? under;

  const BookingTile({super.key, required this.booking, required this.onTap, this.selected = false, this.under});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final scheme = Theme.of(context).colorScheme;
    final b = booking;
    final cancelled = b.booking.cancelled;
    final (amount, note) = b.owing
        ? (Fmt.money(b.balance), 'to collect')
        : (Fmt.money(b.value), cancelled ? (b.paid >= 0.005 ? 'kept' : 'cancelled') : 'paid');
    return Material(
      color: selected ? scheme.primary.withValues(alpha: 0.08) : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          child: Row(
            children: [
              BookingBadge(b),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      b.name,
                      style: t.bodyLarge?.copyWith(fontWeight: FontWeight.w600, color: cancelled ? c.muted : null),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      under ?? '${b.when}  ·  ${b.things}',
                      style: t.bodySmall?.copyWith(color: c.muted),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 4),
                    BookingStatusPill(b),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    amount,
                    style: moneyStyle(
                      t.titleMedium,
                      color: cancelled ? c.muted : (b.owing ? (b.booking.returned ? c.outText : null) : c.inText),
                    ),
                  ),
                  Text(note, style: t.labelSmall?.copyWith(color: c.muted)),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A sum on its own line: a label on the left, money on the right.
class BookingSum extends StatelessWidget {
  final String label;
  final String value;
  final bool strong;
  final Color? color;

  const BookingSum(this.label, this.value, {super.key, this.strong = false, this.color});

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

/// A warning in a tinted box, with an optional button.
class BookingNotice extends StatelessWidget {
  final String text;
  final IconData icon;
  final Color? color;
  final Widget? action;

  const BookingNotice(this.text, {super.key, this.icon = Icons.warning_amber_rounded, this.color, this.action});

  @override
  Widget build(BuildContext context) {
    final tone = color ?? warnColor(context);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: tone.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(AppTheme.radius)),
      child: Row(
        children: [
          Icon(icon, color: tone),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: Theme.of(context).textTheme.bodySmall)),
          ?action,
        ],
      ),
    );
  }
}

/// A month: each booked day marked with how many bookings it has, a day with a clash in red.
class BookingCalendar extends StatelessWidget {
  final DateTime month;
  final DateTime selected;
  final DateTime today;
  final Map<int, int> marks;
  final Set<int> clashes;
  final ValueChanged<DateTime> onDay;
  final ValueChanged<DateTime> onMonth;

  const BookingCalendar({
    super.key,
    required this.month,
    required this.selected,
    required this.today,
    required this.marks,
    this.clashes = const {},
    required this.onDay,
    required this.onMonth,
  });

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final scheme = Theme.of(context).colorScheme;
    final first = DateTime(month.year, month.month);
    final days = DateTime(month.year, month.month + 1, 0).day;
    final lead = (first.weekday + 6) % 7;
    final names = [for (var i = 0; i < 7; i++) DateFormat('E').format(DateTime(2027, 1, 4 + i)).substring(0, 2)];
    final cells = lead + days;
    final rows = (cells / 7).ceil();

    Widget day(int n) {
      final d = DateTime(month.year, month.month, n);
      final isSelected = d == DateTime(selected.year, selected.month, selected.day);
      final isToday = d == DateTime(today.year, today.month, today.day);
      final count = marks[n] ?? 0;
      final clash = clashes.contains(n);
      final mark = clash ? c.outText : scheme.primary;
      return Padding(
        padding: const EdgeInsets.all(2),
        child: Material(
          color: isSelected ? scheme.primary : (count > 0 ? mark.withValues(alpha: 0.1) : Colors.transparent),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: isToday && !isSelected ? BorderSide(color: scheme.primary, width: 1.5) : BorderSide.none,
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => onDay(d),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  '$n',
                  style: t.bodyMedium?.copyWith(
                    fontWeight: count > 0 || isToday ? FontWeight.w700 : null,
                    color: isSelected ? scheme.onPrimary : null,
                  ),
                ),
                const SizedBox(height: 3),
                SizedBox(
                  height: 6,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      for (var i = 0; i < (count > 3 ? 3 : count); i++)
                        Container(
                          width: 5,
                          height: 5,
                          margin: const EdgeInsets.symmetric(horizontal: 1),
                          decoration: BoxDecoration(color: isSelected ? scheme.onPrimary : mark, shape: BoxShape.circle),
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
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            IconButton(
              tooltip: 'Month before',
              onPressed: () => onMonth(DateTime(month.year, month.month - 1)),
              icon: const Icon(Icons.chevron_left_rounded),
            ),
            Expanded(
              child: Text(Fmt.month(month), textAlign: TextAlign.center, style: t.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
            ),
            IconButton(
              tooltip: 'Month after',
              onPressed: () => onMonth(DateTime(month.year, month.month + 1)),
              icon: const Icon(Icons.chevron_right_rounded),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Row(
          children: [
            for (final n in names)
              Expanded(
                child: Text(n, textAlign: TextAlign.center, style: t.labelSmall?.copyWith(color: c.muted, fontWeight: FontWeight.w600)),
              ),
          ],
        ),
        const SizedBox(height: 4),
        for (var r = 0; r < rows; r++)
          Row(
            children: [
              for (var col = 0; col < 7; col++)
                Expanded(
                  child: AspectRatio(
                    aspectRatio: 1.05,
                    child: () {
                      final n = r * 7 + col - lead + 1;
                      return n < 1 || n > days ? const SizedBox() : day(n);
                    }(),
                  ),
                ),
            ],
          ),
      ],
    );
  }
}

/// The days of [month] on which a booking is overbooked.
Set<int> clashDays(BookingBook book, DateTime month) {
  final out = <int>{};
  for (final b in book.overbooked) {
    for (var d = dayOf(b.span.from); d.isBefore(b.span.to); d = dayAfter(d, 1)) {
      if (d.year == month.year && d.month == month.month) out.add(d.day);
    }
  }
  return out;
}
