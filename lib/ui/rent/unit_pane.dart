import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/responsive.dart';
import '../../state/rent_controller.dart';
import '../../state/settings_controller.dart';
import '../debt/debt_widgets.dart' show DebtButton;
import '../dues/month_grid.dart';
import '../people/person_fields.dart';
import '../people/send_reminder.dart';
import '../widgets/common.dart';
import 'collect_form.dart';
import 'rent_dialogs.dart';
import 'rent_receipt.dart';
import 'rent_widgets.dart';
import 'tenant_form.dart';

class UnitPage extends StatelessWidget {
  final String unitId;

  const UnitPage({super.key, required this.unitId});

  @override
  Widget build(BuildContext context) {
    final name = context.select<RentController, String?>((r) => r.unit(unitId)?.unit.name);
    return Scaffold(
      appBar: AppBar(title: Text(name ?? 'Unit')),
      body: UnitPane(unitId: unitId, onGone: () => Navigator.maybePop(context)),
    );
  }
}

class TenancyPage extends StatelessWidget {
  final String tenancyId;

  const TenancyPage({super.key, required this.tenancyId});

  @override
  Widget build(BuildContext context) {
    final rent = context.watch<RentController>();
    final t = rent.tenancy(tenancyId);
    final side = context.isPhone ? 16.0 : 24.0;
    return Scaffold(
      appBar: AppBar(title: Text(t?.name ?? 'Tenant')),
      body: t == null
          ? const EmptyState(icon: Icons.person_off_outlined, title: 'Not here any more', message: 'This tenant was deleted.')
          : ListView(
              padding: EdgeInsets.fromLTRB(side, 16, side, 24).clearOfSystemBars(context),
              children: [
                TenancyCard(tenancy: t, onGone: () => Navigator.maybePop(context)),
                const SizedBox(height: 12),
                _GridCard(tenancy: t),
                const SizedBox(height: 12),
                _History(tenancy: t),
              ],
            ),
    );
  }
}

class UnitPane extends StatelessWidget {
  final String unitId;

  final VoidCallback? onGone;

  const UnitPane({super.key, required this.unitId, this.onGone});

