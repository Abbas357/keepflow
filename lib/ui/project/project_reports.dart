import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/utils/formatters.dart';
import '../../state/ledger_controller.dart';
import '../../state/project_controller.dart';
import '../reports/type_report.dart';
import 'project_sheets.dart';

Widget projectReport(String name) => _Provide(name == 'project-profit' ? const _Profit() : const _Budget());

class _Provide extends StatelessWidget {
  final Widget child;

  const _Provide(this.child);

  @override
  Widget build(BuildContext context) {
    final id = context.select<LedgerController, String?>((l) => l.current?.id);
    return ChangeNotifierProvider(
      key: ValueKey(id),
      create: (_) => ProjectController(context.read<LedgerController>())..load(),
      child: child,
    );
  }
}

String _account(BuildContext context) => context.select<LedgerController, String>((l) => l.current?.name ?? '');

ReportTone _sign(double v) => v <= -0.005 ? ReportTone.bad : ReportTone.good;

/// The statement and the summary PDF already exist; a report links to them.
List<Widget> _links(BuildContext context, ProjectBook book) => [
  if (book.setUp) ...[
    OutlinedButton.icon(
      onPressed: () => openStatement(context),
      icon: const Icon(Icons.request_page_outlined),
      label: const Text('Statement for the client'),
    ),
    OutlinedButton.icon(
      onPressed: () => openSummary(context),
      icon: const Icon(Icons.picture_as_pdf_outlined),
      label: const Text('Summary as PDF'),
    ),
  ],
];

class _Budget extends StatelessWidget {
  const _Budget();

  @override
  Widget build(BuildContext context) {
    final p = context.watch<ProjectController>();
    const title = 'Budget';
    if (p.loading) return const ReportView(title: title, doc: null);
    final book = p.book;
    final left = book.budgetLeft;
    return ReportView(
      title: title,
      links: _links(context, book),
      doc: ReportDoc(
        title: title,
        account: _account(context),
        period: 'As of ${Fmt.dayShort(DateTime.now())}',
        totals: [
          ReportTotal('Budget', Fmt.money(book.budget)),
          ReportTotal('Spent', Fmt.money(book.spent), ReportTone.bad),
          book.overBudget >= 0.005
              ? ReportTotal('Over budget', Fmt.money(book.overBudget), ReportTone.bad)
              : ReportTotal('Left', Fmt.money(book.budgeted ? left : 0), ReportTone.good),
          ReportTotal(
            'Headings over',
            '${book.overHeadings.length}',
            book.overHeadings.isEmpty ? ReportTone.plain : ReportTone.bad,
          ),
        ],
        tables: [
          ReportTable(
            columns: const [
              ReportColumn('Heading'),
              ReportColumn('Planned', number: true),
              ReportColumn('Spent', number: true),
              ReportColumn('Used', number: true),
              ReportColumn('Left', number: true),
            ],
            rows: [
              for (final h in book.byHeading)
                [
                  ReportCell(h.name, h.heading == null ? ReportTone.muted : ReportTone.plain),
                  ReportCell(h.budgeted ? Fmt.money(h.planned) : 'Not planned', h.budgeted ? ReportTone.plain : ReportTone.muted),
                  ReportCell(Fmt.money(h.spent)),
                  ReportCell(h.budgeted ? '${(h.used * 100).round()}%' : '', h.over ? ReportTone.bad : ReportTone.plain),
                  !h.budgeted
                      ? ReportCell.blank
                      : h.over
                      ? ReportCell('Over ${Fmt.money(h.overBy)}', ReportTone.bad)
                      : ReportCell(Fmt.money(h.left), ReportTone.good),
                ],
            ],
            total: [
              const ReportCell('Total'),
              ReportCell(Fmt.money(book.budget)),
              ReportCell(Fmt.money(book.spent)),
              ReportCell(book.budgeted ? '${(book.spent / book.budget * 100).round()}%' : ''),
              !book.budgeted
                  ? ReportCell.blank
                  : book.overBudget >= 0.005
                  ? ReportCell('Over ${Fmt.money(book.overBudget)}', ReportTone.bad)
                  : ReportCell(Fmt.money(left), ReportTone.good),
            ],
            empty: book.setUp ? 'No headings yet. Plan the budget under headings to see it here.' : 'The project is not set up yet.',
          ),
        ],
      ),
    );
  }
}

class _Profit extends StatelessWidget {
  const _Profit();

  @override
  Widget build(BuildContext context) {
    final p = context.watch<ProjectController>();
    const title = 'Profit';
    if (p.loading) return const ReportView(title: title, doc: null);
    final book = p.book;
    final expected = book.expectedProfit;
    final lines = [
      ('Agreed price', book.agreed, ReportTone.plain),
      ('Received from the client', book.received, ReportTone.good),
      ('Still to come', book.toCome, book.toCome >= 0.005 ? ReportTone.warn : ReportTone.plain),
      ('Spent', book.spent, ReportTone.bad),
      ('Profit so far', book.profit, _sign(book.profit)),
      if (book.budgeted) ('Budget', book.budget, ReportTone.plain),
    ];
    return ReportView(
      title: title,
      links: _links(context, book),
      doc: ReportDoc(
        title: title,
        account: _account(context),
        period: book.finished ? 'Finished' : 'As of ${Fmt.dayShort(DateTime.now())}',
        totals: [
          ReportTotal('Agreed', Fmt.money(book.agreed)),
          ReportTotal('Profit so far', Fmt.money(book.profit), _sign(book.profit)),
          ReportTotal('Expected profit', expected == null ? 'No budget' : Fmt.money(expected), expected == null ? ReportTone.muted : _sign(expected)),
          ReportTotal('Still to come', Fmt.money(book.toCome), book.toCome >= 0.005 ? ReportTone.warn : ReportTone.plain),
        ],
        tables: [
          ReportTable(
            columns: const [ReportColumn('Figure'), ReportColumn('Amount', number: true)],
            rows: [
              if (book.setUp)
                for (final (label, v, tone) in lines) [ReportCell(label), ReportCell(Fmt.money(v), tone)],
            ],
            total: !book.setUp
                ? null
                : [
                    const ReportCell('Expected profit'),
                    expected == null
                        ? const ReportCell('Plan a budget to see it', ReportTone.muted)
                        : ReportCell(Fmt.money(expected), _sign(expected)),
                  ],
            empty: 'The project is not set up yet.',
          ),
        ],
      ),
    );
  }
}
