import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../data/models/models.dart';
import '../../state/rent.dart';
import '../dues/due_widgets.dart';

export '../dues/due_widgets.dart';

const addTenantIcon = Icons.person_add_alt_1_rounded;

({Color collect, Color add}) rentColors(BuildContext context) => dueColors(context);

String rentStatusLabel(TenancyState? t) {
  if (t == null) return 'Empty';
  if (t.dues.status == DueStatus.notStarted) return 'Moves in ${dayMonth(t.tenancy.startOn)}';
  return t.dues.statusLabel;
}

class RentStatusPill extends StatelessWidget {
  final TenancyState? tenancy;

  const RentStatusPill(this.tenancy, {super.key});

  @override
  Widget build(BuildContext context) => DueStatusPill(tenancy?.dues.status, rentStatusLabel(tenancy));
}

IconData unitIcon(String name) {
  final n = name.toLowerCase();
  if (RegExp(r'shop|store|stall|dukan|market').hasMatch(n)) return Icons.storefront_outlined;
  if (RegExp(r'flat|apartment|floor|portion|room').hasMatch(n)) return Icons.apartment_rounded;
  if (RegExp(r'office|plaza|warehouse|godown|plot').hasMatch(n)) return Icons.business_rounded;
  return Icons.home_outlined;
}

class UnitBadge extends StatelessWidget {
  final RentUnit unit;
  final TenancyState? tenancy;
  final double size;

  const UnitBadge(this.unit, this.tenancy, {super.key, this.size = 42});

  @override
  Widget build(BuildContext context) {
    final status = tenancy?.dues.status;
    final color = status == null || status == DueStatus.notPaid || status == DueStatus.settled
        ? (tenancy == null ? context.cash.muted : Theme.of(context).colorScheme.primary)
        : dueStatusColor(context, status);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: color.withValues(alpha: tenancy == null ? 0.12 : 0.14),
        borderRadius: BorderRadius.circular(size * 0.3),
      ),
      child: Icon(unitIcon(unit.name), size: size * 0.52, color: color),
    );
  }
}