  Future<void> _menu(BuildContext context, String action, UnitState u) async {
    final rent = context.read<RentController>();
    switch (action) {
      case 'edit':
        await openUnitForm(context, unit: u.unit);
      case 'cost':
        await openCostForm(context, u.unit);
      case 'delete':
        final n = u.all.length;
        final ok = await confirm(
          context,
          title: 'Delete ${u.unit.name}?',
          message: n == 0
              ? 'The unit and its costs will be removed from this account.'
              : 'The unit, its costs and $n ${n == 1 ? 'tenant' : 'tenants'} with every payment will be removed. '
                    'To keep the history when a tenant leaves, close the tenancy instead.',
        );
        if (!ok) return;
        await rent.deleteUnit(u.unit);
        onGone?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    final rent = context.watch<RentController>();
    final u = rent.unit(unitId);
    if (u == null) {
      return const EmptyState(
        icon: Icons.home_work_outlined,
        title: 'Not here any more',
        message: 'This unit was deleted from the account.',
      );
    }
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final side = context.isPhone ? 16.0 : 24.0;
    final tenant = u.tenant;

    return ListView(
      padding: EdgeInsets.fromLTRB(side, 16, side, 24).clearOfSystemBars(context),
      children: [
        Row(
          children: [
            UnitBadge(u.unit, tenant, size: 48),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(u.unit.name, style: t.titleLarge, overflow: TextOverflow.ellipsis),
                  if (u.unit.address.isNotEmpty)
                    Text(u.unit.address, style: t.bodySmall?.copyWith(color: c.muted), overflow: TextOverflow.ellipsis),
                ],
              ),
            ),
            if (rent.canEdit)
              PopupMenuButton<String>(
                tooltip: 'Unit options',
                onSelected: (v) => _menu(context, v, u),
                itemBuilder: (_) => [
                  const PopupMenuItem(value: 'edit', child: Text('Edit unit')),
                  const PopupMenuItem(value: 'cost', child: Text('Add a cost')),
                  const PopupMenuItem(
                    value: 'delete',
                    child: Text('Delete unit', style: TextStyle(color: AppTheme.errorColor)),
                  ),
                ],
              ),
          ],
        ),
        const SizedBox(height: 14),
        if (tenant != null) ...[
          TenancyCard(tenancy: tenant),
          const SizedBox(height: 12),
          _GridCard(tenancy: tenant),
          const SizedBox(height: 12),
          _History(tenancy: tenant),
        ] else
          _EmptyCard(unit: u),
        const SizedBox(height: 12),
        _EarnsCard(unit: u),
        if (u.others.isNotEmpty) ...[
          const SizedBox(height: 18),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
            child: Text('Tenants before', style: t.titleSmall?.copyWith(color: c.muted)),
          ),
          Card(
            margin: EdgeInsets.zero,
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                for (final (i, o) in u.others.indexed) ...[
                  if (i > 0) Divider(height: 1, indent: 66, color: c.hairline),
                  _EarlierTile(tenancy: o),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _EmptyCard extends StatelessWidget {
  final UnitState unit;

  const _EmptyCard({required this.unit});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final rent = context.watch<RentController>();
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          children: [
            Icon(Icons.meeting_room_outlined, size: 36, color: c.muted),
            const SizedBox(height: 8),
            Text('Empty', style: t.titleMedium),
            const SizedBox(height: 4),
            Text(
              unit.others.isEmpty ? 'No tenant yet.' : 'The last tenant left. It can take a new one.',
              style: t.bodySmall?.copyWith(color: c.muted),
              textAlign: TextAlign.center,
            ),
            if (rent.canEdit) ...[
              const SizedBox(height: 14),
              SizedBox(
                width: 220,
                child: DebtButton(
                  label: 'Add tenant',
                  icon: addTenantIcon,
                  color: rentColors(context).add,
                  height: 46,
                  onTap: () => openTenantForm(context, unitId: unit.unit.id),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class TenancyCard extends StatelessWidget {
  final TenancyState tenancy;

  final VoidCallback? onGone;

  const TenancyCard({super.key, required this.tenancy, this.onGone});

  Future<void> _menu(BuildContext context, String action) async {
    final rent = context.read<RentController>();
    final s = tenancy;
    switch (action) {
      case 'edit':
        await openTenantForm(context, tenancyId: s.id);
      case 'rent':
        await openChangeRent(context, s);
      case 'leave':
        await openLeave(context, s);
      case 'stay':
        await rent.stay(s.tenancy);
      case 'delete':
        final n = s.payments.length;
        final ok = await confirm(
          context,
          title: 'Delete ${s.name}?',
          message:
              'The tenant${n == 0 ? '' : ' and $n ${n == 1 ? 'payment' : 'payments'}'} will be removed, as if never entered. '
              'When a tenant moves out, use Tenant leaving instead to keep the history.',
        );
        if (!ok) return;
        await rent.deleteTenancy(s.tenancy);
        onGone?.call();
    }
  }

  void _remind(BuildContext context) {
    final rent = context.read<RentController>();
    final unit = rent.book.unitOf(tenancy.id);
    unawaited(
      showSendReminder(
        context,
        person: tenancy.person,
        message: rentAskText(tenancy, unit?.unit.name ?? 'your unit'),
        subject: 'Rent reminder',
        country: context.read<SettingsController>().country,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final rent = context.watch<RentController>();
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final s = tenancy;
    final ten = s.tenancy;
    final person = s.person;
    final statusColor = dueStatusColor(context, s.dues.status);
    final upTo = s.dues.paidUpTo;
    final next = s.nextChange;
    final advance = ten.advance < 0.005
        ? null
        : 'Advance ${Fmt.money(ten.advance)}${ten.advanceReturned ? ', returned' : ten.advanceKept ? ', kept' : ' held'}';
    final facts = [
      '${Fmt.money(s.rentNow)} a month, due on ${dueDayText(ten.dueDay)}',
      ?advance,
      s.left
          ? '${Fmt.dayShort(ten.startOn)} to ${Fmt.dayShort(ten.endOn!)}'
          : s.started
          ? 'Since ${Fmt.dayShort(ten.startOn)}'
          : 'Moves in ${Fmt.dayShort(ten.startOn)}',
      if (s.leaving) 'Leaving ${Fmt.dayShort(ten.endOn!)}',
      if (next != null) '${Fmt.money(next.amount)} from ${Fmt.month(next.fromMonth)}',
      if (ten.note.isNotEmpty) ten.note,
    ];
    final canPay = rent.canEdit && (!s.left || s.owing);

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                if (person != null) PersonAvatar(person, radius: 20, ring: s.dues.lateDays > 0 ? statusColor : null),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(s.name, style: t.titleMedium, overflow: TextOverflow.ellipsis),
                      if ((person?.phone ?? '').isNotEmpty)
                        Text(person!.phone, style: t.bodySmall?.copyWith(color: c.muted)),
                      const SizedBox(height: 6),
                      RentStatusPill(s),
                    ],
                  ),
                ),
                if (rent.canEdit)
                  PopupMenuButton<String>(
                    tooltip: 'Tenant options',
                    onSelected: (v) => _menu(context, v),
                    itemBuilder: (_) => [
                      const PopupMenuItem(value: 'edit', child: Text('Edit tenant')),
                      if (!s.left) const PopupMenuItem(value: 'rent', child: Text('Change the rent')),
                      if (ten.endOn == null)
                        const PopupMenuItem(value: 'leave', child: Text('Tenant leaving'))
                      else if (s.leaving || rent.book.unitOf(s.id)?.tenant == null)
                        const PopupMenuItem(value: 'stay', child: Text('Not leaving after all')),
                      const PopupMenuItem(
                        value: 'delete',
                        child: Text('Delete tenant', style: TextStyle(color: AppTheme.errorColor)),
                      ),
                    ],
                  ),
              ],
            ),
            const SizedBox(height: 16),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                s.owing ? Fmt.money(s.dues.owed) : (upTo == null ? Fmt.money(0) : 'Paid up'),
                style: moneyStyle(t.headlineMedium, weight: FontWeight.w800, color: s.owing ? statusColor : c.inText),
              ),
            ),
            Text(
              s.owing
                  ? 'owed for ${monthsText([for (final m in s.dues.unpaid) m.month])}'
                  : upTo != null
                  ? 'to the end of ${Fmt.month(upTo)}'
                  : 'nothing owed yet',
              style: t.bodyMedium?.copyWith(color: c.muted),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final f in facts)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.6),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(f, style: t.labelMedium),
                  ),
              ],
            ),
            if (canPay) ...[
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: DebtButton(
                      label: 'Collect rent',
                      icon: collectIcon,
                      color: rentColors(context).collect,
                      height: 46,
                      onTap: () => openCollectForm(context, tenancyId: s.id),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(46)),
                      onPressed: () => _remind(context),
                      icon: const Icon(Icons.send_outlined, size: 18),
                      label: const FittedBox(fit: BoxFit.scaleDown, child: Text('Send a reminder')),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _GridCard extends StatelessWidget {
  final TenancyState tenancy;

  const _GridCard({required this.tenancy});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final late = tenancy.dues.unpaid.where((m) => m.dueOn.isBefore(tenancy.today)).length;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(child: Text('Month by month', style: t.titleSmall)),
                if (late > 0)
                  Text(
                    '$late ${late == 1 ? 'month' : 'months'} late',
                    style: t.labelMedium?.copyWith(color: c.outText, fontWeight: FontWeight.w700),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            MonthGrid(dues: tenancy.dues),
          ],
        ),
      ),
    );
  }
}

