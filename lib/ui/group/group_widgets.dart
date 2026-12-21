import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../data/models/models.dart';
import '../../state/group.dart';
import '../shop/shop_widgets.dart' show categoryColors, moneyStyle, tint;

const addExpenseIcon = Icons.add_shopping_cart_rounded;
const settleUpIcon = Icons.handshake_outlined;

({Color spend, Color settle}) groupColors(BuildContext context) {
  final dark = Theme.of(context).brightness == Brightness.dark;
  return (spend: context.cash.outButton, settle: dark ? const Color(0xFF0E8A50) : AppTheme.brandColor);
}

Color personColor(BuildContext context, GroupPerson p) =>
    tint(context, categoryColors[p.index % categoryColors.length]);

Color balanceColor(BuildContext context, int cents) {
  final c = context.cash;
  return cents > 0 ? c.inText : (cents < 0 ? c.outText : c.muted);
}

String balanceLabel(GroupPerson p, int cents) {
  if (cents == 0) return 'Settled up';
  if (p.isMe) return cents > 0 ? 'You are owed' : 'You owe';
  return cents > 0 ? 'Gets back' : 'Owes';
}

String money(int cents) => Fmt.money(fromCents(cents.abs()));

class GroupAvatar extends StatelessWidget {
  final GroupPerson person;
  final double radius;

  const GroupAvatar(this.person, {super.key, this.radius = 18});

  @override
  Widget build(BuildContext context) {
    final color = personColor(context, person);
    return Container(
      padding: const EdgeInsets.all(1.5),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: person.isMe ? color : Colors.transparent, width: 1.5),
      ),
      child: CircleAvatar(
        radius: radius,
        backgroundColor: color.withValues(alpha: person.left ? 0.08 : 0.16),
        foregroundColor: person.left ? context.cash.muted : color,
        child: Text(person.person.initial, style: TextStyle(fontWeight: FontWeight.w800, fontSize: radius * 0.85)),
      ),
    );
  }
}

class GroupTag extends StatelessWidget {
  final String label;
  final Color? color;

  const GroupTag(this.label, {super.key, this.color});

  @override
  Widget build(BuildContext context) {
    final c = color ?? context.cash.muted;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(color: c.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(6)),
      child: Text(label, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: c)),
    );
  }
}

class BalanceBar extends StatelessWidget {
  final int cents;
  final int largest;

  const BalanceBar({super.key, required this.cents, required this.largest});

  @override
  Widget build(BuildContext context) {
    final c = context.cash;
    final f = largest <= 0 ? 0.0 : (cents.abs() / largest).clamp(0.0, 1.0);
    final color = balanceColor(context, cents);
    Widget half(bool right) => Expanded(
      child: Align(
        alignment: right ? Alignment.centerLeft : Alignment.centerRight,
        child: FractionallySizedBox(
          widthFactor: (cents > 0) == right && cents != 0 ? f : 0,
          child: Container(
            height: 6,
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.horizontal(
                left: right ? Radius.zero : const Radius.circular(3),
                right: right ? const Radius.circular(3) : Radius.zero,
              ),
            ),
          ),
        ),
      ),
    );
    return SizedBox(
      height: 6,
      child: Stack(
        children: [
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(color: c.hairline.withValues(alpha: 0.6), borderRadius: BorderRadius.circular(3)),
            ),
          ),
          Row(children: [half(false), Container(width: 2, color: c.muted), half(true)]),
        ],
      ),
    );
  }
}

class SignedAmount extends StatelessWidget {
  final int cents;
  final String label;
  final TextStyle? style;
  final CrossAxisAlignment align;

  const SignedAmount(this.cents, this.label, {super.key, this.style, this.align = CrossAxisAlignment.end});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final color = balanceColor(context, cents);
    return Column(
      crossAxisAlignment: align,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(money(cents), style: moneyStyle(style ?? t.titleMedium, color: color)),
        Text(label, style: t.labelSmall?.copyWith(color: color)),
      ],
    );
  }
}

class DayBlock extends StatelessWidget {
  final DateTime day;
  final Color? color;

  const DayBlock(this.day, {super.key, this.color});

  static const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

  @override
  Widget build(BuildContext context) {
    final c = color ?? Theme.of(context).colorScheme.primary;
    return Container(
      width: 44,
      height: 46,
      decoration: BoxDecoration(color: c.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(10)),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            '${day.day}',
            style: TextStyle(fontSize: 17, height: 1.1, fontWeight: FontWeight.w800, color: c),
          ),
          Text(_months[day.month - 1], style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: c)),
        ],
      ),
    );
  }
}

String paidByLine(GroupBook book, ExpenseLine l) {
  final who = [
    for (final id in l.payers.keys) book.person(id)?.label ?? 'Someone',
  ];
  if (who.isEmpty) return 'Still arriving from another device';
  final names = who.length <= 2 ? who.join(' and ') : '${who.length} people';
  return '$names paid';
}

String splitLine(GroupBook book, ExpenseLine l) {
  final n = l.shares.length;
  final how = switch (l.expense.split) {
    GroupSplit.equal => 'Split equally',
    GroupSplit.exact => 'Split by amounts',
    GroupSplit.shares => 'Split by shares',
    GroupSplit.percent => 'Split by percentage',
  };
  if (n == 1) return 'All for ${book.person(l.shares.keys.single)?.label ?? 'someone'}';
  return '$how between $n';
}

String? weightLabel(GroupSplit split, double? weight) {
  if (weight == null) return null;
  final n = Fmt.number(weight);
  return switch (split) {
    GroupSplit.shares => weight == 1 ? '1 share' : '$n shares',
    GroupSplit.percent => '$n%',
    _ => null,
  };
}

String plain(double v) {
  final s = v.toStringAsFixed(2);
  if (s.endsWith('.00')) return s.substring(0, s.length - 3);
  return s.endsWith('0') ? s.substring(0, s.length - 1) : s;
}
