import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/responsive.dart';
import '../../data/models/models.dart';
import '../../state/fee_controller.dart';
import '../../state/settings_controller.dart';
import '../debt/debt_widgets.dart' show DebtButton;
import '../dues/month_grid.dart';
import '../people/send_reminder.dart';
import '../widgets/common.dart';
import 'collect_form.dart';
import 'fee_dialogs.dart';
import 'fee_receipt.dart';
import 'fee_widgets.dart';
import 'member_form.dart';

class MemberPage extends StatelessWidget {
  final String memberId;

  const MemberPage({super.key, required this.memberId});

  @override
  Widget build(BuildContext context) {
    final name = context.select<FeeController, String?>((f) => f.member(memberId)?.name);
    return Scaffold(
      appBar: AppBar(title: Text(name ?? 'Member')),
      body: MemberPane(memberId: memberId, onGone: () => Navigator.maybePop(context)),
    );
  }
}

class MemberPane extends StatelessWidget {
  final String memberId;

  final VoidCallback? onGone;

  const MemberPane({super.key, required this.memberId, this.onGone});

  @override
  Widget build(BuildContext context) {
    final fees = context.watch<FeeController>();
    final s = fees.member(memberId);
    if (s == null) {
      return const EmptyState(
        icon: Icons.person_off_outlined,
        title: 'Not here any more',
        message: 'This member was deleted from the account.',
      );
    }
    final side = context.isPhone ? 16.0 : 24.0;
    return ListView(
      padding: EdgeInsets.fromLTRB(side, 16, side, 24).clearOfSystemBars(context),
      children: [
        _MemberCard(member: s, onGone: onGone),
        if (s.charges.isNotEmpty || fees.canEdit) ...[const SizedBox(height: 12), _ChargesCard(member: s)],
        const SizedBox(height: 12),
        _GridCard(member: s),
        const SizedBox(height: 12),
        _History(member: s),
      ],
    );
  }
}

class _MemberCard extends StatelessWidget {
  final MemberState member;
  final VoidCallback? onGone;

  const _MemberCard({required this.member, this.onGone});

  Future<void> _menu(BuildContext context, String action) async {
    final fees = context.read<FeeController>();
    final s = member;
    switch (action) {
      case 'edit':
        await openMemberForm(context, memberId: s.id);
      case 'fee':
        await openMemberFee(context, s);
      case 'move':
        await openMove(context, s);
      case 'charge':
        await openChargeForm(context, member: s);
      case 'leave':
        await openLeave(context, s);
      case 'stay':
        await fees.stay(s.member);
      case 'delete':
        final n = s.receipts.length;
        final ok = await confirm(
          context,
          title: 'Delete ${s.name}?',
          message:
              'The member${n == 0 ? '' : ' and $n ${n == 1 ? 'receipt' : 'receipts'}'} will be removed, as if never entered. '
              'When a member leaves, use Member leaving instead to keep the history.',
        );
        if (!ok) return;
        await fees.deleteMember(s.member);
        onGone?.call();
    }
  }

