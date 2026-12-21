import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/responsive.dart';
import '../../data/models/models.dart';
import '../../state/staff_controller.dart';
import '../debt/debt_widgets.dart' show DebtButton;
import '../widgets/common.dart';
import 'employee_form.dart';
import 'salary_slip.dart';
import 'staff_forms.dart';
import 'staff_widgets.dart';

class EmployeePage extends StatefulWidget {
  final String memberId;
  final DateTime month;

  const EmployeePage({super.key, required this.memberId, required this.month});

  @override
  State<EmployeePage> createState() => _EmployeePageState();
}

class _EmployeePageState extends State<EmployeePage> {
  late DateTime _month = widget.month;

  @override
  Widget build(BuildContext context) {
    final name = context.select<StaffController, String?>((s) => s.member(widget.memberId)?.name);
    return Scaffold(
      appBar: AppBar(title: Text(name ?? 'Employee')),
      body: EmployeePane(
        memberId: widget.memberId,
        month: _month,
        onMonth: (m) => setState(() => _month = m),
        onGone: () => Navigator.maybePop(context),
      ),
    );
  }
}

class EmployeePane extends StatelessWidget {
  final String memberId;
  final DateTime month;
  final ValueChanged<DateTime> onMonth;

  final VoidCallback? onGone;

  const EmployeePane({super.key, required this.memberId, required this.month, required this.onMonth, this.onGone});

  @override
  Widget build(BuildContext context) {
    final staff = context.watch<StaffController>();
    final s = staff.member(memberId);
    if (s == null) {
      return const EmptyState(
        icon: Icons.person_off_outlined,
        title: 'Not here any more',
        message: 'This employee was deleted from the account.',
      );
    }
    final side = context.isPhone ? 16.0 : 24.0;
    return ListView(
      padding: EdgeInsets.fromLTRB(side, 16, side, 24).clearOfSystemBars(context),
      children: [
        _Header(staff: s, month: month, onGone: onGone),
        const SizedBox(height: 12),
        _MonthCard(staff: s, month: month, onMonth: onMonth),
        if (s.advances.isNotEmpty) ...[const SizedBox(height: 12), _Advances(staff: s)],
        const SizedBox(height: 12),
        _History(staff: s, month: month, onMonth: onMonth),
      ],
    );
  }
}

class _Header extends StatelessWidget {
  final StaffState staff;
  final DateTime month;
  final VoidCallback? onGone;

  const _Header({required this.staff, required this.month, this.onGone});

