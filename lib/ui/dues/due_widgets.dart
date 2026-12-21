import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../core/theme/app_theme.dart';
import '../../state/dues.dart';
import '../shop/shop_widgets.dart' show warnColor;

export '../shop/shop_widgets.dart' show moneyStyle, tint, warnColor;

const collectIcon = Icons.south_west_rounded;

({Color collect, Color add}) dueColors(BuildContext context) {
  final dark = Theme.of(context).brightness == Brightness.dark;
  return (collect: context.cash.inButton, add: dark ? const Color(0xFF0E8A50) : AppTheme.brandColor);
}

Color dueStatusColor(BuildContext context, DueStatus? status) {
  final c = context.cash;
  return switch (status) {
    DueStatus.overdue => c.outText,
    DueStatus.partPaid => warnColor(context),
    DueStatus.paid => c.inText,
    DueStatus.notStarted => Theme.of(context).colorScheme.primary,
    DueStatus.notPaid || DueStatus.settled || null => c.muted,
  };
}

IconData dueStatusIcon(DueStatus? status) => switch (status) {
  DueStatus.overdue => Icons.error_outline_rounded,
  DueStatus.partPaid => Icons.timelapse_rounded,
  DueStatus.paid => Icons.check_circle_outline_rounded,
  DueStatus.notPaid => Icons.radio_button_unchecked_rounded,
  DueStatus.notStarted => Icons.event_outlined,
  DueStatus.settled => Icons.done_all_rounded,
  null => Icons.meeting_room_outlined,
};

String dayMonth(DateTime d) => DateFormat('d MMM').format(d);

String dueDayText(int day) {
  if (day >= 31) return 'the last day';
  final tail = (day % 100 >= 11 && day % 100 <= 13)
      ? 'th'
      : switch (day % 10) {
          1 => 'st',
          2 => 'nd',
          3 => 'rd',
          _ => 'th',
        };
  return 'the $day$tail';
}

class DueStatusPill extends StatelessWidget {
  final DueStatus? status;
  final String label;

  const DueStatusPill(this.status, this.label, {super.key});

  @override
  Widget build(BuildContext context) {
    final color = dueStatusColor(context, status);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(20)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(dueStatusIcon(status), size: 14, color: color),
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
