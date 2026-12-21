import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/utils/formatters.dart';
import '../../state/committee_controller.dart';
import '../../state/ledger_controller.dart';
import '../reports/type_report.dart';

Widget committeeReport(String name) => _Provide(name == 'committee-payments' ? const _Payments() : const _Rounds());

class _Provide extends StatelessWidget {
  final Widget child;

  const _Provide(this.child);

  @override
  Widget build(BuildContext context) {
    final id = context.select<LedgerController, String?>((l) => l.current?.id);
    return ChangeNotifierProvider(
      key: ValueKey(id),
      create: (_) => CommitteeController(context.read<LedgerController>())..load(),
      child: child,
    );
  }
}

String _account(BuildContext context) => context.select<LedgerController, String>((l) => l.current?.name ?? '');

List<ReportTotal> _totals(CommitteeBook book) => [
  ReportTotal('Pot each round', Fmt.money(book.pot)),
  ReportTotal('Collected', Fmt.money(book.collected), ReportTone.good),
  ReportTotal('Paid out', Fmt.money(book.paidOut)),
  ReportTotal('Rounds paid out', '${book.roundsDone} of ${book.roundCount}'),
];

class _Rounds extends StatelessWidget {
  const _Rounds();

  @override
  Widget build(BuildContext context) {
    final c = context.watch<CommitteeController>();
    const title = 'Rounds';
    if (c.loading) return const ReportView(title: title, doc: null);
    final book = c.book;
    String takerOf(CommitteeRound r) {
      final share = r.payout == null ? r.taker : book.share(r.payout!.shareId);
      final m = share == null ? null : book.memberOf(share);
      if (m == null) return r.paidOut ? 'Someone removed' : 'Not drawn yet';
      return r.paidOut ? m.person.name : '${m.person.name}, to take';
    }

    return ReportView(
      title: title,
      doc: ReportDoc(
        title: title,
        account: _account(context),
        period: book.setUp ? 'As of ${Fmt.dayShort(DateTime.now())}' : '',
        totals: _totals(book),
        tables: [
          ReportTable(
            columns: const [
              ReportColumn('Round'),
              ReportColumn('Collect on'),
              ReportColumn('Collected', number: true),
              ReportColumn('Taken by'),
              ReportColumn('Paid on'),
              ReportColumn('Paid out', number: true),
            ],
            rows: [
              for (final r in book.rounds)
                [
                  ReportCell(roundTitle(r), r.state == RoundState.current ? ReportTone.good : ReportTone.plain),
                  ReportCell(Fmt.dayShort(r.day)),
                  ReportCell(
                    Fmt.money(r.collected),
                    r.allPaid ? ReportTone.good : (book.today.isAfter(r.day) ? ReportTone.bad : ReportTone.plain),
                  ),
                  ReportCell(takerOf(r), r.paidOut ? ReportTone.plain : ReportTone.muted),
                  ReportCell(r.payout == null ? '' : Fmt.dayShort(r.payout!.occurredAt)),
                  ReportCell(r.payout == null ? '' : Fmt.money(r.payout!.amount)),
                ],
            ],
            total: [
              const ReportCell('Total'),
              ReportCell.blank,
              ReportCell(Fmt.money(book.collected), ReportTone.good),
              ReportCell.blank,
              ReportCell.blank,
              ReportCell(Fmt.money(book.paidOut)),
            ],
            empty: 'The committee is not set up yet.',
          ),
        ],
      ),
    );
  }
}

class _Payments extends StatelessWidget {
  const _Payments();

  @override
  Widget build(BuildContext context) {
    final c = context.watch<CommitteeController>();
    const title = 'Payments';
    if (c.loading) return const ReportView(title: title, doc: null);
    final book = c.book;
    final behind = [for (final m in book.members) if (book.lateBy(m) >= 0.005) m];
    ReportCell state(CommitteeMember m, CommitteeRound r) {
      final s = book.stateIn(m, r.number);
      if (s == PayState.paid) return const ReportCell('Paid', ReportTone.good);
      if (!book.today.isAfter(r.day) && s == PayState.unpaid) return ReportCell.blank;
      final late = book.lateIn(m, r.number);
      return ReportCell(
        s == PayState.part ? 'Part' : 'Not paid',
        late ? ReportTone.bad : (s == PayState.part ? ReportTone.warn : ReportTone.muted),
      );
    }

    return ReportView(
      title: title,
      doc: ReportDoc(
        title: title,
        account: _account(context),
        period: book.setUp ? 'As of ${Fmt.dayShort(DateTime.now())}' : '',
        totals: [
          ReportTotal('Collected', Fmt.money(book.collected), ReportTone.good),
          ReportTotal('Behind', Fmt.money(book.behind), book.behind >= 0.005 ? ReportTone.bad : ReportTone.plain),
          ReportTotal('Members behind', '${behind.length} of ${book.members.length}'),
          ReportTotal('Rounds paid out', '${book.roundsDone} of ${book.roundCount}'),
        ],
        tables: [
          // Twelve rounds to a table, so a long committee fits a computer and a page.
          for (var from = 0; from < book.rounds.length || from == 0; from += 12)
            _table(book, book.rounds.skip(from).take(12).toList(), last: from + 12 >= book.rounds.length, state: state),
        ],
      ),
    );
  }
}

ReportTable _table(
  CommitteeBook book,
  List<CommitteeRound> rounds, {
  required bool last,
  required ReportCell Function(CommitteeMember, CommitteeRound) state,
}) => ReportTable(
  title: rounds.length == book.rounds.length || rounds.isEmpty
      ? ''
      : 'Rounds ${rounds.first.number} to ${rounds.last.number}',
  columns: [
    const ReportColumn('Member'),
    for (final r in rounds) ReportColumn('R${r.number}'),
    if (last) ...const [ReportColumn('Paid', number: true), ReportColumn('Behind', number: true)],
  ],
  rows: [
    for (final m in book.members)
      [
        ReportCell(m.shares.length == 1 ? m.person.name : '${m.person.name} (${m.shares.length} shares)'),
        for (final r in rounds) state(m, r),
        if (last) ...[
          ReportCell(Fmt.money(book.totalPaid(m))),
          book.lateBy(m) >= 0.005
              ? ReportCell(Fmt.money(book.lateBy(m)), ReportTone.bad)
              : const ReportCell('Up to date', ReportTone.good),
        ],
      ],
  ],
  total: last
      ? [
          const ReportCell('Total'),
          for (final _ in rounds) ReportCell.blank,
          ReportCell(Fmt.money(book.collected)),
          ReportCell(Fmt.money(book.behind), book.behind >= 0.005 ? ReportTone.bad : ReportTone.plain),
        ]
      : null,
  empty: 'No members yet.',
);
