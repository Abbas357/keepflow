import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/responsive.dart';
import '../../services/report_table.dart';
import '../../state/period.dart';
import '../shop/shop_widgets.dart' show moneyStyle, warnColor;
import '../widgets/common.dart';
import 'pdf_door.dart';
import 'report_actions.dart';

export '../../services/report_table.dart';
export '../../state/period.dart';

Color? toneColor(BuildContext context, ReportTone tone) => switch (tone) {
  ReportTone.plain => null,
  ReportTone.good => context.cash.inText,
  ReportTone.bad => context.cash.outText,
  ReportTone.warn => warnColor(context),
  ReportTone.muted => context.cash.muted,
};

/// Every account type's report: a title, the period, a row of totals, then a chart or tables. Nothing here writes.
class ReportView extends StatelessWidget {
  final ReportDoc? doc;

  final Widget? period;

  /// Shown in place of the tables; the PDF still prints them.
  final Widget? chart;

  /// Under the chart, where a figure needs saying in words.
  final Widget? below;

  /// Buttons to what the type already shows elsewhere, such as a statement or a slip, so it is not built twice.
  final List<Widget> links;

  final String title;

  const ReportView({
    super.key,
    required this.title,
    required this.doc,
    this.period,
    this.chart,
    this.below,
    this.links = const [],
  });

