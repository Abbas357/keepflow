import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/utils/formatters.dart';
import '../../state/invoice_controller.dart';
import '../../state/ledger_controller.dart';
import '../reports/type_report.dart';
import 'customer_page.dart';
import 'invoice_pane.dart';

Widget invoiceReport(String name) => _Provide(switch (name) {
  'invoices-outstanding' => const _Outstanding(),
  'invoices-by-customer' => const _ByCustomer(),
  'invoices-tax' => const _Year(tax: true),
  _ => const _Year(tax: false),
});

class _Provide extends StatelessWidget {
  final Widget child;

  const _Provide(this.child);

  @override
  Widget build(BuildContext context) {
    final id = context.select<LedgerController, String?>((l) => l.current?.id);
    return ChangeNotifierProvider(
      key: ValueKey(id),
      create: (_) => InvoiceController(context.read<LedgerController>())..load(),
      child: child,
    );
  }
}

String _account(BuildContext context) => context.select<LedgerController, String>((l) => l.current?.name ?? '');

String _money(double v) => v.abs() < 0.005 ? '' : Fmt.money(v);

ReportTone _owedTone(double v) => v >= 0.005 ? ReportTone.bad : ReportTone.plain;

/// Sales, or tax, month by month for a year.
class _Year extends StatefulWidget {
  final bool tax;

  const _Year({required this.tax});

  @override
  State<_Year> createState() => _YearState();
}

class _YearState extends State<_Year> {
  Period _period = Period(kind: PeriodKind.yearly, anchor: DateTime.now());

  @override
  Widget build(BuildContext context) {
    final c = context.watch<InvoiceController>();
    final title = widget.tax ? 'Tax' : 'Sales';
    if (c.loading) return ReportView(title: title, doc: null);
    final book = c.book;
    final now = DateTime.now();
    final thisMonth = DateTime(now.year, now.month);
    final year = _period.bounds!.$1.year;
    final first = book.firstMonth;
    final latest = book.lastMonth;
    final last = latest != null && latest.isAfter(thisMonth) ? latest : thisMonth;
    final months = [
      for (var m = DateTime(year); m.year == year && !m.isAfter(last); m = DateTime(m.year, m.month + 1))
        if (first != null && !m.isBefore(first)) book.monthSales(m),
    ];
    double sum(double Function(MonthSales) f) => months.fold(0.0, (s, m) => s + f(m));
    final invoiced = sum((m) => m.invoiced), received = sum((m) => m.received), owed = sum((m) => m.owed), tax = sum((m) => m.tax);
    final bar = ReportPeriodBar(period: _period, kinds: const [PeriodKind.yearly], onChanged: (p) => setState(() => _period = p));
    final table = widget.tax
        ? ReportTable(
            columns: const [
              ReportColumn('Month'),
              ReportColumn('Invoiced', number: true),
              ReportColumn('Before tax', number: true),
              ReportColumn('Tax', number: true),
            ],
            rows: [
              for (final m in months.reversed)
                [
                  ReportCell(Fmt.month(m.month)),
                  ReportCell(_money(m.invoiced)),
                  ReportCell(_money(m.invoiced - m.tax)),
                  ReportCell(_money(m.tax), ReportTone.warn),
                ],
            ],
            total: [
              const ReportCell('Total'),
              ReportCell(Fmt.money(invoiced)),
              ReportCell(Fmt.money(invoiced - tax)),
              ReportCell(Fmt.money(tax), ReportTone.warn),
            ],
            empty: book.taxUsed
                ? 'No invoices in ${_period.label}.'
                : 'No invoice has tax yet. Set a tax percent on an invoice, or for every new one in Business details.',
          )
        : ReportTable(
            columns: const [
              ReportColumn('Month'),
              ReportColumn('Invoiced', number: true),
              ReportColumn('Received', number: true),
              ReportColumn('Still owed', number: true),
            ],
            rows: [
              for (final m in months.reversed)
                [
                  ReportCell(Fmt.month(m.month)),
                  ReportCell(_money(m.invoiced)),
                  ReportCell(_money(m.received), ReportTone.good),
                  m.owed < 0.005
                      ? ReportCell(m.invoiced < 0.005 ? '' : 'Paid', ReportTone.muted)
                      : ReportCell(Fmt.money(m.owed), ReportTone.bad),
                ],
            ],
            total: [
              const ReportCell('Total'),
              ReportCell(Fmt.money(invoiced)),
              ReportCell(Fmt.money(received), ReportTone.good),
              ReportCell(Fmt.money(owed), _owedTone(owed)),
            ],
            empty: 'No invoices in ${_period.label}.',
          );
    return ReportView(
      title: title,
      period: bar,
      doc: ReportDoc(
        title: title,
        account: _account(context),
        period: _period.label,
        totals: widget.tax
            ? [
                ReportTotal('Tax charged', Fmt.money(tax), ReportTone.warn),
                ReportTotal('Invoiced', Fmt.money(invoiced)),
                ReportTotal('Before tax', Fmt.money(invoiced - tax)),
              ]
            : [
                ReportTotal('Invoiced', Fmt.money(invoiced)),
                ReportTotal('Received', Fmt.money(received), ReportTone.good),
                ReportTotal('Still owed', Fmt.money(owed), _owedTone(owed)),
                ReportTotal('Owed today, all time', Fmt.money(book.outstanding), _owedTone(book.outstanding)),
              ],
        tables: [if (!widget.tax || book.taxUsed) table else ReportTable(columns: const [ReportColumn('Month')], rows: const [], empty: table.empty)],
      ),
    );
  }
}