  Future<void> _menu(BuildContext context, String action) async {
    final controller = context.read<StaffController>();
    final s = staff;
    switch (action) {
      case 'edit':
        await openEmployeeForm(context, memberId: s.id);
      case 'raise':
        await openRaise(context, s);
      case 'leave':
        await openStaffLeave(context, s);
      case 'stay':
        await controller.stay(s.member);
      case 'delete':
        final n = s.payments.length + s.adjustments.length;
        final ok = await confirm(
          context,
          title: 'Delete ${s.name}?',
          message:
              'The employee${n == 0 ? '' : ', their payments, advances and changes'} will be removed, as if never entered. '
              'Lines already recorded in a cash book stay there. When someone leaves, use Employee leaving instead '
              'to keep the history.',
        );
        if (!ok) return;
        await controller.deleteMember(s.member);
        onGone?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<StaffController>();
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final colors = staffColors(context);
    final s = staff;
    final m = s.member;
    final person = s.person;
    final shown = s.countsIn(month);
    final balance = s.balanceIn(month);
    final status = s.statusIn(month);
    final next = s.nextRaise;
    final out = s.advanceOutIn(s.thisMonth);
    final facts = [
      payText(s.daily, s.salaryIn(month)),
      if (next != null) '${Fmt.money(next.$2)} from ${Fmt.month(next.$1)}',
      s.left
          ? '${Fmt.dayShort(m.joinedOn)} to ${Fmt.dayShort(m.leftOn!)}'
          : s.started
          ? 'Since ${Fmt.dayShort(m.joinedOn)}'
          : 'Joins ${Fmt.dayShort(m.joinedOn)}',
      if (s.leaving) 'Leaving ${Fmt.dayShort(m.leftOn!)}',
      if (out >= 0.005) '${Fmt.money(out)} advance to take off',
      if (m.note.isNotEmpty) m.note,
    ];
    final (figure, under, color) = balance >= 0.005
        ? (Fmt.money(balance), s.after(month) ? 'still owed to them' : 'to pay for ${Fmt.month(shown)}', dueStatusColor(context, status))
        : balance <= -0.005
        ? (Fmt.money(-balance), 'they owe, taken off their next pay', warnColor(context))
        : s.at(month) == null
        ? (Fmt.money(0), 'nothing for ${Fmt.month(month)}: joins ${Fmt.dayShort(m.joinedOn)}', c.muted)
        : (status == DueStatus.paid ? 'Paid' : Fmt.money(0), 'for ${Fmt.month(shown)}', c.inText);
    final canPay = controller.canEdit && (!s.left || balance >= 0.005);

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                StaffAvatar(s, month),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(s.name, style: t.titleMedium, overflow: TextOverflow.ellipsis),
                      Text(
                        [if (m.role.isNotEmpty) m.role, if ((person?.phone ?? '').isNotEmpty) person!.phone].join('  ·  '),
                        style: t.bodySmall?.copyWith(color: c.muted),
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 6),
                      StaffStatusPill(s, month),
                    ],
                  ),
                ),
                if (controller.canEdit)
                  PopupMenuButton<String>(
                    tooltip: 'Employee options',
                    onSelected: (v) => _menu(context, v),
                    itemBuilder: (_) => [
                      const PopupMenuItem(value: 'edit', child: Text('Edit employee')),
                      if (!s.left) PopupMenuItem(value: 'raise', child: Text(s.daily ? 'Change the daily wage' : 'Raise salary')),
                      if (m.leftOn == null)
                        const PopupMenuItem(value: 'leave', child: Text('Employee leaving'))
                      else
                        const PopupMenuItem(value: 'stay', child: Text('Not leaving after all')),
                      const PopupMenuItem(
                        value: 'delete',
                        child: Text('Delete employee', style: TextStyle(color: AppTheme.errorColor)),
                      ),
                    ],
                  ),
              ],
            ),
            const SizedBox(height: 16),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(figure, style: moneyStyle(t.headlineMedium, weight: FontWeight.w800, color: color)),
            ),
            Text(under, style: t.bodyMedium?.copyWith(color: c.muted)),
            const SizedBox(height: 12),
            Wrap(spacing: 6, runSpacing: 6, children: [for (final f in facts) FactChip(f)]),
            if (canPay) ...[
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: DebtButton(
                      label: 'Pay salary',
                      icon: paySalaryIcon,
                      color: colors.pay,
                      height: 46,
                      onTap: () => openPaySalary(context, memberId: s.id, month: month),
                    ),
                  ),
                  if (!s.left) ...[
                    const SizedBox(width: 10),
                    Expanded(
                      child: DebtButton(
                        label: 'Give advance',
                        icon: advanceIcon,
                        color: colors.advance,
                        height: 46,
                        onTap: () => openAdvance(context, memberId: s.id, month: month),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

Future<void> _takeBack(BuildContext context, StaffAdjustment a, String what) async {
  final controller = context.read<StaffController>();
  final ok = await confirm(
    context,
    title: 'Take this back?',
    message: '$what.${_lineNote(controller, a.entryId)}',
    confirmLabel: 'Take back',
  );
  if (ok) await controller.deleteAdjustment(a);
}

String _lineNote(StaffController controller, String? entryId) {
  final line = entryId == null ? null : controller.lines[entryId];
  if (line == null || line.$2) return '';
  return controller.canTakeLine(entryId)
      ? ' Its Cash Out line in ${line.$1} is taken away too.'
      : ' Its Cash Out line in ${line.$1} stays: you cannot change that cash book.';
}

class _MonthCard extends StatelessWidget {
  final StaffState staff;
  final DateTime month;
  final ValueChanged<DateTime> onMonth;

  const _MonthCard({required this.staff, required this.month, required this.onMonth});

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<StaffController>();
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final s = staff;
    final mo = s.at(month);
    final edit = controller.canEdit;
    final months = [for (final x in s.months) x.month];

    if (mo == null) {
      return Card(
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Text(
            'Pay starts in ${Fmt.month(s.firstMonth)}${s.started ? '' : ', when they join on ${Fmt.dayShort(s.member.joinedOn)}'}.',
            style: t.bodyMedium?.copyWith(color: c.muted),
          ),
        ),
      );
    }

    final lines = payLines(mo);
    final removes = <VoidCallback?>[
      null,
      for (final b in mo.bonuses) () => _takeBack(context, b, 'A bonus of ${Fmt.money(b.amount)} in ${Fmt.month(mo.month)}'),
      for (final (a, cut) in mo.absences)
        () => _takeBack(context, a, '${Fmt.number(a.days)} days absent in ${Fmt.month(mo.month)}, ${Fmt.money(cut)} off'),
      for (final d in mo.deductions)
        () => _takeBack(context, d, 'A deduction of ${Fmt.money(d.amount)} in ${Fmt.month(mo.month)}'),
      for (final x in mo.advances)
        () => _takeBack(context, x.advance, 'The whole advance of ${Fmt.money(x.advance.amount)}, every month it comes off'),
      if (mo.carried.abs() >= 0.005) null,
    ];
    final last = s.lastMonth != null && mo.month == s.lastMonth;
    final next = Fmt.month(monthAfter(mo.month, 1));
    final left = mo.left;

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 6, 8, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            MonthBar(month: mo.month, months: months, onChanged: onMonth),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(child: StaffStatusPill(s, mo.month)),
                  const SizedBox(height: 10),
                  if (s.daily && mo.worked.isNotEmpty)
                    for (final w in mo.worked)
                      PayLine(
                        [
                          '${Fmt.number(w.days)} ${w.days == 1 ? 'day' : 'days'} at ${Fmt.money(mo.rate)}',
                          if (w.reason.isNotEmpty) w.reason,
                        ].join(': '),
                        (w.days * mo.rate * 100).round() / 100,
                        signed: false,
                        onRemove: edit ? () => _takeBack(context, w, '${Fmt.number(w.days)} days worked in ${Fmt.month(mo.month)}') : null,
                      )
                  else
                    PayLine(lines.first.$1, lines.first.$2, signed: false),
                  for (final (i, (what, v)) in lines.indexed.skip(1))
                    PayLine(what, v, onRemove: edit ? removes[i] : null),
                  Divider(height: 18, color: c.hairline),
                  PayLine('Net payable', mo.due, signed: false, style: t.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                  for (final p in mo.payments)
                    PayLine(
                      [
                        'Paid ${Fmt.dayShort(p.occurredAt)}',
                        if (p.note.isNotEmpty) p.note,
                        if (controller.lines[p.entryId] case final line? when !line.$2) 'in ${line.$1}',
                      ].join(', '),
                      -p.amount,
                      onRemove: edit
                          ? () async {
                              final ok = await confirm(
                                context,
                                title: 'Take back this payment?',
                                message:
                                    '${Fmt.money(p.amount)} paid on ${Fmt.dayShort(p.occurredAt)} for ${Fmt.month(mo.month)}.'
                                    '${_lineNote(controller, p.entryId)}',
                                confirmLabel: 'Take back',
                              );
                              if (ok) await controller.deletePayment(p);
                            }
                          : null,
                    ),
                  if (mo.payments.isNotEmpty || left <= -0.005 || (left >= 0.005 && s.today.isAfter(mo.payDay))) ...[
                    Divider(height: 18, color: c.hairline),
                    PayLine(
                      left.abs() < 0.005
                          ? 'Paid in full'
                          : left > 0
                          ? (last ? 'Still owed to them' : 'Still owed, carried to $next')
                          : (last ? 'They owe' : 'Paid ahead, taken off $next'),
                      left.abs(),
                      signed: false,
                      style: t.titleSmall?.copyWith(
                        color: left.abs() < 0.005 ? c.inText : (left > 0 ? warnColor(context) : c.muted),
                      ),
                    ),
                  ],
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 4,
                    runSpacing: 4,
                    children: [
                      if (edit) ...[
                        TextButton.icon(
                          onPressed: () => openAdjust(context, s, StaffKind.bonus, mo.month),
                          icon: const Icon(Icons.add_circle_outline_rounded, size: 18),
                          label: const Text('Add bonus'),
                        ),
                        TextButton.icon(
                          onPressed: () => openAdjust(context, s, StaffKind.deduction, mo.month),
                          icon: const Icon(Icons.remove_circle_outline_rounded, size: 18),
                          label: const Text('Add deduction'),
                        ),
                        TextButton.icon(
                          onPressed: () => openAdjust(context, s, s.daily ? StaffKind.days : StaffKind.absence, mo.month),
                          icon: Icon(s.daily ? Icons.event_available_outlined : Icons.event_busy_outlined, size: 18),
                          label: Text(s.daily ? 'Days worked' : 'Days absent'),
                        ),
                      ],
                      TextButton.icon(
                        onPressed: () => showSalarySlip(context, memberId: s.id, month: mo.month),
                        icon: const Icon(Icons.receipt_long_outlined, size: 18),
                        label: const Text('Salary slip'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Advances extends StatelessWidget {
  final StaffState staff;

  const _Advances({required this.staff});

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<StaffController>();
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final s = staff;
    final out = s.advanceOutIn(s.thisMonth);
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
                Expanded(child: Text('Advances', style: t.titleSmall)),
                if (out >= 0.005) Text('${Fmt.money(out)} to take off', style: moneyStyle(t.titleSmall, color: warnColor(context))),
              ],
            ),
          ),
          for (final (i, (a, parts)) in s.advances.indexed) ...[
            if (i > 0) Divider(height: 1, indent: 16, color: c.hairline),
            Builder(
              builder: (context) {
                final still = parts.where((p) => p.$1.isAfter(s.thisMonth)).fold(0, (sum, p) => sum + p.$2) / 100;
                final how = parts.isEmpty
                    ? ''
                    : parts.length == 1
                    ? 'Off the pay of ${Fmt.month(parts.single.$1)}'
                    : '${Fmt.money(parts.first.$2 / 100)} a month, ${Fmt.month(parts.first.$1)} to ${Fmt.month(parts.last.$1)}';
                final line = a.entryId == null ? null : controller.lines[a.entryId];
                return ListTile(
                  dense: true,
                  leading: CircleAvatar(
                    radius: 16,
                    backgroundColor: c.outSoft,
                    child: Icon(advanceIcon, size: 16, color: c.outText),
                  ),
                  title: Text(
                    '${Fmt.money(a.amount)} given ${Fmt.dayShort(a.occurredAt)}${a.reason.isEmpty ? '' : ', ${a.reason}'}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    [
                      how,
                      still >= 0.005 ? '${Fmt.money(still)} still to come' : 'All taken off',
                      if (line != null && !line.$2) 'Cash Out in ${line.$1}',
                    ].where((x) => x.isNotEmpty).join('  ·  '),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: controller.canEdit
                      ? IconButton(
                          tooltip: 'Take back this advance',
                          icon: const Icon(Icons.close_rounded, size: 18),
                          onPressed: () => _takeBack(context, a, 'The advance of ${Fmt.money(a.amount)} given on ${Fmt.dayShort(a.occurredAt)}'),
                        )
                      : null,
                );
              },
            ),
          ],
          const SizedBox(height: 6),
        ],
      ),
    );
  }
}

