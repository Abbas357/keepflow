import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/utils/formatters.dart';
import '../../state/group_controller.dart';
import '../../state/ledger_controller.dart';
import '../reports/type_report.dart';

Widget groupReport(String name) => _Provide(name == 'group-spending' ? const _Spending() : const _Balances());

class _Provide extends StatelessWidget {
  final Widget child;

  const _Provide(this.child);

  @override
  Widget build(BuildContext context) {
    final id = context.select<LedgerController, String?>((l) => l.current?.id);
    return ChangeNotifierProvider(
      key: ValueKey(id),
      create: (_) => GroupController(context.read<LedgerController>())..load(),
      child: child,
    );
  }
}

String _account(BuildContext context) => context.select<LedgerController, String>((l) => l.current?.name ?? '');

String _money(int cents) => Fmt.money(fromCents(cents));

String _capital(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

class _Balances extends StatelessWidget {
  const _Balances();

  @override
  Widget build(BuildContext context) {
    final c = context.watch<GroupController>();
    const title = 'Balances';
    if (c.loading) return const ReportView(title: title, doc: null);
    final book = c.book;
    final me = book.me;
    final toMake = book.suggestions.length;
    String name(String id) => book.person(id)?.label ?? 'Someone';
    final rows = [
      for (final p in book.people)
        if (book.balanceOf(p.id) case final b when b.paid != 0 || b.share != 0 || !b.settled || !p.left) b,
    ];
    int sum(int Function(PersonBalance) f) => rows.fold(0, (s, b) => s + f(b));
    return ReportView(
      title: title,
      doc: ReportDoc(
        title: title,
        account: _account(context),
        period: 'As of ${Fmt.dayShort(DateTime.now())}',
        totals: [
          ReportTotal('Total spent', _money(book.spent)),
          me == null
              ? ReportTotal('People', '${book.members.length}')
              : ReportTotal('Your share', _money(book.balanceOf(me.id).share), ReportTone.bad),
          ReportTotal(
            'To settle up',
            toMake == 0 ? 'All even' : (toMake == 1 ? '1 payment' : '$toMake payments'),
            toMake == 0 ? ReportTone.good : ReportTone.plain,
          ),
        ],
        tables: [
          ReportTable(
            columns: const [
              ReportColumn('Person'),
              ReportColumn('Paid', number: true),
              ReportColumn('Share', number: true),
              ReportColumn('Settled', number: true),
              ReportColumn('Balance', number: true),
            ],
            rows: [
              for (final b in rows)
                [
                  ReportCell(b.who.label, b.who.left ? ReportTone.muted : ReportTone.plain),
                  ReportCell(_money(b.paid)),
                  ReportCell(_money(b.share)),
                  ReportCell(switch (b.sent - b.received) {
                    0 => '',
                    > 0 && final v => 'Sent ${_money(v)}',
                    final v => 'Got ${_money(-v)}',
                  }),
                  ReportCell(
                    _capital(balanceWords(b)),
                    b.cents > 0 ? ReportTone.good : (b.cents < 0 ? ReportTone.bad : ReportTone.muted),
                  ),
                ],
            ],
            total: [
              const ReportCell('Total'),
              ReportCell(_money(sum((b) => b.paid))),
              ReportCell(_money(sum((b) => b.share))),
              ReportCell.blank,
              ReportCell.blank,
            ],
            empty: 'No one in the group yet.',
          ),
          ReportTable(
            title: 'Who pays whom to settle',
            columns: const [ReportColumn('Pays'), ReportColumn('To'), ReportColumn('Amount', number: true)],
            rows: [
              for (final s in book.suggestions)
                [ReportCell(name(s.from)), ReportCell(name(s.to)), ReportCell(_money(s.cents))],
            ],
            empty: 'Everyone is settled up.',
          ),
        ],
      ),
    );
  }
}

class _Spending extends StatefulWidget {
  const _Spending();

  @override
  State<_Spending> createState() => _SpendingState();
}

class _SpendingState extends State<_Spending> {
  Period _period = Period(kind: PeriodKind.all, anchor: DateTime.now());

  @override
  Widget build(BuildContext context) {
    final c = context.watch<GroupController>();
    const title = 'Spending';
    if (c.loading) return const ReportView(title: title, doc: null);
    final book = c.book;
    final b = _period.bounds;
    final s = book.spending(from: b?.$1, to: b?.$2);
    final people = [
      for (final p in book.people)
        if ((s.paid[p.id] ?? 0) != 0 || (s.share[p.id] ?? 0) != 0) p,
    ]..sort((a, b) => (s.share[b.id] ?? 0).compareTo(s.share[a.id] ?? 0));
    String part(int cents) => s.spent == 0 ? '' : '${(cents * 100 / s.spent).round()}%';
    return ReportView(
      title: title,
      period: ReportPeriodBar(
        period: _period,
        kinds: const [PeriodKind.all, PeriodKind.monthly, PeriodKind.yearly],
        onChanged: (p) => setState(() => _period = p),
      ),
      doc: ReportDoc(
        title: title,
        account: _account(context),
        period: _period.label,
        totals: [
          ReportTotal('Spent', _money(s.spent)),
          ReportTotal('Expenses', '${s.count}'),
          ReportTotal('People', '${people.length}'),
        ],
        tables: [
          ReportTable(
            title: 'By person',
            columns: const [
              ReportColumn('Person'),
              ReportColumn('Paid', number: true),
              ReportColumn('Of the total', number: true),
              ReportColumn('Share', number: true),
            ],
            rows: [
              for (final p in people)
                [
                  ReportCell(p.label),
                  ReportCell(_money(s.paid[p.id] ?? 0)),
                  ReportCell(part(s.share[p.id] ?? 0)),
                  ReportCell(_money(s.share[p.id] ?? 0)),
                ],
            ],
            total: [const ReportCell('Total'), ReportCell(_money(s.spent)), ReportCell.blank, ReportCell(_money(s.spent))],
            empty: 'No expenses in this period.',
          ),
          ReportTable(
            title: 'By title',
            columns: const [
              ReportColumn('Title'),
              ReportColumn('Times', number: true),
              ReportColumn('Of the total', number: true),
              ReportColumn('Amount', number: true),
            ],
            rows: [
              for (final t in s.titles)
                [ReportCell(t.what), ReportCell('${t.count}'), ReportCell(part(t.cents)), ReportCell(_money(t.cents))],
            ],
            total: [const ReportCell('Total'), ReportCell('${s.count}'), ReportCell.blank, ReportCell(_money(s.spent))],
            empty: 'No expenses in this period.',
          ),
        ],
      ),
    );
  }
}
