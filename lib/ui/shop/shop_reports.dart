import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/utils/formatters.dart';
import '../../data/models/shop.dart';
import '../../state/debts.dart' show PersonDebt;
import '../../state/dues.dart';
import '../../state/ledger_controller.dart';
import '../../state/shop_controller.dart';
import '../reports/type_report.dart';
import '../widgets/common.dart';
import 'shop_home.dart';
import 'shop_widgets.dart';

Widget shopReport(String name) => _Provide(switch (name) {
  'shop-stock' => const _Stock(),
  'shop-dues' => const _Dues(),
  _ => const _Sales(),
});

class _Provide extends StatelessWidget {
  final Widget child;

  const _Provide(this.child);

  @override
  Widget build(BuildContext context) {
    final id = context.select<LedgerController, String?>((l) => l.current?.id);
    return ChangeNotifierProvider(
      key: ValueKey(id),
      create: (_) => ShopController(context.read<LedgerController>())..load(),
      child: child,
    );
  }
}

String _account(BuildContext context) => context.select<LedgerController, String>((l) => l.current?.name ?? '');

String _money(double v) => v.abs() < 0.005 ? '' : Fmt.money(v);

/// The shop's own tabs already show these; a report links to them.
Widget _tab(BuildContext context, ShopTab tab, String label) => OutlinedButton.icon(
  onPressed: () => openShopTab(context, context.read<ShopController>().accountId, tab),
  icon: Icon(tab.icon),
  label: Text(label),
);

class _Sales extends StatefulWidget {
  const _Sales();

  @override
  State<_Sales> createState() => _SalesState();
}

class _SalesState extends State<_Sales> {
  Period _period = Period(kind: PeriodKind.monthly, anchor: DateTime.now());
  (Period, int)? _asked;
  List<ShopSale>? _sales;
  bool _failed = false;

