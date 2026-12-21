import 'package:flutter/material.dart';

import '../../core/utils/formatters.dart';
import '../reports/type_report.dart';

typedef MonthCollection = ({double expected, double collected, double outstanding});

/// Month by month for a year: what was owed in each month, what came in, and what of it is still owed.
class CollectionReport extends StatefulWidget {
  final String account;

  /// The first month anything was owed; months before it are left out.
  final DateTime? first;

  final MonthCollection Function(DateTime month) of;

  /// Owed from before this month, as the home shows it.
  final double arrears;

  const CollectionReport({super.key, required this.account, required this.first, required this.of, required this.arrears});

  @override
  State<CollectionReport> createState() => _CollectionReportState();
}

class _CollectionReportState extends State<CollectionReport> {
  Period _period = Period(kind: PeriodKind.yearly, anchor: DateTime.now());

  @override
  Widget build(BuildContext context) {
    const title = 'Collection';
    final now = DateTime.now();
    final thisMonth = DateTime(now.year, now.month);
    final year = _period.bounds!.$1.year;
    final first = widget.first;
    final months = [
      for (var m = DateTime(year); m.year == year && !m.isAfter(thisMonth); m = DateTime(m.year, m.month + 1))
        if (first != null && !m.isBefore(DateTime(first.year, first.month))) (m, widget.of(m)),
    ];
    double sum(double Function(MonthCollection) f) => months.fold(0.0, (s, m) => s + f(m.$2));
    final expected = sum((m) => m.expected), collected = sum((m) => m.collected), outstanding = sum((m) => m.outstanding);
    String money(double v) => v.abs() < 0.005 ? '' : Fmt.money(v);
    return ReportView(
      title: title,
      period: ReportPeriodBar(
        period: _period,
        kinds: const [PeriodKind.yearly],
        onChanged: (p) => setState(() => _period = p),
      ),
      doc: ReportDoc(
        title: title,
        account: widget.account,
        period: _period.label,
        totals: [
          ReportTotal('Expected', Fmt.money(expected)),
          ReportTotal('Collected', Fmt.money(collected), ReportTone.good),
          ReportTotal('Still owed', Fmt.money(outstanding), outstanding >= 0.005 ? ReportTone.bad : ReportTone.plain),
          ReportTotal('Arrears today', Fmt.money(widget.arrears), widget.arrears >= 0.005 ? ReportTone.bad : ReportTone.plain),
        ],
        tables: [
          ReportTable(
            columns: const [
              ReportColumn('Month'),
              ReportColumn('Expected', number: true),
              ReportColumn('Collected', number: true),
              ReportColumn('Still owed', number: true),
            ],
            rows: [
              for (final (m, v) in months.reversed)
                [
                  ReportCell(Fmt.month(m)),
                  ReportCell(money(v.expected)),
                  ReportCell(money(v.collected), ReportTone.good),
                  v.outstanding < 0.005
                      ? ReportCell(v.expected < 0.005 ? '' : 'Paid', ReportTone.muted)
                      : ReportCell(Fmt.money(v.outstanding), ReportTone.bad),
                ],
            ],
            total: [
              const ReportCell('Total'),
              ReportCell(Fmt.money(expected)),
              ReportCell(Fmt.money(collected), ReportTone.good),
              ReportCell(Fmt.money(outstanding), outstanding >= 0.005 ? ReportTone.bad : ReportTone.plain),
            ],
            empty: 'Nothing was owed in ${_period.label}.',
          ),
        ],
      ),
    );
  }
}
