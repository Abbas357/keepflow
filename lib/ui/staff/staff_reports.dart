import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/utils/formatters.dart';
import '../../state/ledger_controller.dart';
import '../../state/staff_controller.dart';
import '../reports/type_report.dart';
import 'salary_slip.dart';
import 'staff_widgets.dart';

Widget staffReport(String name) => _Provide(name == 'staff-advances' ? const _Advances() : const _Payroll());

class _Provide extends StatelessWidget {
  final Widget child;

  const _Provide(this.child);

  @override
  Widget build(BuildContext context) {
    final id = context.select<LedgerController, String?>((l) => l.current?.id);
    return ChangeNotifierProvider(
      key: ValueKey(id),
      create: (_) => StaffController(context.read<LedgerController>())..load(),
      child: child,
    );
  }
}

String _account(BuildContext context) => context.select<LedgerController, String>((l) => l.current?.name ?? '');

String _money(double v) => v.abs() < 0.005 ? '' : Fmt.money(v);

class _Payroll extends StatefulWidget {
  const _Payroll();

  @override
  State<_Payroll> createState() => _PayrollState();
}

class _PayrollState extends State<_Payroll> {
  DateTime? _month;

  @override
  Widget build(BuildContext context) {
    final c = context.watch<StaffController>();
    const title = 'Payroll';
    if (c.loading) return const ReportView(title: title, doc: null);
    final book = c.book;
    final month = _month != null && book.monthRange.contains(_month) ? _month! : book.payMonth;
    final staff = book.list(month);
    final totals = book.totals(month);
    List<ReportCell> row(StaffState s) {
      final mo = s.at(month);
      final toPay = s.toPayIn(month), balance = s.balanceIn(month);
      final left = toPay >= 0.005
          ? ReportCell(Fmt.money(toPay), ReportTone.bad)
          : balance <= -0.005
          ? ReportCell('Owes ${Fmt.money(-balance)}', ReportTone.warn)
          : ReportCell(s.paidIn(month) >= 0.005 ? 'Paid' : '', ReportTone.muted);
      if (mo == null || s.after(month)) {
        return [
          ReportCell(
            '${s.name}, ${mo == null ? s.statusLabelIn(month).toLowerCase() : 'left ${Fmt.dayShort(s.member.leftOn!)}'}',
            ReportTone.muted,
          ),
          ReportCell.blank,
          ReportCell.blank,
          ReportCell.blank,
          ReportCell.blank,
          ReportCell.blank,
          ReportCell.blank,
          left,
        ];
      }
      return [
        ReportCell(s.name),
        ReportCell(_money(mo.base)),
        ReportCell(_money(mo.bonus), ReportTone.good),
        ReportCell(_money(mo.deduction + mo.absent), ReportTone.bad),
        ReportCell(_money(mo.advance), ReportTone.bad),
        ReportCell(_money(mo.carried)),
        ReportCell(_money(s.paidIn(month)), ReportTone.good),
        left,
      ];
    }

    return ReportView(
      title: title,
      links: [
        if (staff.isNotEmpty)
          Text('Tap an employee to see their salary slip.', style: Theme.of(context).textTheme.bodySmall),
      ],
      period: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 340),
        child: MonthBar(month: month, months: book.monthRange, onChanged: (m) => setState(() => _month = m)),
      ),
      doc: ReportDoc(
        title: title,
        account: _account(context),
        period: Fmt.month(month),
        totals: [
          ReportTotal('Payable', Fmt.money(totals.payable)),
          ReportTotal('Paid', Fmt.money(totals.paid), ReportTone.good),
          ReportTotal('Left to pay', Fmt.money(totals.left), totals.left >= 0.005 ? ReportTone.bad : ReportTone.plain),
          ReportTotal('Advances out', Fmt.money(totals.advances), totals.advances >= 0.005 ? ReportTone.warn : ReportTone.plain),
        ],
        tables: [
          ReportTable(
            columns: const [
              ReportColumn('Employee'),
              ReportColumn('Salary', number: true),
              ReportColumn('Bonus', number: true),
              ReportColumn('Deducted', number: true),
              ReportColumn('Advance', number: true),
              ReportColumn('Brought', number: true),
              ReportColumn('Paid', number: true),
              ReportColumn('Left', number: true),
            ],
            rows: [for (final s in staff) row(s)],
            total: [
              const ReportCell('Total'),
              ReportCell.blank,
              ReportCell.blank,
              ReportCell.blank,
              ReportCell.blank,
              ReportCell.blank,
              ReportCell(Fmt.money(totals.paid), ReportTone.good),
              ReportCell(Fmt.money(totals.left), totals.left >= 0.005 ? ReportTone.bad : ReportTone.plain),
            ],
            empty: 'No one is on the payroll in ${Fmt.month(month)}.',
            // The salary slip is the employee's own page; a tap opens it rather than building it again.
            onTap: (i) {
              if (staff[i].at(month) != null) showSalarySlip(context, memberId: staff[i].id, month: month);
            },
          ),
        ],
      ),
    );
  }
}

class _Advances extends StatelessWidget {
  const _Advances();

  @override
  Widget build(BuildContext context) {
    final c = context.watch<StaffController>();
    const title = 'Advances';
    if (c.loading) return const ReportView(title: title, doc: null);
    final book = c.book;
    final month = book.thisMonth;
    final rows = [
      // Everyone with an advance, those who left too, so nothing still owed drops out.
      for (final s in book.members)
        if (s.advancesGivenIn(month) >= 0.005)
          (
            s,
            s.advances.where((a) => a.$1.occurredAt.isBefore(monthAfter(month, 1))).length,
            s.advancesGivenIn(month),
            s.advanceOutIn(month),
          ),
    ]..sort((a, b) => b.$4.compareTo(a.$4));
    final given = rows.fold(0.0, (s, r) => s + r.$3);
    final owed = rows.fold(0.0, (s, r) => s + r.$4);
    return ReportView(
      title: title,
      doc: ReportDoc(
        title: title,
        account: _account(context),
        period: 'As of ${Fmt.dayShort(book.today)}',
        totals: [
          ReportTotal('Still owed back', Fmt.money(owed), owed >= 0.005 ? ReportTone.warn : ReportTone.plain),
          ReportTotal('Given in all', Fmt.money(given)),
          ReportTotal('Paid back', Fmt.money(given - owed), ReportTone.good),
          ReportTotal('Employees owing', '${rows.where((r) => r.$4 >= 0.005).length}'),
        ],
        tables: [
          ReportTable(
            columns: const [
              ReportColumn('Employee'),
              ReportColumn('Advances', number: true),
              ReportColumn('Given', number: true),
              ReportColumn('Paid back', number: true),
              ReportColumn('Still owed', number: true),
            ],
            rows: [
              for (final (s, n, g, o) in rows)
                [
                  ReportCell(s.name, o < 0.005 ? ReportTone.muted : ReportTone.plain),
                  ReportCell('$n'),
                  ReportCell(Fmt.money(g)),
                  ReportCell(_money(g - o), ReportTone.good),
                  o < 0.005 ? const ReportCell('Paid back', ReportTone.muted) : ReportCell(Fmt.money(o), ReportTone.warn),
                ],
            ],
            total: [
              const ReportCell('Total'),
              ReportCell('${rows.fold(0, (s, r) => s + r.$2)}'),
              ReportCell(Fmt.money(given)),
              ReportCell(Fmt.money(given - owed), ReportTone.good),
              ReportCell(Fmt.money(owed), owed >= 0.005 ? ReportTone.warn : ReportTone.plain),
            ],
            empty: 'No advances given.',
          ),
        ],
      ),
    );
  }
}
