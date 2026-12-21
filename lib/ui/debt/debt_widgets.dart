import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../state/debts.dart';
import '../people/person_fields.dart';

Color debtStatusColor(BuildContext context, DebtStatus status) {
  final c = context.cash;
  final dark = Theme.of(context).brightness == Brightness.dark;
  return switch (status) {
    DebtStatus.overdue => c.outText,
    DebtStatus.dueToday || DebtStatus.dueSoon => dark ? const Color(0xFFFBBF24) : const Color(0xFFB45309),
    DebtStatus.settled => c.inText,
    DebtStatus.open => c.muted,
  };
}

IconData debtStatusIcon(DebtStatus status) => switch (status) {
  DebtStatus.overdue => Icons.error_outline_rounded,
  DebtStatus.dueToday => Icons.notifications_active_outlined,
  DebtStatus.dueSoon => Icons.schedule_rounded,
  DebtStatus.settled => Icons.check_circle_outline_rounded,
  DebtStatus.open => Icons.event_outlined,
};

class DueChip extends StatelessWidget {
  final PersonDebt debt;

  const DueChip(this.debt, {super.key});

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final status = debt.status(now);
    final color = debtStatusColor(context, status);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(20)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(debtStatusIcon(status), size: 14, color: color),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              debt.dueLabel(now),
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

class DebtAvatar extends StatelessWidget {
  final PersonDebt debt;
  final double radius;

  const DebtAvatar(this.debt, {super.key, this.radius = 20});

  @override
  Widget build(BuildContext context) {
    final status = debt.status(DateTime.now());
    final urgent = status == DebtStatus.overdue || status == DebtStatus.dueToday;
    return PersonAvatar(debt.person, radius: radius, ring: urgent ? debtStatusColor(context, status) : null);
  }
}

class OwedAmount extends StatelessWidget {
  final PersonDebt debt;
  final TextStyle? style;
  final CrossAxisAlignment align;

  const OwedAmount(this.debt, {super.key, this.style, this.align = CrossAxisAlignment.end});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final color = debt.isSettled ? c.muted : (debt.theyOwe ? c.inText : c.outText);
    return Column(
      crossAxisAlignment: align,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          Fmt.money(debt.balance.abs()),
          style: (style ?? t.titleMedium)?.copyWith(
            color: color,
            fontWeight: FontWeight.w700,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        Text(
          debt.isSettled ? 'Settled' : (debt.theyOwe ? 'You will get' : 'You will give'),
          style: t.labelSmall?.copyWith(color: color),
        ),
      ],
    );
  }
}

class DebtButton extends StatelessWidget {
  final String label;
  final IconData icon;
  final Color color;
  final VoidCallback? onTap;
  final double height;

  const DebtButton({
    super.key,
    required this.label,
    required this.icon,
    required this.color,
    required this.onTap,
    this.height = 50,
  });

  @override
  Widget build(BuildContext context) {
    return FilledButton(
      onPressed: onTap,
      style: FilledButton.styleFrom(
        backgroundColor: color,
        foregroundColor: Colors.white,
        minimumSize: Size.fromHeight(height),
        padding: const EdgeInsets.symmetric(horizontal: 6),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(7)),
        textStyle: TextStyle(fontSize: height >= 50 ? 17 : 15, fontWeight: FontWeight.w700),
      ),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [Icon(icon, size: 20), const SizedBox(width: 6), Text(label)],
        ),
      ),
    );
  }
}

({Color give, Color take, Color settle}) debtColors(BuildContext context) {
  final c = context.cash;
  final dark = Theme.of(context).brightness == Brightness.dark;
  return (give: c.outButton, take: c.inButton, settle: dark ? const Color(0xFF0E8A50) : AppTheme.brandColor);
}

const giveIcon = Icons.north_east_rounded;
const takeIcon = Icons.south_west_rounded;
const settleIcon = Icons.done_all_rounded;
