import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/responsive.dart';
import '../../data/models/models.dart';
import '../../state/bills_controller.dart';
import '../debt/debt_widgets.dart' show DebtButton;
import '../reports/charts.dart';
import '../widgets/common.dart';
import '../widgets/lazy_rows.dart';
import 'bill_form.dart';
import 'bills_widgets.dart';
import 'pay_form.dart';

class BillPage extends StatelessWidget {
  final String billId;

  const BillPage({super.key, required this.billId});

  @override
  Widget build(BuildContext context) {
    final name = context.select<BillsController, String?>((b) => b.bill(billId)?.bill.name);
    return Scaffold(
      appBar: AppBar(title: Text(name ?? 'Bill')),
      body: BillPane(billId: billId, onGone: () => Navigator.maybePop(context)),
    );
  }
}

String billAdvice(BillState s) {
  final due = s.nextDue;
  switch (s.status) {
    case BillStatus.ended:
      return 'Ended on ${Fmt.dayShort(s.bill.endedOn!)}. It is no longer due and its history stays here.';
    case BillStatus.paused:
      return 'Paused on ${Fmt.dayShort(s.bill.pausedOn!)}. Resume it to start again from the next due day.';
    case BillStatus.overdue:
      final late = s.overdueDays;
      final owed = s.expected < 0.005 ? '' : ': ${Fmt.money(s.overdueAmount)}';
      return late.length == 1
          ? 'Unpaid since ${Fmt.day(due!)}$owed.'
          : '${late.length} due days unpaid since ${Fmt.dayShort(due!)}$owed. Mark each paid or skip it.';
    case BillStatus.dueToday:
      return 'Due today. Mark it paid once it is done.';
    case BillStatus.due:
      return 'Next due ${Fmt.day(due!)}.';
    case BillStatus.paid:
      final last = s.lastPaid;
      final when = last == null ? '' : ' on ${Fmt.dayShort(last.occurredAt)}';
      return due == null ? 'Paid$when. Nothing more is due.' : 'Paid$when. Next due ${Fmt.day(due)}.';
  }
}

class BillPane extends StatelessWidget {
  final String billId;

  final VoidCallback? onGone;

  const BillPane({super.key, required this.billId, this.onGone});

