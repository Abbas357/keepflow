import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/utils/formatters.dart';
import '../../state/grocery_controller.dart';
import '../../state/ledger_controller.dart';
import '../reports/type_report.dart';
import 'item_page.dart';

Widget groceryReport(String name) => _Provide(switch (name) {
  'grocery-prices' => const _Prices(),
  'grocery-by-month' => const _ByMonth(),
  _ => const _ThisMonth(),
});

class _Provide extends StatelessWidget {
  final Widget child;

  const _Provide(this.child);

  @override
  Widget build(BuildContext context) {
    final id = context.select<LedgerController, String?>((l) => l.current?.id);
    return ChangeNotifierProvider(key: ValueKey(id), create: (_) => GroceryController(context.read<LedgerController>())..load(), child: child);
  }
}

String _account(BuildContext context) => context.select<LedgerController, String>((l) => l.current?.name ?? '');

String _money(double v) => v.abs() < 0.005 ? '' : Fmt.money(v);

/// Left in green, over in red.
ReportCell _leftCell(double left, {bool budgeted = true}) {
  if (!budgeted) return const ReportCell('No budget', ReportTone.muted);
  if (left < -0.004) return ReportCell('Over ${Fmt.money(-left)}', ReportTone.bad);
  return ReportCell(Fmt.money(left), ReportTone.good);
}

/// By category: planned, bought, and the difference.
class _ThisMonth extends StatefulWidget {
  const _ThisMonth();

  @override
  State<_ThisMonth> createState() => _ThisMonthState();
}

class _ThisMonthState extends State<_ThisMonth> {
  Period? _period;

  @override
  Widget build(BuildContext context) {
    final c = context.watch<GroceryController>();
    const title = 'This month';
    if (c.loading) return const ReportView(title: title, doc: null);
    final book = c.book;
    final period = _period ?? Period(kind: PeriodKind.monthly, anchor: book.current?.start ?? DateTime.now());
    final start = period.bounds!.$1;
    final m = book.monthAt(start);
    final bar = ReportPeriodBar(period: period, kinds: const [PeriodKind.monthly], onChanged: (p) => setState(() => _period = p));
    final rows = m?.byCategory ?? const <GroceryCategoryTotal>[];
    return ReportView(
      title: title,
      period: bar,
      doc: ReportDoc(
        title: title,
        account: _account(context),
        period: period.label,
        totals: m == null
            ? const []
            : [
                ReportTotal('Budget', m.budget < 0.005 ? 'None' : Fmt.money(m.budget)),
                ReportTotal('Planned', Fmt.money(m.planned)),
                ReportTotal('Bought', Fmt.money(m.spent)),
                m.overBudget
                    ? ReportTotal('Over budget', Fmt.money(-m.left), ReportTone.bad)
                    : ReportTotal('Left', m.budget < 0.005 ? '-' : Fmt.money(m.left), ReportTone.good),
              ],
        tables: [
          ReportTable(
            columns: const [
              ReportColumn('Category'),
              ReportColumn('Planned', number: true),
              ReportColumn('Bought', number: true),
              ReportColumn('Difference', number: true),
            ],
            rows: [
              for (final r in rows) [ReportCell(r.category.label), ReportCell(_money(r.planned)), ReportCell(_money(r.spent)), _difference(r.difference)],
            ],
            total: m == null || rows.isEmpty
                ? null
                : [
                    const ReportCell('Total'),
                    ReportCell(Fmt.money(m.planned)),
                    ReportCell(Fmt.money(m.spent)),
                    _difference((m.planned * 100 - m.spent * 100).round() / 100),
                  ],
            empty: m == null ? 'No list was started for ${period.label}.' : 'Nothing planned or bought.',
          ),
          if (m != null && m.extras.isNotEmpty)
            ReportTable(
              title: 'Not on the list',
              columns: const [ReportColumn('Item'), ReportColumn('Bought'), ReportColumn('Spent', number: true)],
              rows: [
                for (final l in m.extras) [ReportCell(l.name), ReportCell(l.qty(l.bought)), ReportCell(Fmt.money(l.spent))],
              ],
            ),
        ],
      ),
    );
  }

  /// Under the plan is good, over it is bad.
  static ReportCell _difference(double d) {
    if (d.abs() < 0.005) return const ReportCell('');
    return d > 0 ? ReportCell('${Fmt.money(d)} under', ReportTone.good) : ReportCell('${Fmt.money(-d)} over', ReportTone.bad);
  }
}

/// Items whose price moved, since last month and since three months ago.
class _Prices extends StatelessWidget {
  const _Prices();

  static ReportCell _pct(double? p) {
    if (p == null) return ReportCell.blank;
    final r = p.round();
    return ReportCell(priceChangeText(p), r > 0 ? ReportTone.bad : (r < 0 ? ReportTone.good : ReportTone.muted));
  }