class _History extends StatelessWidget {
  final TenancyState tenancy;

  const _History({required this.tenancy});

  @override
  Widget build(BuildContext context) {
    final rent = context.watch<RentController>();
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final s = tenancy;
    final payments = s.payments.reversed.toList();
    final changes = s.changes.reversed.toList();
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
            child: Row(
              children: [
                Expanded(child: Text('Payments', style: t.titleSmall)),
                Text(Fmt.money(s.paidTotal), style: moneyStyle(t.titleSmall, color: c.inText)),
              ],
            ),
          ),
          if (payments.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
              child: Text('No rent collected yet.', style: t.bodySmall?.copyWith(color: c.muted)),
            ),
          for (final (i, p) in payments.indexed) ...[
            if (i > 0) Divider(height: 1, indent: 16, color: c.hairline),
            ListTile(
              dense: true,
              leading: CircleAvatar(
                radius: 16,
                backgroundColor: c.inSoft,
                child: Icon(Icons.receipt_long_outlined, size: 16, color: c.inText),
              ),
              title: Text(
                monthsText([for (final m in s.dues.covers[p.id] ?? const <(DateTime, double)>[]) m.$1]).ifEmpty('Paid'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                [Fmt.dayShort(p.occurredAt), if (p.note.isNotEmpty) p.note].join('  ·  '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: Text(Fmt.money(p.amount), style: moneyStyle(t.titleSmall, color: c.inText)),
              onTap: () => showRentReceipt(context, tenancyId: s.id, paymentId: p.id),
            ),
          ],
          if (changes.isNotEmpty) ...[
            Divider(height: 1, color: c.hairline),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: Text('Rent changes', style: t.titleSmall),
            ),
            for (final ch in changes)
              ListTile(
                dense: true,
                leading: Icon(Icons.trending_up_rounded, color: c.muted),
                title: Text('${Fmt.money(ch.amount)} a month'),
                subtitle: Text('From ${Fmt.month(ch.fromMonth)}'),
                trailing: rent.canEdit
                    ? IconButton(
                        tooltip: 'Take back this change',
                        icon: const Icon(Icons.close_rounded, size: 18),
                        onPressed: () async {
                          final ok = await confirm(
                            context,
                            title: 'Take back this rent change?',
                            message: 'From ${Fmt.month(ch.fromMonth)} the rent goes back to what it was before.',
                            confirmLabel: 'Take back',
                          );
                          if (ok) await rent.deleteChange(ch);
                        },
                      )
                    : null,
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: Text(
                'Started at ${Fmt.money(s.tenancy.rent)} in ${Fmt.month(s.tenancy.startOn)}.',
                style: t.bodySmall?.copyWith(color: c.muted),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

extension on String {
  String ifEmpty(String other) => isEmpty ? other : this;
}

class _EarnsCard extends StatefulWidget {
  final UnitState unit;

  const _EarnsCard({required this.unit});

  @override
  State<_EarnsCard> createState() => _EarnsCardState();
}

class _EarnsCardState extends State<_EarnsCard> {
  int _year = DateTime.now().year;

  @override
  Widget build(BuildContext context) {
    final rent = context.watch<RentController>();
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final u = widget.unit;
    final years = u.years;
    final i = years.indexOf(_year);
    final collected = u.collectedIn(_year);
    final costs = u.costsIn(_year);
    final earned = collected - costs;
    final list = u.costs.where((x) => x.occurredAt.year == _year).toList();

    Widget figure(String label, double value, Color color) => Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: t.labelSmall?.copyWith(color: c.muted)),
          const SizedBox(height: 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(Fmt.money(value), style: moneyStyle(t.titleMedium, color: color)),
          ),
        ],
      ),
    );

    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 4, 0),
            child: Row(
              children: [
                Expanded(child: Text('What it earns', style: t.titleSmall)),
                IconButton(
                  tooltip: 'Year before',
                  onPressed: i >= 0 && i < years.length - 1 ? () => setState(() => _year = years[i + 1]) : null,
                  icon: const Icon(Icons.chevron_left_rounded),
                ),
                Text('$_year', style: t.titleSmall),
                IconButton(
                  tooltip: 'Year after',
                  onPressed: i > 0 ? () => setState(() => _year = years[i - 1]) : null,
                  icon: const Icon(Icons.chevron_right_rounded),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            child: Row(
              children: [
                figure('Rent collected', collected, c.inText),
                figure('Costs', costs, costs >= 0.005 ? c.outText : c.muted),
                figure('Earned', earned, earned < 0 ? c.outText : Theme.of(context).colorScheme.onSurface),
              ],
            ),
          ),
          for (final x in list) ...[
            Divider(height: 1, indent: 16, color: c.hairline),
            ListTile(
              dense: true,
              leading: Icon(Icons.build_outlined, color: c.muted, size: 20),
              title: Text(x.what, maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text(Fmt.dayShort(x.occurredAt)),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(Fmt.money(x.amount), style: moneyStyle(t.bodyMedium, color: c.outText)),
                  if (rent.canEdit)
                    IconButton(
                      tooltip: 'Delete this cost',
                      icon: const Icon(Icons.close_rounded, size: 18),
                      onPressed: () async {
                        final ok = await confirm(
                          context,
                          title: 'Delete this cost?',
                          message: '${x.what}, ${Fmt.money(x.amount)} on ${Fmt.dayShort(x.occurredAt)}.',
                        );
                        if (ok) await rent.deleteCost(x);
                      },
                    ),
                ],
              ),
            ),
          ],
          if (rent.canEdit) ...[
            Divider(height: 1, color: c.hairline),
            TextButton.icon(
              style: TextButton.styleFrom(minimumSize: const Size.fromHeight(44)),
              onPressed: () => openCostForm(context, u.unit),
              icon: const Icon(Icons.add_rounded, size: 18),
              label: const Text('Add a cost, such as a repair or tax'),
            ),
          ],
        ],
      ),
    );
  }
}