  Future<void> _menu(BuildContext context, String action, BillState s) async {
    final bills = context.read<BillsController>();
    switch (action) {
      case 'edit':
        await openBillForm(context, bill: s);
        if (bills.bill(billId) == null) onGone?.call();
      case 'pause':
        await bills.setPaused(s, !s.bill.paused);
      case 'end':
        if (s.bill.ended) {
          await bills.setEnded(s, false);
          return;
        }
        final ok = await confirm(
          context,
          title: 'End ${s.bill.name}?',
          message: 'It is no longer due and you are not reminded about it. Every payment stays in its history.',
          confirmLabel: 'End bill',
        );
        if (ok) await bills.setEnded(s, true);
      case 'delete':
        final n = s.payments.length;
        final ok = await confirm(
          context,
          title: 'Delete ${s.bill.name}?',
          message: n == 0
              ? 'The bill will be removed from this account.'
              : 'The bill and its history of $n ${n == 1 ? 'payment' : 'payments'} will be removed. '
                    'Cash Out lines it wrote stay in their cash books. To keep the history, end the bill instead.',
        );
        if (!ok) return;
        await bills.deleteBill(s.bill);
        onGone?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    final bills = context.watch<BillsController>();
    final s = bills.bill(billId);
    if (s == null) {
      return const EmptyState(
        icon: Icons.receipt_long_outlined,
        title: 'Not here any more',
        message: 'This bill was deleted from the account.',
      );
    }
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final colors = billColors(context);
    final canEdit = bills.canEdit;
    final side = context.isPhone ? 16.0 : 24.0;
    final stateColor = billStatusColor(context, s);
    final (_, category, tone) = billCategory(s.bill.category);
    final paid = s.paid.toList();
    final history = s.payments.reversed.toList();
    final who = bills.shared || {for (final p in s.payments) p.createdBy}.length > 1;

    return LazyList(
      padding: EdgeInsets.fromLTRB(side, 16, side, 24).clearOfSystemBars(context),
      head: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    BillBadge(s.bill, size: 48),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(s.bill.name, style: t.titleLarge, overflow: TextOverflow.ellipsis),
                          Text(
                            [everyLabel(s.bill), if (s.bill.category.isNotEmpty) category].join('  ·  '),
                            style: t.bodySmall,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                    if (canEdit)
                      PopupMenuButton<String>(
                        tooltip: 'Options',
                        onSelected: (v) => _menu(context, v, s),
                        itemBuilder: (_) => [
                          const PopupMenuItem(value: 'edit', child: Text('Edit bill')),
                          if (!s.bill.ended)
                            PopupMenuItem(value: 'pause', child: Text(s.bill.paused ? 'Resume' : 'Pause')),
                          PopupMenuItem(value: 'end', child: Text(s.bill.ended ? 'Start again' : 'End bill')),
                          const PopupMenuItem(
                            value: 'delete',
                            child: Text('Delete bill', style: TextStyle(color: AppTheme.errorColor)),
                          ),
                        ],
                      ),
                  ],
                ),
                const SizedBox(height: 18),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Text(
                              s.bill.varies && s.expected < 0.005 ? 'Varies' : Fmt.money(s.expected),
                              style: moneyStyle(t.headlineMedium, weight: FontWeight.w800),
                            ),
                          ),
                          Text(
                            s.bill.varies ? 'varies, about this each time' : 'each time',
                            style: t.bodyMedium?.copyWith(color: c.muted),
                          ),
                        ],
                      ),
                    ),
                    BillStatusPill(s),
                  ],
                ),
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: stateColor.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(AppTheme.radius),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(billStatusIcon(s.status), size: 20, color: stateColor),
                      const SizedBox(width: 10),
                      Expanded(child: Text(billAdvice(s), style: t.bodyMedium)),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                IntrinsicHeight(
                  child: Row(
                    children: [
                      _Figure('A month', Fmt.money(s.perMonth)),
                      VerticalDivider(width: 1, color: c.hairline),
                      _Figure('A year', Fmt.money(s.perYear)),
                      VerticalDivider(width: 1, color: c.hairline),
                      _Figure('Paid in all', Fmt.money(s.paidTotal)),
                    ],
                  ),
                ),
                if (canEdit && s.payable) ...[
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(
                        child: DebtButton(
                          label: 'Mark paid',
                          icon: markPaidIcon,
                          color: colors.pay,
                          height: 46,
                          onTap: () => openPayForm(context, bill: s),
                        ),
                      ),
                      if (s.bill.every != BillEvery.once) ...[
                        const SizedBox(width: 8),
                        OutlinedButton.icon(
                          onPressed: () => _skip(context, s),
                          style: OutlinedButton.styleFrom(minimumSize: const Size(0, 46)),
                          icon: const Icon(skipIcon, size: 18),
                          label: const Text('Skip'),
                        ),
                      ],
                    ],
                  ),
                ],
                if (canEdit && (s.bill.paused || s.bill.ended)) ...[
                  const SizedBox(height: 14),
                  FilledButton.tonalIcon(
                    onPressed: () => s.bill.ended ? bills.setEnded(s, false) : bills.setPaused(s, false),
                    icon: const Icon(Icons.play_arrow_rounded),
                    label: Text(s.bill.ended ? 'Start again' : 'Resume'),
                  ),
                ],
                if (s.bill.active) ...[
                  const SizedBox(height: 6),
                  TextButton.icon(
                    onPressed: canEdit ? () => openBillForm(context, bill: s) : null,
                    icon: const Icon(Icons.alarm_on_outlined, size: 18),
                    label: Text(
                      'Reminds you ${s.bill.remindDays == 0 ? 'on the day' : '${remindLabel(s.bill.remindDays).toLowerCase()} and on the day'}, '
                      'then while overdue',
                    ),
                  ),
                ],
                if (s.bill.note.trim().isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(Icons.sticky_note_2_outlined, size: 18, color: c.muted),
                        const SizedBox(width: 10),
                        Expanded(child: Text(s.bill.note, style: t.bodyMedium)),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
        if (paid.length > 1) ...[
          const SizedBox(height: 16),
          SectionCard(
            title: 'How the amount changed',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                BillAmountChart(
                  paid: [
                    for (final p in paid.length > 24 ? paid.sublist(paid.length - 24) : paid) (p.period, p.amount),
                  ],
                  expected: s.expected,
                  color: tint(context, tone),
                  height: context.isPhone ? 170 : 200,
                ),
                const SizedBox(height: 10),
                Text(_changeText(paid), style: t.bodySmall),
              ],
            ),
          ),
        ],
        const SizedBox(height: 16),
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 8),
          child: Text('History', style: t.titleMedium),
        ),
        if (history.isEmpty)
          Padding(
            padding: const EdgeInsets.all(24),
            child: Text('Nothing paid yet.', style: t.bodyMedium, textAlign: TextAlign.center),
          ),
      ],
      count: history.length,
      row: (_, i) {
        final p = history[i];
        return CardRow(
          index: i,
          count: history.length,
          divider: Divider(height: 1, color: c.hairline),
          child: _PaymentLine(
            payment: p,
            before: _paidBefore(paid, p),
            line: p.entryId == null ? null : bills.lines[p.entryId!],
            who: who ? bills.nameOf(p.createdBy) : null,
            onTap: canEdit ? () => _openPayment(context, s, p) : null,
          ),
        );
      },
    );
  }

  static Future<void> _skip(BuildContext context, BillState s) async {
    final bills = context.read<BillsController>();
    final messenger = ScaffoldMessenger.of(context);
    final ok = await confirm(
      context,
      title: 'Skip ${s.bill.name} due ${Fmt.dayShort(s.nextDue!)}?',
      message: 'It is not paid and no longer due, and you are not reminded about it. Undo brings it back.',
      confirmLabel: 'Skip',
      destructive: false,
    );
    if (!ok) return;
    final skipped = await bills.skip(bill: s.bill, period: s.nextDue!);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('Skipped: ${s.bill.name}.'),
          // Gone by itself; the bill's history can still take it back.
          persist: false,
          duration: const Duration(seconds: 6),
          action: SnackBarAction(label: 'Undo', onPressed: () => bills.undo(skipped)),
        ),
      );
  }

  static BillPayment? _paidBefore(List<BillPayment> paid, BillPayment p) {
    final i = paid.indexOf(p);
    return i > 0 ? paid[i - 1] : null;
  }

  static String _changeText(List<BillPayment> paid) {
    final last = paid.last.amount, before = paid[paid.length - 2].amount;
    final low = paid.map((p) => p.amount).reduce((a, b) => a < b ? a : b);
    final high = paid.map((p) => p.amount).reduce((a, b) => a > b ? a : b);
    final range = high - low < 0.005 ? '' : ' Lowest ${Fmt.money(low)}, highest ${Fmt.money(high)}.';
    final diff = last - before;
    if (diff.abs() < 0.005) return 'The last payment was the same as the one before.$range';
    final percent = before < 0.005 ? '' : ' (${(diff.abs() / before * 100).round()}%)';
    return 'The last payment was ${Fmt.money(diff.abs())}$percent ${diff > 0 ? 'more' : 'less'} than the one before.$range';
  }

  Future<void> _openPayment(BuildContext context, BillState s, BillPayment p) async {
    final bills = context.read<BillsController>();
    final line = p.entryId == null ? null : bills.lines[p.entryId!];
    final undo = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        final t = Theme.of(ctx).textTheme;
        return AlertDialog(
          title: Text(p.skipped ? 'Skipped ${Fmt.dayShort(p.period)}' : 'Paid ${Fmt.money(p.amount)}'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('${s.bill.name}, due ${Fmt.day(p.period)}', style: t.bodyMedium),
              if (!p.skipped) Text('Paid on ${Fmt.day(p.occurredAt)}', style: t.bodyMedium),
              if (p.note.isNotEmpty) Text(p.note, style: t.bodyMedium),
              const SizedBox(height: 12),
              Text(
                p.skipped
                    ? 'Undo makes this due day due again.'
                    : 'Undo takes this payment back, so the bill is due again for ${Fmt.dayShort(p.period)}.'
                          '${p.entryId == null || (line?.$2 ?? false)
                              ? ''
                              : bills.canTakeLine(p)
                              ? ' Its Cash Out line in ${line!.$1} is removed too.'
                              : ' Its Cash Out line stays: ${line == null ? 'that cash book is not on this device' : 'you can only view ${line.$1}'}.'}',
                style: t.bodySmall,
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Close')),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: AppTheme.errorColor,
                foregroundColor: Colors.white,
                minimumSize: const Size(88, 44),
              ),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(p.skipped ? 'Undo skip' : 'Undo payment'),
            ),
          ],
        );
      },
    );
    if (undo == true) await bills.undo(p);
  }
}

