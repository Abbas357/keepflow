import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/utils/formatters.dart';
import '../../state/debts.dart';
import '../../state/ledger_controller.dart';
import '../reports/type_report.dart';

Widget debtReport(String name) => switch (name) {
  'debt-due-dates' => const _DueDates(),
  _ => const _Balances(),
};

String _money(double v) => v.abs() < 0.005 ? '' : Fmt.money(v);

/// Above zero they owe me.
ReportCell _owed(double v) {
  if (v >= 0.005) return ReportCell('To get ${Fmt.money(v)}', ReportTone.good);
  if (v <= -0.005) return ReportCell('To give ${Fmt.money(-v)}', ReportTone.bad);
  return const ReportCell('Settled', ReportTone.muted);
}

(DebtBook, String, bool) _read(LedgerController l) => (l.debts, l.current?.name ?? '', l.loading);

class _Balances extends StatelessWidget {
  const _Balances();

  @override
  Widget build(BuildContext context) {
    final (book, account, loading) = context.select<LedgerController, (DebtBook, String, bool)>(_read);
    const title = 'Balances';
    if (loading) return const ReportView(title: title, doc: null);
    final people = [...book.people]..sort((a, b) => a.person.name.toLowerCase().compareTo(b.person.name.toLowerCase()));
    double sum(double Function(PersonDebt) f) => people.fold(0.0, (s, p) => s + f(p));
    return ReportView(
      title: title,
      doc: ReportDoc(
        title: title,
        account: account,
        period: 'As of ${Fmt.dayShort(DateTime.now())}',
        totals: [
          ReportTotal('You will get', Fmt.money(book.toGet), ReportTone.good),
          ReportTotal('You will give', Fmt.money(book.toGive), ReportTone.bad),
          ReportTotal('Net', Fmt.money(book.net), book.net < 0 ? ReportTone.bad : ReportTone.plain),
          ReportTotal('People', '${people.length}'),
        ],
        tables: [
          ReportTable(
            columns: const [
              ReportColumn('Person'),
              ReportColumn('Given', number: true),
              ReportColumn('Taken', number: true),
              ReportColumn('Settled', number: true),
              ReportColumn('Balance', number: true),
            ],
            rows: [
              for (final p in people)
                [
                  ReportCell(p.person.name),
                  ReportCell(_money(p.given)),
                  ReportCell(_money(p.taken)),
                  ReportCell(_money(p.settled)),
                  _owed(p.balance),
                ],
            ],
            total: [
              const ReportCell('Total'),
              ReportCell(Fmt.money(sum((p) => p.given))),
              ReportCell(Fmt.money(sum((p) => p.taken))),
              ReportCell(Fmt.money(sum((p) => p.settled))),
              ReportCell('Net ${Fmt.money(book.net)}', book.net < 0 ? ReportTone.bad : ReportTone.plain),
            ],
            empty: 'No people yet. Give or take money to start.',
          ),
        ],
      ),
    );
  }
}

class _DueDates extends StatelessWidget {
  const _DueDates();

  @override
  Widget build(BuildContext context) {
    final (book, account, loading) = context.select<LedgerController, (DebtBook, String, bool)>(_read);
    const title = 'Due dates';
    if (loading) return const ReportView(title: title, doc: null);
    final now = DateTime.now();
    final lots = book.dueLots(now);
    double sum(DueWhen when, bool theyOwe) =>
        lots.fold(0.0, (s, d) => d.when == when && d.person.theyOwe == theyOwe ? s + d.lot.remaining : s);
    final overdueGet = sum(DueWhen.overdue, true), overdueGive = sum(DueWhen.overdue, false);
    return ReportView(
      title: title,
      doc: ReportDoc(
        title: title,
        account: account,
        period: 'As of ${Fmt.dayShort(now)}',
        totals: [
          ReportTotal('You will get', Fmt.money(book.toGet), ReportTone.good),
          ReportTotal('You will give', Fmt.money(book.toGive), ReportTone.bad),
          ReportTotal('Overdue to get', Fmt.money(overdueGet), overdueGet >= 0.005 ? ReportTone.bad : ReportTone.plain),
          ReportTotal('Overdue to give', Fmt.money(overdueGive), overdueGive >= 0.005 ? ReportTone.bad : ReportTone.plain),
        ],
        tables: [
          for (final when in DueWhen.values)
            ReportTable(
              title: when.label,
              columns: const [
                ReportColumn('Person'),
                ReportColumn('Due'),
                ReportColumn('When'),
                ReportColumn('Amount', number: true),
              ],
              rows: [
                for (final d in lots)
                  if (d.when == when)
                    [
                      ReportCell(d.person.person.name),
                      ReportCell(Fmt.dayShort(d.lot.dueOn!)),
                      ReportCell(
                        dueIn(daysBetween(now, d.lot.dueOn!)),
                        when == DueWhen.overdue ? ReportTone.bad : ReportTone.muted,
                      ),
                      _owed(d.person.theyOwe ? d.lot.remaining : -d.lot.remaining),
                    ],
              ],
              total: [
                const ReportCell('Total'),
                ReportCell.blank,
                ReportCell.blank,
                ReportCell(
                  [
                    if (sum(when, true) >= 0.005) 'Get ${Fmt.money(sum(when, true))}',
                    if (sum(when, false) >= 0.005) 'Give ${Fmt.money(sum(when, false))}',
                  ].join(', '),
                ),
              ],
              empty: switch (when) {
                DueWhen.overdue => 'Nothing is overdue.',
                DueWhen.thisWeek => 'Nothing is due in the next seven days.',
                DueWhen.later => 'Nothing is due later.',
              },
            ),
        ],
      ),
    );
  }
}