  @override
  Widget build(BuildContext context) {
    final c = context.watch<GroceryController>();
    const title = 'Price changes';
    if (c.loading) return const ReportView(title: title, doc: null);
    final book = c.book;
    final rows =
        [for (final i in book.items) (item: i, month: book.changeSinceLastMonth(i), three: book.changeSince(i, 3))]
            .where((r) => (r.month.percent ?? 0).round() != 0 || (r.three.percent ?? 0).round() != 0)
            .toList()
          ..sort((a, b) => (b.month.percent ?? b.three.percent ?? 0).abs().compareTo((a.month.percent ?? a.three.percent ?? 0).abs()));
    final up = rows.where((r) => (r.month.percent ?? 0).round() > 0).length;
    final down = rows.where((r) => (r.month.percent ?? 0).round() < 0).length;
    return ReportView(
      title: title,
      doc: ReportDoc(
        title: title,
        account: _account(context),
        period: 'As of ${Fmt.dayShort(book.today)}',
        totals: [
          ReportTotal('Up since last month', '$up', up > 0 ? ReportTone.bad : ReportTone.plain),
          ReportTotal('Down since last month', '$down', down > 0 ? ReportTone.good : ReportTone.plain),
          ReportTotal('Items with a price', '${book.items.where((i) => book.latestPrice(i) > 0).length} of ${book.items.length}'),
        ],
        tables: [
          ReportTable(
            columns: const [
              ReportColumn('Item'),
              ReportColumn('Now', number: true),
              ReportColumn('3 months ago', number: true),
              ReportColumn('Since then', number: true),
              ReportColumn('Last month', number: true),
              ReportColumn('Since last month', number: true),
            ],
            rows: [
              for (final r in rows)
                [
                  ReportCell('${r.item.name} (${r.item.unit.short})'),
                  ReportCell(Fmt.money(r.month.now)),
                  r.three.then == null ? ReportCell.blank : ReportCell(Fmt.money(r.three.then!)),
                  _pct(r.three.percent),
                  r.month.then == null ? ReportCell.blank : ReportCell(Fmt.money(r.month.then!)),
                  _pct(r.month.percent),
                ],
            ],
            empty: 'No price has moved yet. Each purchase keeps its price, so changes show here as you shop.',
            onTap: (n) => openItemPage(context, rows[n].item.id),
          ),
        ],
      ),
    );
  }
}

/// Each month of a year: budget, spent, left or over.
class _ByMonth extends StatefulWidget {
  const _ByMonth();

  @override
  State<_ByMonth> createState() => _ByMonthState();
}

class _ByMonthState extends State<_ByMonth> {
  Period _period = Period(kind: PeriodKind.yearly, anchor: DateTime.now());

  @override
  Widget build(BuildContext context) {
    final c = context.watch<GroceryController>();
    const title = 'By month';
    if (c.loading) return const ReportView(title: title, doc: null);
    final year = _period.bounds!.$1.year;
    final months = [
      for (final m in c.book.months)
        if (m.start.year == year) m,
    ];
    double sum(double Function(GroceryMonthState) f) => months.fold(0, (s, m) => (s * 100 + f(m) * 100).round() / 100);
    final budget = sum((m) => m.budget), spent = sum((m) => m.spent), planned = sum((m) => m.planned);
    final budgeted = months.where((m) => m.budget >= 0.005).toList();
    final leftOfBudgeted = budgeted.fold(0.0, (s, m) => (s * 100 + m.left * 100).round() / 100);
    return ReportView(
      title: title,
      period: ReportPeriodBar(period: _period, kinds: const [PeriodKind.yearly], onChanged: (p) => setState(() => _period = p)),
      doc: ReportDoc(
        title: title,
        account: _account(context),
        period: _period.label,
        totals: [
          ReportTotal('Spent', Fmt.money(spent)),
          ReportTotal('Budget', Fmt.money(budget)),
          leftOfBudgeted < -0.004
              ? ReportTotal('Over budget', Fmt.money(-leftOfBudgeted), ReportTone.bad)
              : ReportTotal('Left', Fmt.money(leftOfBudgeted), ReportTone.good),
          ReportTotal('A month on average', months.isEmpty ? '-' : Fmt.money((spent / months.length * 100).round() / 100)),
        ],
        tables: [
          ReportTable(
            columns: const [
              ReportColumn('Month'),
              ReportColumn('Budget', number: true),
              ReportColumn('Planned', number: true),
              ReportColumn('Spent', number: true),
              ReportColumn('Left or over', number: true),
            ],
            rows: [
              for (final m in months.reversed)
                [
                  ReportCell(Fmt.month(m.start)),
                  ReportCell(_money(m.budget)),
                  ReportCell(_money(m.planned)),
                  ReportCell(Fmt.money(m.spent)),
                  _leftCell(m.left, budgeted: m.budget >= 0.005),
                ],
            ],
            total: months.isEmpty
                ? null
                : [
                    const ReportCell('Total'),
                    ReportCell(Fmt.money(budget)),
                    ReportCell(Fmt.money(planned)),
                    ReportCell(Fmt.money(spent)),
                    _leftCell(leftOfBudgeted, budgeted: budgeted.isNotEmpty),
                  ],
            empty: 'No month was started in $year.',
          ),
        ],
      ),
    );
  }
}
