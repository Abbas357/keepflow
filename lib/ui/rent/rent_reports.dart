import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/utils/formatters.dart';
import '../../state/ledger_controller.dart';
import '../../state/rent_controller.dart';
import '../dues/collection_report.dart';
import '../reports/type_report.dart';

Widget rentReport(String name) => _Provide(switch (name) {
  'rent-arrears' => const _Arrears(),
  'rent-units' => const _Units(),
  _ => const _Collection(),
});

class _Provide extends StatelessWidget {
  final Widget child;

  const _Provide(this.child);

  @override
  Widget build(BuildContext context) {
    final id = context.select<LedgerController, String?>((l) => l.current?.id);
    return ChangeNotifierProvider(
      key: ValueKey(id),
      create: (_) => RentController(context.read<LedgerController>())..load(),
      child: child,
    );
  }
}

String _account(BuildContext context) => context.select<LedgerController, String>((l) => l.current?.name ?? '');

class _Collection extends StatelessWidget {
  const _Collection();

  @override
  Widget build(BuildContext context) {
    final c = context.watch<RentController>();
    if (c.loading) return const ReportView(title: 'Collection', doc: null);
    final book = c.book;
    final starts = [for (final t in book.tenancies) t.plan.firstMonth]..sort();
    return CollectionReport(
      account: _account(context),
      first: starts.firstOrNull,
      arrears: book.arrears,
      of: (m) {
        final v = book.monthTotals(m);
        return (expected: v.expected, collected: v.collected, outstanding: v.outstanding);
      },
    );
  }
}

class _Arrears extends StatelessWidget {
  const _Arrears();

  @override
  Widget build(BuildContext context) {
    final c = context.watch<RentController>();
    const title = 'Arrears';
    if (c.loading) return const ReportView(title: title, doc: null);
    final book = c.book;
    final owing = [for (final t in book.payers) if (t.owing) t];
    final owed = owing.fold(0.0, (s, t) => s + t.dues.owed);
    return ReportView(
      title: title,
      doc: ReportDoc(
        title: title,
        account: _account(context),
        period: 'As of ${Fmt.dayShort(book.today)}',
        totals: [
          ReportTotal('Owed in all', Fmt.money(owed), owed >= 0.005 ? ReportTone.bad : ReportTone.plain),
          ReportTotal('From before this month', Fmt.money(book.arrears), book.arrears >= 0.005 ? ReportTone.bad : ReportTone.plain),
          ReportTotal('Tenants owing', '${owing.length}'),
        ],
        tables: [
          ReportTable(
            columns: const [
              ReportColumn('Tenant'),
              ReportColumn('Unit'),
              ReportColumn('For'),
              ReportColumn('Due'),
              ReportColumn('Late'),
              ReportColumn('Owed', number: true),
            ],
            rows: [
              for (final t in owing)
                [
                  ReportCell(t.name, t.left ? ReportTone.muted : ReportTone.plain),
                  ReportCell([book.unitOf(t.id)?.unit.name ?? '', if (t.left) 'left'].where((s) => s.isNotEmpty).join(', ')),
                  ReportCell(monthsText([for (final m in t.dues.unpaid) m.month])),
                  ReportCell(t.dues.unpaid.isEmpty ? '' : Fmt.dayShort(t.dues.unpaid.first.dueOn)),
                  ReportCell(t.dues.lateDays > 0 ? dueIn(-t.dues.lateDays) : 'Not late', t.dues.lateDays > 0 ? ReportTone.bad : ReportTone.muted),
                  ReportCell(Fmt.money(t.dues.owed), ReportTone.bad),
                ],
            ],
            total: [
              const ReportCell('Total'),
              ReportCell.blank,
              ReportCell.blank,
              ReportCell.blank,
              ReportCell.blank,
              ReportCell(Fmt.money(owed), ReportTone.bad),
            ],
            empty: 'No tenant owes rent.',
          ),
        ],
      ),
    );
  }
}

class _Units extends StatelessWidget {
  const _Units();

  @override
  Widget build(BuildContext context) {
    final c = context.watch<RentController>();
    const title = 'Units';
    if (c.loading) return const ReportView(title: title, doc: null);
    final book = c.book;
    final let = [for (final u in book.units) if (!u.empty) u];
    final rent = let.fold(0.0, (s, u) => s + u.tenant!.rentNow);
    return ReportView(
      title: title,
      doc: ReportDoc(
        title: title,
        account: _account(context),
        period: 'As of ${Fmt.dayShort(book.today)}',
        totals: [
          ReportTotal('Units', '${book.units.length}'),
          ReportTotal('Let', '${let.length}', ReportTone.good),
          ReportTotal('Empty', '${book.units.length - let.length}', book.units.length > let.length ? ReportTone.warn : ReportTone.plain),
          ReportTotal('Rent a month', Fmt.money(rent)),
        ],
        tables: [
          ReportTable(
            columns: const [
              ReportColumn('Unit'),
              ReportColumn('Tenant'),
              ReportColumn('Since'),
              ReportColumn('Status'),
              ReportColumn('Rent', number: true),
            ],
            rows: [
              for (final u in book.units)
                if (u.tenant case final t?)
                  [
                    ReportCell(u.unit.name),
                    ReportCell(t.name),
                    ReportCell(Fmt.dayShort(t.tenancy.startOn)),
                    ReportCell(
                      t.leaving ? 'Leaving ${Fmt.dayShort(t.tenancy.endOn!)}' : t.dues.statusLabel,
                      t.dues.lateDays > 0 ? ReportTone.bad : (t.leaving ? ReportTone.warn : ReportTone.plain),
                    ),
                    ReportCell(Fmt.money(t.rentNow)),
                  ]
                else
                  [
                    ReportCell(u.unit.name),
                    const ReportCell('Empty', ReportTone.warn),
                    ReportCell.blank,
                    ReportCell.blank,
                    ReportCell.blank,
                  ],
            ],
            total: [
              const ReportCell('Total'),
              ReportCell('${let.length} let'),
              ReportCell.blank,
              ReportCell.blank,
              ReportCell(Fmt.money(rent)),
            ],
            empty: 'No units yet. Add a unit to start.',
          ),
        ],
      ),
    );
  }
}
