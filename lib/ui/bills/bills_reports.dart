import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/utils/formatters.dart';
import '../../state/bills_controller.dart';
import '../../state/ledger_controller.dart';
import '../reports/type_report.dart';
import 'bills_widgets.dart';

Widget billsReport(String name) => _Provide(name == 'bills-cost-per-year' ? const _CostPerYear() : const _ThisMonth());

class _Provide extends StatelessWidget {
  final Widget child;

  const _Provide(this.child);

  @override
  Widget build(BuildContext context) {
    final id = context.select<LedgerController, String?>((l) => l.current?.id);
    return ChangeNotifierProvider(
      key: ValueKey(id),
      create: (_) => BillsController(context.read<LedgerController>())..load(),
      child: child,
    );
  }
}

String _account(BuildContext context) => context.select<LedgerController, String>((l) => l.current?.name ?? '');

class _ThisMonth extends StatelessWidget {
  const _ThisMonth();

  @override
  Widget build(BuildContext context) {
    final c = context.watch<BillsController>();
    const title = 'This month';
    if (c.loading) return const ReportView(title: title, doc: null);
    final book = c.book;
    final lines = book.monthLines;
    return ReportView(
      title: title,
      doc: ReportDoc(
        title: title,
        account: _account(context),
        period: Fmt.month(book.today),
        totals: [
          ReportTotal('Overdue', Fmt.money(book.overdue), book.overdue >= 0.005 ? ReportTone.bad : ReportTone.plain),
          ReportTotal('Due this month', Fmt.money(book.dueThisMonth)),
          ReportTotal('Paid this month', Fmt.money(book.paidThisMonth), ReportTone.good),
        ],
        tables: [
          ReportTable(
            columns: const [
              ReportColumn('Bill'),
              ReportColumn('Day'),
              ReportColumn('Status'),
              ReportColumn('Amount', number: true),
            ],
            rows: [
              for (final l in lines)
                [
                  ReportCell(l.bill.bill.name),
                  ReportCell(Fmt.dayShort(l.day)),
                  ReportCell(
                    l.kind == BillLineKind.due && l.day == book.today ? 'Due today' : l.kind.label,
                    switch (l.kind) {
                      BillLineKind.overdue => ReportTone.bad,
                      BillLineKind.paid => ReportTone.good,
                      BillLineKind.due => ReportTone.plain,
                    },
                  ),
                  ReportCell(
                    l.bill.bill.varies && l.kind != BillLineKind.paid ? 'about ${Fmt.money(l.amount)}' : Fmt.money(l.amount),
                    l.kind == BillLineKind.paid ? ReportTone.good : ReportTone.plain,
                  ),
                ],
            ],
            empty: 'No bills due or paid this month.',
          ),
        ],
      ),
    );
  }
}

class _CostPerYear extends StatelessWidget {
  const _CostPerYear();

  @override
  Widget build(BuildContext context) {
    final c = context.watch<BillsController>();
    const title = 'Cost per year';
    if (c.loading) return const ReportView(title: title, doc: null);
    final book = c.book;
    final bills = [for (final b in book.bills) if (b.perYear > 0) b]..sort((a, b) => b.perYear.compareTo(a.perYear));
    return ReportView(
      title: title,
      doc: ReportDoc(
        title: title,
        account: _account(context),
        period: 'Bills that repeat, as they stand today',
        totals: [
          ReportTotal('Per month', Fmt.money(book.perMonth)),
          ReportTotal('Per year', Fmt.money(book.perYear)),
          ReportTotal('Bills', '${bills.length}'),
        ],
        tables: [
          ReportTable(
            columns: const [
              ReportColumn('Bill'),
              ReportColumn('Repeats'),
              ReportColumn('Amount', number: true),
              ReportColumn('Per month', number: true),
              ReportColumn('Per year', number: true),
            ],
            rows: [
              for (final b in bills)
                [
                  ReportCell(b.bill.name),
                  ReportCell(everyShort(b.bill)),
                  ReportCell(billAmountText(b)),
                  ReportCell(Fmt.money(b.perMonth)),
                  ReportCell(Fmt.money(b.perYear)),
                ],
            ],
            total: [
              const ReportCell('Total'),
              ReportCell.blank,
              ReportCell.blank,
              ReportCell(Fmt.money(book.perMonth)),
              ReportCell(Fmt.money(book.perYear)),
            ],
            empty: 'No bills that repeat yet. Paused and ended bills cost nothing.',
          ),
        ],
      ),
    );
  }
}