  void _remind(BuildContext context) {
    final fees = context.read<FeeController>();
    unawaited(
      showSendReminder(
        context,
        person: member.person,
        message: feeAskText(member, from: fees.ledger.current?.name ?? ''),
        subject: 'Fee reminder',
        country: context.read<SettingsController>().country,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final fees = context.watch<FeeController>();
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final s = member;
    final m = s.member;
    final person = s.person;
    final statusColor = dueStatusColor(context, s.status);
    final upTo = s.dues.paidUpTo;
    final next = s.nextFee;
    final dueDay = s.plan.dueDay;
    final facts = [
      '${Fmt.money(s.feeNow)} a month, due on ${dueDayText(dueDay)}',
      if (!s.onGroupFeeNow) 'Own fee',
      s.left
          ? '${Fmt.dayShort(m.joinedOn)} to ${Fmt.dayShort(m.leftOn!)}'
          : s.started
          ? 'Since ${Fmt.dayShort(m.joinedOn)}'
          : 'Joins ${Fmt.dayShort(m.joinedOn)}',
      if (s.leaving) 'Leaving ${Fmt.dayShort(m.leftOn!)}',
      if (next != null) '${Fmt.money(next.$2)} from ${Fmt.month(next.$1)}',
      if (m.note.isNotEmpty) m.note,
    ];
    final canPay = fees.canEdit && (!s.left || s.owing);
    final moveTo = fees.book.groups.length > 1 && !s.left;

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                MemberAvatar(s),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(s.name, style: t.titleMedium, overflow: TextOverflow.ellipsis),
                      Text(
                        [?s.group?.name, if ((person?.phone ?? '').isNotEmpty) person!.phone].join('  ·  '),
                        style: t.bodySmall?.copyWith(color: c.muted),
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 6),
                      FeeStatusPill(s),
                    ],
                  ),
                ),
                if (fees.canEdit)
                  PopupMenuButton<String>(
                    tooltip: 'Member options',
                    onSelected: (v) => _menu(context, v),
                    itemBuilder: (_) => [
                      const PopupMenuItem(value: 'edit', child: Text('Edit member')),
                      if (!s.left) const PopupMenuItem(value: 'fee', child: Text('Change the fee')),
                      if (moveTo) const PopupMenuItem(value: 'move', child: Text('Move to another group')),
                      const PopupMenuItem(value: 'charge', child: Text('Add a charge')),
                      if (m.leftOn == null)
                        const PopupMenuItem(value: 'leave', child: Text('Member leaving'))
                      else
                        const PopupMenuItem(value: 'stay', child: Text('Not leaving after all')),
                      const PopupMenuItem(
                        value: 'delete',
                        child: Text('Delete member', style: TextStyle(color: AppTheme.errorColor)),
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
                s.owing ? Fmt.money(s.owed) : (upTo == null ? Fmt.money(0) : 'Paid up'),
                style: moneyStyle(t.headlineMedium, weight: FontWeight.w800, color: s.owing ? statusColor : c.inText),
              ),
            ),
            Text(
              s.owing
                  ? 'owed for ${owedFor(s.dues.unpaid, s.chargesOwing)}'
                  : upTo != null
                  ? 'to the end of ${Fmt.month(upTo)}'
                  : s.started
                  ? 'nothing owed yet'
                  : 'the first fee is due on ${Fmt.dayShort(s.plan.dueOnIn(s.plan.firstMonth))}',
              style: t.bodyMedium?.copyWith(color: c.muted),
            ),
            const SizedBox(height: 12),
            Wrap(spacing: 6, runSpacing: 6, children: [for (final f in facts) FactChip(f)]),
            if (canPay) ...[
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: DebtButton(
                      label: 'Collect fee',
                      icon: collectIcon,
                      color: dueColors(context).collect,
                      height: 46,
                      onTap: () => openFeeCollect(context, memberId: s.id),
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

class _ChargesCard extends StatelessWidget {
  final MemberState member;

  const _ChargesCard({required this.member});

  @override
  Widget build(BuildContext context) {
    final fees = context.watch<FeeController>();
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final s = member;
    final owed = s.charges.where((x) => !x.settled).fold(0.0, (sum, x) => sum + x.left);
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
                Expanded(child: Text('Charges', style: t.titleSmall)),
                if (owed >= 0.005) Text('${Fmt.money(owed)} owed', style: moneyStyle(t.titleSmall, color: warnColor(context))),
              ],
            ),
          ),
          if (s.charges.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(
                'One-time charges, such as admission or an exam fee, are owed on top of the monthly fee.',
                style: t.bodySmall?.copyWith(color: c.muted),
              ),
            ),
          for (final (i, x) in s.charges.indexed) ...[
            if (i > 0) Divider(height: 1, indent: 16, color: c.hairline),
            ListTile(
              dense: true,
              leading: CircleAvatar(
                radius: 16,
                backgroundColor: (x.settled ? c.inText : warnColor(context)).withValues(alpha: 0.12),
                child: Icon(
                  x.settled ? Icons.check_rounded : Icons.sell_outlined,
                  size: 16,
                  color: x.settled ? c.inText : warnColor(context),
                ),
              ),
              title: Text(x.charge.what, maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text(
                [
                  x.owedBy(s.today) ? Fmt.dayShort(x.charge.dueOn) : 'Owed from ${Fmt.dayShort(x.charge.dueOn)}',
                  x.settled ? 'Paid' : (x.partPaid ? '${Fmt.money(x.left)} left' : 'Not paid'),
                ].join('  ·  '),
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    Fmt.money(x.charge.amount),
                    style: moneyStyle(t.bodyMedium, color: x.settled ? c.inText : null, weight: FontWeight.w600),
                  ),
                  if (fees.canEdit)
                    IconButton(
                      tooltip: 'Delete this charge',
                      icon: const Icon(Icons.close_rounded, size: 18),
                      onPressed: () async {
                        final ok = await confirm(
                          context,
                          title: 'Delete this charge?',
                          message:
                              '${x.charge.what}, ${Fmt.money(x.charge.amount)}${x.paid >= 0.005 ? ', and the ${Fmt.money(x.paid)} paid towards it' : ''}.',
                        );
                        if (ok) await fees.deleteCharge(x.charge);
                      },
                    ),
                ],
              ),
            ),
          ],
          if (fees.canEdit) ...[
            Divider(height: 1, color: c.hairline),
            TextButton.icon(
              style: TextButton.styleFrom(minimumSize: const Size.fromHeight(44)),
              onPressed: () => openChargeForm(context, member: s),
              icon: const Icon(Icons.add_rounded, size: 18),
              label: const Text('Add a charge, such as admission or an exam fee'),
            ),
          ],
        ],
      ),
    );
  }
}