class _Outstanding extends StatelessWidget {
  const _Outstanding();

  @override
  Widget build(BuildContext context) {
    final c = context.watch<InvoiceController>();
    const title = 'Outstanding';
    if (c.loading) return const ReportView(title: title, doc: null);
    final book = c.book;
    final ages = book.byAge;
    double sum(InvoiceAge a) => ages[a]!.fold(0.0, (s, i) => s + i.balance);
    return ReportView(
      title: title,
      doc: ReportDoc(
        title: title,
        account: _account(context),
        period: 'As of ${Fmt.dayShort(book.today)}',
        totals: [
          ReportTotal('Outstanding', Fmt.money(book.outstanding), _owedTone(book.outstanding)),
          ReportTotal('Overdue', Fmt.money(book.overdue), _owedTone(book.overdue)),
          ReportTotal('Not yet due', Fmt.money(sum(InvoiceAge.notDue))),
          ReportTotal('Unpaid invoices', '${ages.values.fold(0, (s, l) => s + l.length)}'),
        ],
        tables: [
          for (final age in InvoiceAge.values)
            ReportTable(
              title: age.label,
              columns: const [
                ReportColumn('Customer'),
                ReportColumn('Invoice'),
                ReportColumn('Due'),
                ReportColumn('Total', number: true),
                ReportColumn('Owed', number: true),
              ],
              rows: [
                for (final i in ages[age]!)
                  [
                    ReportCell(i.name),
                    ReportCell(i.number),
                    ReportCell(Fmt.dayShort(i.invoice.dueOn), age == InvoiceAge.notDue ? ReportTone.plain : ReportTone.bad),
                    ReportCell(Fmt.money(i.total)),
                    ReportCell(Fmt.money(i.balance), age == InvoiceAge.notDue ? ReportTone.plain : ReportTone.bad),
                  ],
              ],
              total: ages[age]!.isEmpty
                  ? null
                  : [
                      const ReportCell('Total'),
                      ReportCell.blank,
                      ReportCell.blank,
                      ReportCell.blank,
                      ReportCell(Fmt.money(sum(age)), age == InvoiceAge.notDue ? ReportTone.plain : ReportTone.bad),
                    ],
              empty: 'None.',
              onTap: (r) => openInvoicePage(context, ages[age]![r].id),
            ),
        ],
      ),
    );
  }
}

class _ByCustomer extends StatelessWidget {
  const _ByCustomer();

  @override
  Widget build(BuildContext context) {
    final c = context.watch<InvoiceController>();
    const title = 'By customer';
    if (c.loading) return const ReportView(title: title, doc: null);
    final book = c.book;
    final customers = [for (final cu in book.customers) if (cu.invoices.any((i) => i.counts)) cu];
    double sum(double Function(CustomerState) f) => customers.fold(0.0, (s, cu) => s + f(cu));
    final invoiced = sum((cu) => cu.invoiced), paid = sum((cu) => cu.paid), owed = sum((cu) => cu.owed);
    return ReportView(
      title: title,
      doc: ReportDoc(
        title: title,
        account: _account(context),
        period: 'All time, as of ${Fmt.dayShort(book.today)}',
        totals: [
          ReportTotal('Invoiced', Fmt.money(invoiced)),
          ReportTotal('Paid', Fmt.money(paid), ReportTone.good),
          ReportTotal('Owed', Fmt.money(owed), _owedTone(owed)),
          ReportTotal('Customers owing', '${customers.where((cu) => cu.owing).length}'),
        ],
        tables: [
          ReportTable(
            columns: const [
              ReportColumn('Customer'),
              ReportColumn('Invoices', number: true),
              ReportColumn('Invoiced', number: true),
              ReportColumn('Paid', number: true),
              ReportColumn('Owed', number: true),
            ],
            rows: [
              for (final cu in customers)
                [
                  ReportCell(cu.person.name),
                  ReportCell('${cu.invoices.where((i) => i.counts).length}'),
                  ReportCell(Fmt.money(cu.invoiced)),
                  ReportCell(_money(cu.paid), ReportTone.good),
                  cu.owing
                      ? ReportCell(Fmt.money(cu.owed), cu.lateDays > 0 ? ReportTone.bad : ReportTone.plain)
                      : const ReportCell('Paid up', ReportTone.muted),
                ],
            ],
            total: [
              const ReportCell('Total'),
              ReportCell('${customers.fold(0, (s, cu) => s + cu.invoices.where((i) => i.counts).length)}'),
              ReportCell(Fmt.money(invoiced)),
              ReportCell(Fmt.money(paid), ReportTone.good),
              ReportCell(Fmt.money(owed), _owedTone(owed)),
            ],
            empty: 'No invoices yet.',
            onTap: (r) => openCustomerPage(context, customers[r].person.id),
          ),
        ],
      ),
    );
  }
}
