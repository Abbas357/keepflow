import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../data/models/models.dart';
import '../../state/committee.dart';
import '../shop/shop_widgets.dart' show categoryColors, tint, warnColor;

const collectIcon = Icons.south_west_rounded;
const payOutIcon = Icons.north_east_rounded;
const wheelIcon = Icons.casino_outlined;
const potIcon = Icons.emoji_events_outlined;

({Color collect, Color payOut}) committeeColors(BuildContext context) =>
    (collect: context.cash.inButton, payOut: context.cash.outButton);

Color memberColor(BuildContext context, CommitteeMember m) =>
    tint(context, categoryColors[m.index % categoryColors.length]);

String everyLabel(Committee c) => switch (c.every) {
  CommitteeEvery.weekly => 'Weekly',
  CommitteeEvery.monthly => 'Monthly',
  CommitteeEvery.days => c.everyDays == 1 ? 'Every day' : 'Every ${c.everyDays} days',
};

String dayLabel(DateTime day, DateTime today) {
  final d = daysBetween(today, day);
  if (d == 0) return 'Today';
  if (d == 1) return 'Tomorrow';
  if (d > 1) return 'In $d days';
  return d == -1 ? '1 day ago' : '${-d} days ago';
}

class MemberAvatar extends StatelessWidget {
  final CommitteeMember member;
  final double radius;

  const MemberAvatar(this.member, {super.key, this.radius = 18});

  @override
  Widget build(BuildContext context) {
    final color = memberColor(context, member);
    return CircleAvatar(
      radius: radius,
      backgroundColor: color.withValues(alpha: 0.16),
      foregroundColor: color,
      child: Text(
        member.person.initial,
        style: TextStyle(fontWeight: FontWeight.w800, fontSize: radius * 0.85),
      ),
    );
  }
}

Color payColor(BuildContext context, PayState state, {bool late = false}) {
  final c = context.cash;
  if (state == PayState.paid) return c.inText;
  if (late) return c.outText;
  return state == PayState.part ? warnColor(context) : c.muted;
}

class PayPill extends StatelessWidget {
  final PayState state;
  final bool late;

  const PayPill(this.state, {super.key, this.late = false});

  @override
  Widget build(BuildContext context) {
    final color = payColor(context, state, late: late);
    final label = state != PayState.paid && late ? 'Late' : state.label;
    final icon = switch (state) {
      PayState.paid => Icons.check_circle_rounded,
      PayState.part => Icons.timelapse_rounded,
      PayState.unpaid => late ? Icons.error_outline_rounded : Icons.radio_button_unchecked_rounded,
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(20)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: color),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: color),
          ),
        ],
      ),
    );
  }
}

class RoundBadge extends StatelessWidget {
  final CommitteeRound round;
  final double size;

  const RoundBadge(this.round, {super.key, this.size = 34});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final c = context.cash;
    final done = round.state == RoundState.done;
    final current = round.state == RoundState.current;
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: done ? c.inText : (current ? scheme.primary.withValues(alpha: 0.12) : Colors.transparent),
        border: Border.all(color: done ? c.inText : (current ? scheme.primary : c.hairline), width: current ? 2 : 1),
      ),
      child: done
          ? Icon(Icons.check_rounded, size: size * 0.55, color: Colors.white)
          : Text(
              '${round.number}',
              style: TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: size * 0.4,
                color: current ? scheme.primary : c.muted,
              ),
            ),
    );
  }
}

class PotBar extends StatelessWidget {
  final double collected;
  final double pot;
  final double height;

  const PotBar({super.key, required this.collected, required this.pot, this.height = 10});

  @override
  Widget build(BuildContext context) {
    final c = context.cash;
    final f = pot <= 0 ? 0.0 : (collected / pot).clamp(0.0, 1.0);
    return ClipRRect(
      borderRadius: BorderRadius.circular(height),
      child: SizedBox(
        height: height,
        child: Stack(
          fit: StackFit.expand,
          children: [
            ColoredBox(color: c.hairline),
            FractionallySizedBox(
              alignment: Alignment.centerLeft,
              widthFactor: f,
              child: ColoredBox(color: c.inText),
            ),
          ],
        ),
      ),
    );
  }
}