  Future<void> _pdf(BuildContext context, {required bool print}) async {
    final d = doc!;
    final profile = await ReportActions.profileOf(context);
    if (!context.mounted) return;
    final make = Pdf.doc(d, profile);
    if (print) {
      await Pdf.print(context, '${d.account} ${d.title}', make);
    } else {
      await Pdf.preview(context, '${d.account} ${d.title}', make);
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = doc;
    final t = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(title),
        actions: [
          IconButton(
            tooltip: 'Save as PDF',
            icon: const Icon(Icons.picture_as_pdf_outlined),
            onPressed: d == null ? null : () => _pdf(context, print: false),
          ),
          IconButton(
            tooltip: 'Print',
            icon: const Icon(Icons.print_outlined),
            onPressed: d == null ? null : () => _pdf(context, print: true),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: d == null
          ? const Center(child: CircularProgressIndicator())
          : PageBody(
              maxWidth: 1000,
              children: [
                Text(d.account, style: t.titleMedium),
                if (period == null && d.period.isNotEmpty) Text(d.period, style: t.bodySmall),
                if (period != null) ...[const SizedBox(height: 10), period!],
                const SizedBox(height: 14),
                if (d.totals.isNotEmpty) ReportTotals(d.totals),
                const SizedBox(height: 16),
                if (chart != null) ...[
                  Card(child: Padding(padding: const EdgeInsets.fromLTRB(12, 16, 16, 12), child: chart)),
                  if (below != null) ...[const SizedBox(height: 12), below!],
                ] else
                  for (final table in d.tables) ...[ReportTableView(table), const SizedBox(height: 16)],
                if (links.isNotEmpty) ...[
                  if (chart != null) const SizedBox(height: 16),
                  Wrap(spacing: 10, runSpacing: 10, children: links),
                ],
              ],
            ),
    );
  }
}

class ReportTotals extends StatelessWidget {
  final List<ReportTotal> totals;

  const ReportTotals(this.totals, {super.key});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return LayoutBuilder(
      builder: (context, box) {
        final cols = box.maxWidth < 560 ? 2 : (totals.length < 4 ? totals.length : 4);
        final w = (box.maxWidth - (cols - 1) * 10) / cols;
        return Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            for (final total in totals)
              SizedBox(
                width: w,
                child: Card(
                  margin: EdgeInsets.zero,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(total.label, style: t.labelMedium, maxLines: 1, overflow: TextOverflow.ellipsis),
                        const SizedBox(height: 4),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Text(
                            total.value,
                            style: moneyStyle(t.titleLarge, color: toneColor(context, total.tone)),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// A table on a computer, a list on a phone.
class ReportTableView extends StatelessWidget {
  final ReportTable table;

  const ReportTableView(this.table, {super.key});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (table.title.isNotEmpty)
          Padding(padding: const EdgeInsets.only(left: 4, bottom: 8), child: Text(table.title, style: t.titleMedium)),
        Card(
          margin: EdgeInsets.zero,
          clipBehavior: Clip.antiAlias,
          child: table.rows.isEmpty
              ? Padding(padding: const EdgeInsets.all(20), child: Text(table.empty, style: t.bodyMedium))
              : (context.isPhone ? _List(table) : _Grid(table)),
        ),
      ],
    );
  }
}

class _Grid extends StatelessWidget {
  final ReportTable table;

  const _Grid(this.table);

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final cols = table.columns;
    Widget cell(ReportCell v, int i, {TextStyle? style}) => Padding(
      padding: EdgeInsets.fromLTRB(i == 0 ? 16 : 14, 11, i == cols.length - 1 ? 16 : 14, 11),
      child: Text(
        v.text,
        textAlign: cols[i].number ? TextAlign.right : TextAlign.left,
        style: (cols[i].number ? moneyStyle(style ?? t.bodyMedium, weight: style?.fontWeight ?? FontWeight.w500) : style ?? t.bodyMedium)
            ?.copyWith(color: toneColor(context, v.tone)),
      ),
    );
    final grid = Table(
      // Flex beside intrinsic widths can squeeze a column below its text; only the first column takes what is left.
      columnWidths: const {0: MaxColumnWidth(IntrinsicColumnWidth(), FlexColumnWidth())},
      defaultColumnWidth: const IntrinsicColumnWidth(),
      defaultVerticalAlignment: TableCellVerticalAlignment.middle,
      children: [
        TableRow(
          decoration: BoxDecoration(color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.06)),
          children: [
            for (final (i, col) in cols.indexed)
              cell(ReportCell(col.label), i, style: t.labelMedium?.copyWith(fontWeight: FontWeight.w600)),
          ],
        ),
        for (final (r, row) in table.rows.indexed)
          TableRow(
            decoration: BoxDecoration(border: Border(top: BorderSide(color: c.hairline))),
            children: [
              for (final (i, v) in row.indexed)
                if (table.onTap case final tap?) TableRowInkWell(onTap: () => tap(r), child: cell(v, i)) else cell(v, i),
            ],
          ),
        if (table.total case final total?)
          TableRow(
            decoration: BoxDecoration(border: Border(top: BorderSide(color: c.hairline, width: 2))),
            children: [
              for (final (i, v) in total.indexed) cell(v, i, style: t.bodyMedium?.copyWith(fontWeight: FontWeight.w700)),
            ],
          ),
      ],
    );
    return LayoutBuilder(
      builder: (context, box) => SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: ConstrainedBox(constraints: BoxConstraints(minWidth: box.maxWidth), child: grid),
      ),
    );
  }
}

class _List extends StatelessWidget {
  final ReportTable table;

  const _List(this.table);

  @override
  Widget build(BuildContext context) {
    final rows = [...table.rows, ?table.total];
    return Column(
      children: [
        for (final (i, row) in rows.indexed) ...[
          if (i > 0) Divider(height: 1, color: context.cash.hairline),
          if (table.onTap case final tap? when i < table.rows.length)
            InkWell(onTap: () => tap(i), child: _Line(table.columns, row, total: false))
          else
            _Line(table.columns, row, total: table.total != null && i == rows.length - 1),
        ],
      ],
    );
  }
}

class _Line extends StatelessWidget {
  final List<ReportColumn> columns;
  final List<ReportCell> row;
  final bool total;

  const _Line(this.columns, this.row, {required this.total});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final last = row.length - 1;
    final middle = [
      for (var i = 1; i < last; i++)
        if (row[i].text.isNotEmpty) i,
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  row.first.text,
                  style: (total ? t.titleSmall?.copyWith(fontWeight: FontWeight.w700) : t.titleSmall)
                      ?.copyWith(color: toneColor(context, row.first.tone)),
                ),
              ),
              const SizedBox(width: 12),
              Text(
                row[last].text,
                style: moneyStyle(t.titleSmall, color: toneColor(context, row[last].tone)),
              ),
            ],
          ),
          if (middle.isNotEmpty) ...[
            const SizedBox(height: 4),
            Wrap(
              spacing: 14,
              runSpacing: 2,
              children: [
                for (final i in middle)
                  Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(text: '${columns[i].label} ', style: t.bodySmall),
                        TextSpan(
                          text: row[i].text,
                          style: moneyStyle(t.bodySmall, weight: FontWeight.w600, color: toneColor(context, row[i].tone)),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// The period a report covers, chosen from [kinds] and stepped back and forth.
class ReportPeriodBar extends StatelessWidget {
  final Period period;
  final List<PeriodKind> kinds;
  final ValueChanged<Period> onChanged;

  const ReportPeriodBar({super.key, required this.period, required this.kinds, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final now = DateTime.now();
    final b = period.bounds;
    final atEnd = b != null && !b.$2.isBefore(DateTime(now.year, now.month, now.day + 1));
    return Wrap(
      spacing: 12,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (kinds.length > 1)
          SegmentedButton<PeriodKind>(
            showSelectedIcon: false,
            segments: [
              for (final k in kinds)
                ButtonSegment(value: k, label: Text(k == PeriodKind.all ? 'All time' : k.label)),
            ],
            selected: {period.kind},
            onSelectionChanged: (s) => onChanged(Period(kind: s.first, anchor: now)),
          ),
        if (period.canStep)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                tooltip: 'Earlier',
                icon: const Icon(Icons.chevron_left_rounded),
                onPressed: () => onChanged(period.step(-1)),
              ),
              Text(period.label, style: t.titleSmall),
              IconButton(
                tooltip: 'Later',
                icon: const Icon(Icons.chevron_right_rounded),
                onPressed: atEnd ? null : () => onChanged(period.step(1)),
              ),
            ],
          ),
      ],
    );
  }
}