  void _load(ShopController shop, int revision) {
    final ask = (_period, revision);
    if (_asked == ask) return;
    _asked = ask;
    final b = _period.bounds!;
    shop.sales(from: b.$1, to: b.$2).then(
      (s) {
        if (mounted && _asked == ask) setState(() => _sales = s);
      },
      onError: (Object _) {
        if (mounted && _asked == ask) setState(() => _failed = true);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final shop = context.watch<ShopController>();
    final revision = context.select<LedgerController, int>((l) => l.revision);
    const title = 'Sales';
    if (!shop.loading) _load(shop, revision);
    final sales = _sales;
    final bar = ReportPeriodBar(
      period: _period,
      kinds: const [PeriodKind.monthly, PeriodKind.yearly],
      onChanged: (p) => setState(() {
        _period = p;
        _sales = null;
        _failed = false;
      }),
    );
    if (_failed) {
      return Scaffold(
        appBar: AppBar(title: const Text(title)),
        body: EmptyState(
          icon: Icons.error_outline_rounded,
          title: 'The sales could not be read',
          message: 'Something went wrong reading this period from the device.',
          action: FilledButton(
            onPressed: () => setState(() {
              _failed = false;
              _asked = null;
            }),
            child: const Text('Try again'),
          ),
        ),
      );
    }
    if (shop.loading || sales == null) return ReportView(title: title, doc: null, period: bar);
    final months = _period.kind == PeriodKind.yearly;
    final rows = statsBy(sales, months: months);
    final all = ShopStats.of(sales);
    final costed = all.uncosted < 0.005;
    return ReportView(
      title: title,
      period: bar,
      links: [_tab(context, ShopTab.overview, 'Overview'), _tab(context, ShopTab.sales, 'Every receipt')],
      doc: ReportDoc(
        title: title,
        account: _account(context),
        period: _period.label,
        totals: [
          ReportTotal('Sales', Fmt.money(all.sales), ReportTone.good),
          ReportTotal('Profit', Fmt.money(all.profit), all.profit < 0 ? ReportTone.bad : ReportTone.plain),
          ReportTotal('Discounts', Fmt.money(all.discounts)),
          costed
              ? ReportTotal('Receipts', '${all.count}')
              : ReportTotal('Sold with no cost price', Fmt.money(all.uncosted), ReportTone.warn),
        ],
        tables: [
          ReportTable(
            columns: [
              ReportColumn(months ? 'Month' : 'Day'),
              const ReportColumn('Receipts', number: true),
              const ReportColumn('Discounts', number: true),
              const ReportColumn('Returned', number: true),
              const ReportColumn('Profit', number: true),
              const ReportColumn('Sales', number: true),
            ],
            rows: [
              for (final MapEntry(key: at, value: s) in rows.entries.toList().reversed)
                [
                  ReportCell(months ? Fmt.month(at) : Fmt.dayShort(at)),
                  ReportCell('${s.count}'),
                  ReportCell(_money(s.discounts)),
                  ReportCell(_money(s.refunds), ReportTone.bad),
                  ReportCell(
                    Fmt.money(s.profit),
                    s.uncosted >= 0.005 ? ReportTone.warn : (s.profit < 0 ? ReportTone.bad : ReportTone.plain),
                  ),
                  ReportCell(Fmt.money(s.sales), ReportTone.good),
                ],
            ],
            total: [
              const ReportCell('Total'),
              ReportCell('${all.count}'),
              ReportCell(Fmt.money(all.discounts)),
              ReportCell(_money(all.refunds), ReportTone.bad),
              ReportCell(Fmt.money(all.profit), costed ? ReportTone.plain : ReportTone.warn),
              ReportCell(Fmt.money(all.sales), ReportTone.good),
            ],
            empty: 'No sales in ${_period.label}.',
          ),
          if (!costed)
            const ReportTable(
              columns: [ReportColumn('Note')],
              rows: [
                [
                  ReportCell(
                    'Some items sold have no cost price, so all of their price counts as profit. '
                    'Profit marked in amber includes them. Add a cost price to a product to count it.',
                    ReportTone.muted,
                  ),
                ],
              ],
            ),
        ],
      ),
    );
  }
}

class _Stock extends StatelessWidget {
  const _Stock();

  @override
  Widget build(BuildContext context) {
    final shop = context.watch<ShopController>();
    const title = 'Stock';
    if (shop.loading) return const ReportView(title: title, doc: null);
    final value = shop.stockValue;
    final reorder = shop.reorder;
    final out = reorder.where((p) => shop.levelOf(p) == StockLevel.out).length;
    final products = [...shop.products]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    String qty(ShopProduct p, double q) => '${qtyText(q)} ${p.unit.short}'.trim();
    return ReportView(
      title: title,
      links: [_tab(context, ShopTab.products, 'Products')],
      doc: ReportDoc(
        title: title,
        account: _account(context),
        period: 'As of ${Fmt.dayShort(DateTime.now())}',
        totals: [
          ReportTotal('Stock at cost', Fmt.money(value.cost)),
          ReportTotal('At sale price', Fmt.money(value.value), ReportTone.good),
          ReportTotal('Low', '${reorder.length - out}', reorder.length > out ? ReportTone.warn : ReportTone.plain),
          ReportTotal('Out', '$out', out > 0 ? ReportTone.bad : ReportTone.plain),
        ],
        tables: [
          ReportTable(
            title: 'Low or out',
            columns: const [
              ReportColumn('Product'),
              ReportColumn('Minimum', number: true),
              ReportColumn('In stock', number: true),
            ],
            rows: [
              for (final p in reorder)
                [
                  ReportCell(p.name),
                  ReportCell(qty(p, p.minStock)),
                  ReportCell(
                    shop.levelOf(p) == StockLevel.out ? 'Out' : qty(p, shop.stockOf(p.id)),
                    shop.levelOf(p) == StockLevel.out ? ReportTone.bad : ReportTone.warn,
                  ),
                ],
            ],
            empty: 'Nothing is low or out.',
          ),
          ReportTable(
            title: 'Value of the stock',
            columns: const [
              ReportColumn('Product'),
              ReportColumn('In stock', number: true),
              ReportColumn('At cost', number: true),
              ReportColumn('At sale price', number: true),
            ],
            rows: [
              for (final p in products)
                if (shop.stockOf(p.id) > 0)
                  [
                    ReportCell(p.name),
                    ReportCell(qty(p, shop.stockOf(p.id))),
                    ReportCell(p.cost < 0.005 ? 'No cost' : Fmt.money(shop.stockOf(p.id) * p.cost), p.cost < 0.005 ? ReportTone.muted : ReportTone.plain),
                    ReportCell(Fmt.money(shop.stockOf(p.id) * p.price), ReportTone.good),
                  ],
            ],
            total: [
              const ReportCell('Total'),
              ReportCell.blank,
              ReportCell(Fmt.money(value.cost)),
              ReportCell(Fmt.money(value.value), ReportTone.good),
            ],
            empty: 'No stock. Add products and buy stock to start.',
          ),
        ],
      ),
    );
  }
}

class _Dues extends StatelessWidget {
  const _Dues();

  @override
  Widget build(BuildContext context) {
    final shop = context.watch<ShopController>();
    const title = 'Customer dues';
    if (shop.loading) return const ReportView(title: title, doc: null);
    final book = shop.credit;
    final now = DateTime.now();
    DateTime since(PersonDebt p) => p.open.firstOrNull?.entry.occurredAt ?? p.entries.last.occurredAt;
    final customers = [for (final p in book.people) if (p.theyOwe) p]..sort((a, b) => since(a).compareTo(since(b)));
    final suppliers = [for (final p in book.people) if (p.iOwe) p];
    ReportCell due(DateTime? d) {
      if (d == null) return const ReportCell('No date', ReportTone.muted);
      return ReportCell(Fmt.dayShort(d), d.isBefore(dayOf(now)) ? ReportTone.bad : ReportTone.plain);
    }

    return ReportView(
      title: title,
      links: [_tab(context, ShopTab.customers, 'Customers')],
      doc: ReportDoc(
        title: title,
        account: _account(context),
        period: 'As of ${Fmt.dayShort(now)}',
        totals: [
          ReportTotal('Customers owe you', Fmt.money(book.toGet), ReportTone.good),
          ReportTotal('Customers owing', '${customers.length}'),
          ReportTotal('You owe suppliers', Fmt.money(book.toGive), book.toGive >= 0.005 ? ReportTone.bad : ReportTone.plain),
        ],
        tables: [
          ReportTable(
            title: 'Customers',
            columns: const [
              ReportColumn('Customer'),
              ReportColumn('Since'),
              ReportColumn('Next due'),
              ReportColumn('Owes', number: true),
            ],
            rows: [
              for (final p in customers)
                [
                  ReportCell(p.person.name),
                  ReportCell(Fmt.dayShort(since(p))),
                  due(p.nextDue),
                  ReportCell(Fmt.money(p.balance), ReportTone.good),
                ],
            ],
            total: [
              const ReportCell('Total'),
              ReportCell.blank,
              ReportCell.blank,
              ReportCell(Fmt.money(book.toGet), ReportTone.good),
            ],
            empty: 'No customer owes the shop.',
          ),
          if (suppliers.isNotEmpty)
            ReportTable(
              title: 'Suppliers you owe',
              columns: const [ReportColumn('Supplier'), ReportColumn('Since'), ReportColumn('You owe', number: true)],
              rows: [
                for (final p in suppliers)
                  [
                    ReportCell(p.person.name),
                    ReportCell(Fmt.dayShort(since(p))),
                    ReportCell(Fmt.money(-p.balance), ReportTone.bad),
                  ],
              ],
              total: [const ReportCell('Total'), ReportCell.blank, ReportCell(Fmt.money(book.toGive), ReportTone.bad)],
            ),
        ],
      ),
    );
  }
}
