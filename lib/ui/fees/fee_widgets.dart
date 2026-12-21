import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../data/models/models.dart';
import '../../state/fees.dart';
import '../dues/due_widgets.dart';
import '../people/person_fields.dart';

export '../dues/due_widgets.dart';

const addMemberIcon = Icons.person_add_alt_1_rounded;
const groupIcon = Icons.groups_2_outlined;

String feeStatusLabel(MemberState s) {
  final status = s.status;
  if (status == DueStatus.notStarted) return 'Joins ${dayMonth(s.member.joinedOn)}';
  if (status == DueStatus.settled) return s.left ? 'Left' : 'Settled';
  if (status != s.dues.status) return status == DueStatus.partPaid ? 'Part paid' : 'Not paid';
  return s.dues.statusLabel;
}

class FeeStatusPill extends StatelessWidget {
  final MemberState member;

  const FeeStatusPill(this.member, {super.key});

  @override
  Widget build(BuildContext context) => DueStatusPill(member.status, feeStatusLabel(member));
}

String groupTerms(FeeGroup g, double fee) =>
    '${Fmt.money(fee)} a month, due ${g.dueDay == FeeGroup.joiningDay ? 'on the day each joined' : 'on ${dueDayText(g.dueDay)}'}';

class MemberAvatar extends StatelessWidget {
  final MemberState member;
  final double radius;

  const MemberAvatar(this.member, {super.key, this.radius = 20});

  @override
  Widget build(BuildContext context) {
    final p = member.person;
    final ring = member.status == DueStatus.overdue ? dueStatusColor(context, DueStatus.overdue) : null;
    if (p != null) return PersonAvatar(p, radius: radius, ring: ring);
    return Padding(
      padding: const EdgeInsets.all(2),
      child: CircleAvatar(radius: radius, child: Icon(Icons.person_outline, size: radius)),
    );
  }
}

class GroupBadge extends StatelessWidget {
  final String name;
  final bool selected;
  final double size;

  const GroupBadge(this.name, {super.key, this.selected = false, this.size = 36});

  @override
  Widget build(BuildContext context) {
    final color = selected ? Theme.of(context).colorScheme.primary : context.cash.muted;
    final n = name.trim();
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: color.withValues(alpha: 0.13), borderRadius: BorderRadius.circular(size * 0.3)),
      child: n.isEmpty
          ? Icon(groupIcon, size: size * 0.5, color: color)
          : Text(
              String.fromCharCode(n.runes.first).toUpperCase(),
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: size * 0.42, color: color),
            ),
    );
  }
}

class FactChip extends StatelessWidget {
  final String text;
  final Color? color;

  const FactChip(this.text, {super.key, this.color});

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
    decoration: BoxDecoration(
      color: color?.withValues(alpha: 0.12) ?? Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.6),
      borderRadius: BorderRadius.circular(20),
    ),
    child: Text(text, style: Theme.of(context).textTheme.labelMedium?.copyWith(color: color)),
  );
}