class _Figure extends StatelessWidget {
  final String label;
  final String value;

  const _Figure(this.label, this.value);

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Expanded(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6),
        child: Column(
          children: [
            Text(label, style: t.labelSmall, maxLines: 1, overflow: TextOverflow.ellipsis),
            const SizedBox(height: 4),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(value, style: moneyStyle(t.titleMedium)),
            ),
          ],
        ),
      ),
    );
  }
}

class _PaymentLine extends StatelessWidget {
  final BillPayment payment;
  final BillPayment? before;

  final (String, bool, String)? line;
  final String? who;
  final VoidCallback? onTap;

  const _PaymentLine({
    required this.payment,
    required this.before,
    required this.line,
    required this.who,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final p = payment;
    final color = p.skipped ? c.muted : c.inText;
    final diff = before == null || p.skipped ? 0.0 : p.amount - before!.amount;
    final where = p.entryId == null
        ? null
        : line == null
        ? 'Cash Out in another cash book'
        : line!.$2
        ? 'Cash Out line deleted from ${line!.$1}'
        : 'Cash Out in ${line!.$1}';
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(color: color.withValues(alpha: 0.12), shape: BoxShape.circle),
              child: Icon(p.skipped ? skipIcon : Icons.check_rounded, size: 20, color: color),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    p.skipped ? 'Skipped ${Fmt.dayShort(p.period)}' : 'Due ${Fmt.dayShort(p.period)}',
                    style: t.bodyLarge?.copyWith(fontWeight: FontWeight.w500),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    [
                      if (!p.skipped) 'Paid ${Fmt.dayShort(p.occurredAt)}',
                      if (p.note.isNotEmpty) p.note,
                      ?where,
                      if (who != null) 'by $who',
                    ].join('  ·  '),
                    style: t.bodySmall,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            if (!p.skipped)
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(Fmt.money(p.amount), style: moneyStyle(t.titleMedium)),
                  if (diff.abs() >= 0.005)
                    Text(
                      Fmt.money(diff, signed: true),
                      style: moneyStyle(t.labelSmall, color: diff > 0 ? c.outText : c.inText),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}