class _History extends StatelessWidget {
  final StaffState staff;
  final DateTime month;
  final ValueChanged<DateTime> onMonth;

  const _History({required this.staff, required this.month, required this.onMonth});

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<StaffController>();
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final scheme = Theme.of(context).colorScheme;
    final s = staff;
    final m = s.member;
    final shown = s.countsIn(month);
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
                Expanded(child: Text('Month by month', style: t.titleSmall)),
                Text('${Fmt.money(s.paidTotal)} paid', style: moneyStyle(t.titleSmall, color: c.inText)),
              ],
            ),
          ),
          for (final (i, mo) in s.history.indexed) ...[
            if (i > 0) Divider(height: 1, indent: 16, color: c.hairline),
            Material(
              color: mo.month == shown ? scheme.primary.withValues(alpha: 0.08) : Colors.transparent,
              child: InkWell(
                onTap: () => onMonth(mo.month),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(Fmt.month(mo.month), style: t.bodyLarge?.copyWith(fontWeight: FontWeight.w600)),
                            Text(
                              [
                                '${Fmt.money(mo.due)} payable',
                                if (mo.paid >= 0.005) '${Fmt.money(mo.paid)} paid',
                                if (mo.hasChanges) _changes(mo),
                              ].join('  ·  '),
                              style: t.bodySmall?.copyWith(color: c.muted),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      ConstrainedBox(constraints: const BoxConstraints(maxWidth: 170), child: StaffStatusPill(s, mo.month)),
                    ],
                  ),
                ),
              ),
            ),
          ],
          if (changes.isNotEmpty) ...[
            Divider(height: 1, color: c.hairline),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: Text(s.daily ? 'Changes to the daily wage' : 'Raises', style: t.titleSmall),
            ),
            for (final ch in changes)
              ListTile(
                dense: true,
                leading: Icon(Icons.trending_up_rounded, color: c.muted),
                title: Text(payText(s.daily, ch.salary)),
                subtitle: Text('From ${Fmt.month(ch.fromMonth)}'),
                trailing: controller.canEdit
                    ? IconButton(
                        tooltip: 'Take back this change',
                        icon: const Icon(Icons.close_rounded, size: 18),
                        onPressed: () async {
                          final ok = await confirm(
                            context,
                            title: 'Take back this change?',
                            message: 'From ${Fmt.month(ch.fromMonth)} the pay goes back to what it was before.',
                            confirmLabel: 'Take back',
                          );
                          if (ok) await controller.deleteChange(ch);
                        },
                      )
                    : null,
              ),
          ],
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            child: Text(
              [
                'Joined on ${Fmt.dayShort(m.joinedOn)} at ${payText(s.daily, m.salary)}.',
                if (m.payStart.isAfter(m.joinedOn)) 'Pay is counted from ${Fmt.month(m.firstPayMonth)}.',
                if (m.leftOn != null) '${s.left ? 'Left' : 'Leaving'} on ${Fmt.dayShort(m.leftOn!)}.',
              ].join(' '),
              style: t.bodySmall?.copyWith(color: c.muted),
            ),
          ),
        ],
      ),
    );
  }

  static String _changes(StaffMonth mo) {
    final parts = [
      if (mo.bonuses.isNotEmpty) 'bonus',
      if (mo.absences.isNotEmpty) '${Fmt.number(mo.absentDays)} days absent',
      if (mo.deductions.isNotEmpty) 'deduction',
      if (mo.advances.isNotEmpty) 'advance off',
    ];
    final text = parts.join(', ');
    return text.isEmpty ? text : '${text[0].toUpperCase()}${text.substring(1)}';
  }
}