class _EarlierTile extends StatelessWidget {
  final TenancyState tenancy;

  const _EarlierTile({required this.tenancy});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final s = tenancy;
    final ten = s.tenancy;
    final rent = context.read<RentController>();
    final when = ten.endOn == null
        ? 'Since ${Fmt.dayShort(ten.startOn)}'
        : '${Fmt.dayShort(ten.startOn)} to ${Fmt.dayShort(ten.endOn!)}';
    final advance = ten.advance < 0.005
        ? ''
        : ten.advanceReturned
        ? 'advance returned'
        : ten.advanceKept
        ? 'advance kept'
        : 'advance held';
    return ListTile(
      leading: s.person == null ? const CircleAvatar(child: Icon(Icons.person_outline)) : PersonAvatar(s.person!),
      title: Text(s.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text([when, if (advance.isNotEmpty) advance].join('  ·  '), maxLines: 2),
      trailing: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Text(
            s.owing ? Fmt.money(s.dues.owed) : 'Settled',
            style: moneyStyle(t.titleSmall, color: s.owing ? c.outText : c.muted),
          ),
          if (s.owing) Text('owes', style: t.labelSmall?.copyWith(color: c.outText)),
        ],
      ),
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => ChangeNotifierProvider.value(value: rent, child: TenancyPage(tenancyId: s.id)),
        ),
      ),
    );
  }
}
