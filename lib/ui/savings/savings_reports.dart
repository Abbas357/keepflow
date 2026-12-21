import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/utils/formatters.dart';
import '../../state/ledger_controller.dart';
import '../../state/savings_controller.dart';
import '../reports/charts.dart';
import '../reports/type_report.dart';

Widget savingsReport(String name) => _Provide(name == 'savings-by-month' ? const _ByMonth() : const _Progress());

class _Provide extends StatelessWidget {
  final Widget child;

  const _Provide(this.child);

  @override
  Widget build(BuildContext context) {
    final id = context.select<LedgerController, String?>((l) => l.current?.id);
    return ChangeNotifierProvider(
      key: ValueKey(id),
      create: (_) => SavingsController(context.read<LedgerController>())..load(),
      child: child,
    );
  }
}

String _account(BuildContext context) => context.select<LedgerController, String>((l) => l.current?.name ?? '');

class _Progress extends StatelessWidget {
  const _Progress();

  String _pace(GoalProgress g) {
    if (g.goal.finished) return 'Finished';
    if (g.reached) return 'Reached';
    final per = g.perMonthShown;
    if (per != null) return '${Fmt.money(per)} a month';
    return g.goal.targetOn == null ? 'No date' : 'Date passed';
  }

  String _by(GoalProgress g) {
    if (g.goal.targetOn != null) return Fmt.dayShort(g.goal.targetOn!);
    if (g.eta != null) return 'About ${Fmt.dayShort(g.eta!)}';
    return '';
  }

  @override
  Widget build(BuildContext context) {
    final c = context.watch<SavingsController>();
    const title = 'Progress';
    if (c.loading) return const ReportView(title: title, doc: null);
    final book = c.book;
    return ReportView(
      title: title,
      doc: ReportDoc(
        title: title,
        account: _account(context),
        period: 'As of ${Fmt.dayShort(DateTime.now())}',
        totals: [
          ReportTotal('Total saved', Fmt.money(book.saved)),
          ReportTotal('Still to save', Fmt.money(book.left)),
          ReportTotal('Open goals', '${book.open.length}'),
          ReportTotal('Reached', '${book.goals.where((g) => g.reached).length} of ${book.goals.length}', ReportTone.good),
        ],
        tables: [
          ReportTable(
            columns: const [
              ReportColumn('Goal'),
              ReportColumn('Target', number: true),
              ReportColumn('Saved', number: true),
              ReportColumn('Left', number: true),
              ReportColumn('Pace needed'),
              ReportColumn('Reach by'),
              ReportColumn('Done', number: true),
            ],
            rows: [
              for (final g in book.goals)
                [
                  ReportCell(g.goal.name, g.goal.finished ? ReportTone.muted : ReportTone.plain),
                  ReportCell(Fmt.money(g.target)),
                  ReportCell(Fmt.money(g.saved)),
                  ReportCell(g.goal.finished ? '' : Fmt.money(g.left)),
                  ReportCell(_pace(g), g.status == GoalStatus.behind && !g.goal.finished ? ReportTone.bad : ReportTone.plain),
                  ReportCell(_by(g)),
                  ReportCell('${g.percent}%', g.reached ? ReportTone.good : ReportTone.plain),
                ],
            ],
            total: [
              const ReportCell('Total'),
              ReportCell.blank,
              ReportCell(Fmt.money(book.saved)),
              ReportCell(Fmt.money(book.left)),
              ReportCell.blank,
              ReportCell.blank,
              ReportCell.blank,
            ],
            empty: 'No goals yet.',
          ),
        ],
      ),
    );
  }
}

class _ByMonth extends StatefulWidget {
  const _ByMonth();

  @override
  State<_ByMonth> createState() => _ByMonthState();
}

class _ByMonthState extends State<_ByMonth> {
  Period _period = Period(kind: PeriodKind.yearly, anchor: DateTime.now());

  @override
  Widget build(BuildContext context) {
    final c = context.watch<SavingsController>();
    const title = 'Saved by month';
    if (c.loading) return const ReportView(title: title, doc: null);
    final now = DateTime.now();
    final all = c.book.byMonth(now);
    final b = _period.bounds;
    final months = b == null
        ? all
        : [
            for (var m = b.$1; m.isBefore(b.$2); m = DateTime(m.year, m.month + 1))
              all.where((x) => x.month == m).firstOrNull ?? SavedMonth(m),
          ];
    final added = months.fold(0.0, (s, m) => s + m.added);
    final withdrawn = months.fold(0.0, (s, m) => s + m.withdrawn);
    final who = <String, double>{};
    for (final m in months) {
      for (final MapEntry(key: id, value: v) in m.byWho.entries) {
        who[id] = (who[id] ?? 0) + v;
      }
    }
    final byPerson = ReportTable(
      title: 'By person',
      columns: const [ReportColumn('Person'), ReportColumn('Saved', number: true)],
      rows: [
        for (final MapEntry(key: id, value: v) in who.entries)
          [ReportCell(c.nameOf(id)), ReportCell(Fmt.money(v, signed: true), v < 0 ? ReportTone.bad : ReportTone.plain)],
      ],
      empty: 'Nothing saved in this period.',
    );
    final net = added - withdrawn;
    final doc = ReportDoc(
      title: title,
      account: _account(context),
      period: _period.label,
      totals: [
        ReportTotal('Added', Fmt.money(added), ReportTone.good),
        ReportTotal('Withdrawn', Fmt.money(withdrawn), withdrawn >= 0.005 ? ReportTone.bad : ReportTone.plain),
        ReportTotal(
          _period.kind == PeriodKind.all ? 'Saved, all time' : 'Saved in ${_period.label}',
          Fmt.money(net, signed: true),
        ),
        ReportTotal('Total saved', Fmt.money(c.book.saved)),
      ],
      tables: [
        ReportTable(
          columns: const [
            ReportColumn('Month'),
            ReportColumn('Added', number: true),
            ReportColumn('Withdrawn', number: true),
            ReportColumn('Saved', number: true),
          ],
          rows: [
            for (final m in months)
              [
                ReportCell(Fmt.month(m.month)),
                ReportCell(m.added < 0.005 ? '' : Fmt.money(m.added), ReportTone.good),
                ReportCell(m.withdrawn < 0.005 ? '' : Fmt.money(m.withdrawn), ReportTone.bad),
                ReportCell(Fmt.money(m.net, signed: true)),
              ],
          ],
          total: [
            const ReportCell('Total'),
            ReportCell(Fmt.money(added), ReportTone.good),
            ReportCell(Fmt.money(withdrawn), ReportTone.bad),
            ReportCell(Fmt.money(net, signed: true)),
          ],
          empty: 'Nothing saved yet.',
        ),
        if (c.shared) byPerson,
      ],
    );
    return ReportView(
      title: title,
      doc: doc,
      period: ReportPeriodBar(
        period: _period,
        kinds: const [PeriodKind.yearly, PeriodKind.all],
        onChanged: (p) => setState(() => _period = p),
      ),
      chart: NetBarChart(
        bars: [for (final m in months) (Fmt.monthShort(m.month), m.net)],
        upLabel: 'Saved',
        downLabel: 'Taken out',
      ),
      below: c.shared ? ReportTableView(byPerson) : null,
    );
  }
}