class _GridCard extends StatelessWidget {
  final MemberState member;

  const _GridCard({required this.member});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final late = member.dues.unpaid.where((m) => m.dueOn.isBefore(member.today)).length;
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
            MonthGrid(dues: member.dues),
          ],
        ),
      ),
    );
  }
}

class _History extends StatelessWidget {
  final MemberState member;

  const _History({required this.member});

  String _what(FeeChange ch, FeeBook book) {
    if (ch.groupId != null) return 'Moved to ${book.group(ch.groupId!)?.name ?? 'another group'}';
    if (ch.amount == null) return "Back to the group's fee";
    return '${Fmt.money(ch.amount!)} a month, their own fee';
  }

  @override
  Widget build(BuildContext context) {
    final fees = context.watch<FeeController>();
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final s = member;
    final receipts = s.receipts;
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
          if (receipts.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
              child: Text('No fee collected yet.', style: t.bodySmall?.copyWith(color: c.muted)),
            ),
          for (final (i, id) in receipts.indexed) ...[
            if (i > 0) Divider(height: 1, indent: 16, color: c.hairline),
            Builder(
              builder: (context) {
                final rows = s.rowsOf(id);
                final months = [
                  for (final p in rows)
                    if (p.chargeId == null)
                      for (final (m, _) in s.dues.covers[p.id] ?? const <(DateTime, double)>[]) m,
                ];
                final what = [
                  if (months.isNotEmpty) monthsText(months),
                  for (final p in rows)
                    if (p.chargeId != null) s.charge(p.chargeId!)?.charge.what ?? 'A charge',
                ].join(', ');
                final note = rows.first.note;
                return ListTile(
                  dense: true,
                  leading: CircleAvatar(
                    radius: 16,
                    backgroundColor: c.inSoft,
                    child: Icon(Icons.receipt_long_outlined, size: 16, color: c.inText),
                  ),
                  title: Text(what.isEmpty ? 'Paid ahead' : what, maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text(
                    [Fmt.dayShort(rows.first.occurredAt), if (note.isNotEmpty) note].join('  ·  '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: Text(
                    Fmt.money(rows.fold(0.0, (sum, p) => sum + p.amount)),
                    style: moneyStyle(t.titleSmall, color: c.inText),
                  ),
                  onTap: () => showFeeReceipt(context, memberId: s.id, receiptId: id),
                );
              },
            ),
          ],
          if (changes.isNotEmpty) ...[
            Divider(height: 1, color: c.hairline),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: Text('Changes', style: t.titleSmall),
            ),
            for (final ch in changes)
              ListTile(
                dense: true,
                leading: Icon(ch.groupId != null ? Icons.swap_horiz_rounded : Icons.sell_outlined, color: c.muted),
                title: Text(_what(ch, fees.book)),
                subtitle: Text('From ${Fmt.month(ch.fromMonth)}'),
                trailing: fees.canEdit
                    ? IconButton(
                        tooltip: 'Take back this change',
                        icon: const Icon(Icons.close_rounded, size: 18),
                        onPressed: () async {
                          final ok = await confirm(
                            context,
                            title: 'Take back this change?',
                            message: 'From ${Fmt.month(ch.fromMonth)} it goes back to what it was before.',
                            confirmLabel: 'Take back',
                          );
                          if (ok) await fees.deleteChange(ch);
                        },
                      )
                    : null,
              ),
          ],
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            child: Text(
              'Joined ${fees.book.group(s.member.groupId)?.name ?? 'a group'} on ${Fmt.dayShort(s.member.joinedOn)}'
              '${s.member.fee == null ? '' : ' with a fee of their own of ${Fmt.money(s.member.fee!)}'}.',
              style: t.bodySmall?.copyWith(color: c.muted),
            ),
          ),
        ],
      ),
    );
  }
}
