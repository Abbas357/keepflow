import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/days.dart';
import '../../core/utils/formatters.dart';
import '../../data/models/models.dart';
import '../../state/ledger_controller.dart';
import '../../state/shop_controller.dart';
import '../widgets/common.dart';
import 'products_view.dart';
import 'shop_widgets.dart';

enum _Period {
  today('Today'),
  week('This week'),
  month('This month'),
  lastMonth('Last month'),
  year('This year');

  final String label;
  const _Period(this.label);

  (DateTime, DateTime) get bounds {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final tomorrow = dayAfter(today, 1);
    return switch (this) {
      _Period.today => (today, tomorrow),
      _Period.week => (dayAfter(today, 1 - today.weekday), tomorrow),
      _Period.month => (DateTime(now.year, now.month), tomorrow),
      _Period.lastMonth => (DateTime(now.year, now.month - 1), DateTime(now.year, now.month)),
      _Period.year => (DateTime(now.year), tomorrow),
    };
  }
}

class OverviewView extends StatefulWidget {
  final PreferredSizeWidget tabs;
  final VoidCallback onLowStock;

  const OverviewView({super.key, required this.tabs, required this.onLowStock});

  @override
  State<OverviewView> createState() => _OverviewViewState();
}

typedef _Data = ({List<ShopSale> sales, ShopStats stats, Set<String> sold, Map<String, String> staff});

class _OverviewViewState extends State<OverviewView> {
  _Period _period = _Period.today;
  Future<_Data>? _data;
  int _loadedAt = -1;

  Future<_Data> _load(ShopController shop) async {
    final (from, to) = _period.bounds;
    final sales = await shop.sales(from: from, to: to);
    final sold = await shop.repo.soldSince(shop.accountId, dayAfter(DateTime.now(), -30));
    final me = shop.ledger.repo.actor.id;
    final staff = {
      for (final m in await shop.ledger.repo.members(shop.accountId))
        m.userId: m.userId == me
            ? 'You'
            : (m.displayName.isNotEmpty ? m.displayName : (m.email.isNotEmpty ? m.email : m.phone)),
      me: 'You',
    };
    return (sales: sales, stats: ShopStats.of(sales), sold: sold, staff: staff);
  }

  @override
  Widget build(BuildContext context) {
    final shop = context.watch<ShopController>();
    final revision = context.select<LedgerController, int>((l) => l.revision);
    if (_data == null || revision != _loadedAt) {
      _loadedAt = revision;
      _data = _load(shop);
    }
    return ShopScaffold(
      tabs: widget.tabs,
      body: FutureBuilder<_Data>(
        future: _data,
        builder: (context, snap) {
          final d = snap.data;
          return LayoutBuilder(
            builder: (context, box) {
              final cols = box.maxWidth >= 1100 ? 3 : (box.maxWidth >= 720 ? 2 : 1);
              final kpiCols = box.maxWidth >= 1100 ? 6 : (box.maxWidth >= 720 ? 3 : 2);
              return ListView(
                padding: const EdgeInsets.fromLTRB(14, 6, 14, 28).clearOfSystemBars(context),
                children: [
                  SizedBox(
                    height: 48,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      children: [
                        for (final p in _Period.values)
                          Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: ChoiceChip(
                              label: Text(p.label),
                              selected: _period == p,
                              showCheckmark: false,
                              visualDensity: VisualDensity.compact,
                              onSelected: (_) => setState(() {
                                _period = p;
                                _data = _load(shop);
                              }),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 6),
                  if (d == null)
                    const Padding(
                      padding: EdgeInsets.all(48),
                      child: Center(child: CircularProgressIndicator()),
                    )
                  else ...[
                    _Grid(columns: kpiCols, spacing: 10, children: _kpis(context, d.stats)),
                    const SizedBox(height: 14),
                    _Grid(
                      columns: cols,
                      spacing: 14,
                      children: [
                        _Trend(sales: d.sales, stats: d.stats, byDay: _period != _Period.today),
                        _Methods(stats: d.stats),
                        _Categories(stats: d.stats),
                        _Best(stats: d.stats),
                        _Reorder(onAll: widget.onLowStock),
                        _Stock(sold: d.sold),
                        if (shop.expiring().isNotEmpty) const _Expiring(),
                        _Owed(),
                        if (d.stats.byStaff.length > 1) _Staff(stats: d.stats, names: d.staff),
                      ],
                    ),
                  ],
                ],
              );
            },
          );
        },
      ),
    );
  }

  List<Widget> _kpis(BuildContext context, ShopStats s) {
    final c = context.cash;
    final margin = s.sales > 0 ? s.profit / s.sales * 100 : 0;
    return [
      Kpi(
        icon: Icons.trending_up_rounded,
        label: 'Sales',
        value: Fmt.money(s.sales),
        color: c.inText,
        note: _period.label,
      ),
      Kpi(
        icon: Icons.receipt_outlined,
        label: 'Number of sales',
        value: '${s.count}',
        note: 'Average ${Fmt.money(s.average)}',
      ),
      Kpi(
        icon: Icons.savings_outlined,
        label: 'Profit',
        value: Fmt.money(s.profit),
        color: s.profit >= 0 ? null : c.outText,
        note: 'Margin ${margin.toStringAsFixed(0)}%',
      ),
      Kpi(icon: Icons.sell_outlined, label: 'Discounts', value: Fmt.money(s.discounts)),
      Kpi(icon: Icons.assignment_return_outlined, label: 'Refunds', value: Fmt.money(s.refunds)),
      Kpi(
        icon: Icons.schedule_rounded,
        label: 'Sold on credit',
        value: Fmt.money(s.onCredit),
        color: s.onCredit > 0 ? warnColor(context) : null,
      ),
    ];
  }
}

class _Grid extends StatelessWidget {
  final int columns;
  final double spacing;
  final List<Widget> children;

  const _Grid({required this.columns, required this.spacing, required this.children});

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[];
    for (var i = 0; i < children.length; i += columns) {
      final row = children.sublist(i, (i + columns).clamp(0, children.length));
      rows.add(
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var j = 0; j < columns; j++) ...[
                if (j > 0) SizedBox(width: spacing),
                Expanded(child: j < row.length ? row[j] : const SizedBox.shrink()),
              ],
            ],
          ),
        ),
      );
      if (i + columns < children.length) rows.add(SizedBox(height: spacing));
    }
    return Column(children: rows);
  }
}

class _Card extends StatelessWidget {
  final String title;
  final Widget? trailing;
  final Widget child;

  const _Card({required this.title, required this.child, this.trailing});

  @override
  Widget build(BuildContext context) {
    final c = context.cash;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        border: Border.all(color: c.hairline),
        borderRadius: BorderRadius.circular(AppTheme.radius),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: Text(title, style: Theme.of(context).textTheme.titleSmall)),
              ?trailing,
            ],
          ),
          const SizedBox(height: 12),
          child,
        ],
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  final String text;

  const _Empty(this.text);

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 18),
    child: Text(
      text,
      textAlign: TextAlign.center,
      style: TextStyle(color: context.cash.muted),
    ),
  );
}

class _BarRow extends StatelessWidget {
  final Widget? leading;
  final String label;
  final String value;
  final double share;
  final Color color;

  const _BarRow({this.leading, required this.label, required this.value, required this.share, required this.color});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Column(
        children: [
          Row(
            children: [
              if (leading != null) ...[leading!, const SizedBox(width: 8)],
              Expanded(
                child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.bodyMedium),
              ),
              Text(value, style: moneyStyle(t.bodyMedium, weight: FontWeight.w600)),
            ],
          ),
          const SizedBox(height: 5),
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: LinearProgressIndicator(
              value: share.clamp(0, 1).toDouble(),
              minHeight: 6,
              color: color,
              backgroundColor: color.withValues(alpha: 0.12),
            ),
          ),
        ],
      ),
    );
  }
}

class _Trend extends StatelessWidget {
  final List<ShopSale> sales;
  final ShopStats stats;
  final bool byDay;

  const _Trend({required this.sales, required this.stats, required this.byDay});

  @override
  Widget build(BuildContext context) {
    final c = context.cash;
    final t = Theme.of(context).textTheme;
    final List<(String, double)> bars;
    if (byDay) {
      final days = <DateTime, double>{};
      for (final s in sales) {
        final d = DateTime(s.occurredAt.year, s.occurredAt.month, s.occurredAt.day);
        days[d] = (days[d] ?? 0) + s.total - s.refunded;
      }
      final keys = days.keys.toList()..sort();
      if (keys.isNotEmpty) {
        final all = <DateTime>[];
        for (var d = keys.first; !d.isAfter(keys.last); d = DateTime(d.year, d.month, d.day + 1)) {
          all.add(d);
        }
        bars = [for (final d in all.length > 31 ? all.sublist(all.length - 31) : all) ('${d.day}', days[d] ?? 0)];
      } else {
        bars = const [];
      }
    } else {
      final hours = [
        for (var h = 0; h < 24; h++)
          if (stats.byHour.length == 24 && stats.byHour[h] > 0) h,
      ];
      bars = hours.isEmpty ? const [] : [for (var h = hours.first; h <= hours.last; h++) ('$h', stats.byHour[h])];
    }
    final top = bars.fold(0.0, (m, b) => b.$2 > m ? b.$2 : m);
    final busiest = bars.isEmpty ? null : bars.reduce((a, b) => b.$2 > a.$2 ? b : a);
    return _Card(
      title: byDay ? 'Sales by day' : 'Sales by hour',
      trailing: busiest == null || top == 0
          ? null
          : Text(
              byDay ? 'Best: day ${busiest.$1}' : 'Busiest: ${busiest.$1}:00',
              style: t.bodySmall?.copyWith(color: c.muted),
            ),
      child: bars.isEmpty || top == 0
          ? const _Empty('No sales in this period.')
          : SizedBox(
              height: 150,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  for (final (label, v) in bars)
                    Expanded(
                      child: Tooltip(
                        message: '${byDay ? 'Day $label' : '$label:00'}: ${Fmt.money(v)}',
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            Container(
                              height: v <= 0 ? 2 : 4 + (v / top) * 110,
                              margin: const EdgeInsets.symmetric(horizontal: 2),
                              decoration: BoxDecoration(
                                color: v == top ? c.inButton : c.inButton.withValues(alpha: 0.45),
                                borderRadius: const BorderRadius.vertical(top: Radius.circular(3)),
                              ),
                            ),
                            const SizedBox(height: 4),
                            SizedBox(
                              height: 14,
                              child: bars.length <= 16 || int.tryParse(label)! % 3 == 0
                                  ? FittedBox(
                                      child: Text(label, style: t.labelSmall?.copyWith(color: c.muted)),
                                    )
                                  : null,
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
    );
  }
}

class _Methods extends StatelessWidget {
  final ShopStats stats;

  const _Methods({required this.stats});

  @override
  Widget build(BuildContext context) {
    final c = context.cash;
    final rows = [
      for (final m in PayMethod.values)
        if ((stats.byMethod[m] ?? 0) > 0) (payIcon(m), m.label, stats.byMethod[m]!),
      if (stats.onCredit > 0) (payIcon(null), 'On credit', stats.onCredit),
    ];
    final all = rows.fold(0.0, (s, r) => s + r.$3);
    return _Card(
      title: 'How customers paid',
      child: rows.isEmpty
          ? const _Empty('No sales in this period.')
          : Column(
              children: [
                for (final (icon, label, v) in rows)
                  _BarRow(
                    leading: Icon(icon, size: 18, color: c.muted),
                    label: label,
                    value: Fmt.money(v),
                    share: all == 0 ? 0 : v / all,
                    color: label == 'On credit' ? warnColor(context) : c.inButton,
                  ),
              ],
            ),
    );
  }
}

class _Categories extends StatelessWidget {
  final ShopStats stats;

  const _Categories({required this.stats});

  @override
  Widget build(BuildContext context) {
    final shop = context.watch<ShopController>();
    final rows = stats.byCategory.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    final all = rows.fold(0.0, (s, r) => s + r.value);
    return _Card(
      title: 'Sales by category',
      child: rows.isEmpty
          ? const _Empty('No sales in this period.')
          : Column(
              children: [
                for (final r in rows.take(8))
                  () {
                    final cat = shop.category(r.key);
                    return _BarRow(
                      leading: CircleAvatar(radius: 5, backgroundColor: tint(context, cat?.color)),
                      label: cat?.name ?? 'No category',
                      value: Fmt.money(r.value),
                      share: all == 0 ? 0 : r.value / all,
                      color: tint(context, cat?.color),
                    );
                  }(),
              ],
            ),
    );
  }
}

class _Best extends StatelessWidget {
  final ShopStats stats;

  const _Best({required this.stats});

  @override
  Widget build(BuildContext context) {
    final shop = context.watch<ShopController>();
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    return _Card(
      title: 'Best sellers',
      child: stats.best.isEmpty
          ? const _Empty('No sales in this period.')
          : Column(
              children: [
                for (final (i, b) in stats.best.take(8).indexed)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 22,
                          child: Text('${i + 1}', style: moneyStyle(t.labelLarge, color: c.muted)),
                        ),
                        ProductThumb(
                          product: b.productId == null ? null : shop.product(b.productId!),
                          name: b.name,
                          color: shop.category(shop.product(b.productId ?? '')?.categoryId)?.color,
                          size: 30,
                          radius: 8,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(b.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.bodyMedium),
                        ),
                        Text('${qtyText(b.quantity)} ${b.unit.short}', style: t.bodySmall?.copyWith(color: c.muted)),
                        const SizedBox(width: 12),
                        SizedBox(
                          width: 92,
                          child: Text(
                            Fmt.money(b.revenue),
                            textAlign: TextAlign.right,
                            style: moneyStyle(t.bodyMedium, weight: FontWeight.w600),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
    );
  }
}

class _Reorder extends StatelessWidget {
  final VoidCallback onAll;

  const _Reorder({required this.onAll});

  @override
  Widget build(BuildContext context) {
    final shop = context.watch<ShopController>();
    final t = Theme.of(context).textTheme;
    final list = shop.reorder;
    return _Card(
      title: 'Low on stock',
      trailing: list.isEmpty ? null : TextButton(onPressed: onAll, child: Text('All ${list.length}')),
      child: list.isEmpty
          ? const _Empty('Everything is above its minimum.')
          : Column(
              children: [
                for (final p in list.take(7))
                  InkWell(
                    onTap: () => openProductDetail(context, p),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 5),
                      child: Row(
                        children: [
                          ProductThumb(
                            product: p,
                            name: p.name,
                            color: shop.category(p.categoryId)?.color,
                            size: 30,
                            radius: 8,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.bodyMedium),
                          ),
                          StockPill(stock: shop.stockOf(p.id), unit: p.unit, level: shop.levelOf(p), dense: true),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
    );
  }
}

class _Stock extends StatelessWidget {
  final Set<String> sold;

  const _Stock({required this.sold});

  @override
  Widget build(BuildContext context) {
    final shop = context.watch<ShopController>();
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final v = shop.stockValue;
    final dead = [
      for (final p in shop.products)
        if (shop.stockOf(p.id) > 0 && !sold.contains(p.id)) p,
    ]..sort((a, b) => (shop.stockOf(b.id) * b.cost).compareTo(shop.stockOf(a.id) * a.cost));
    final deadValue = dead.fold(0.0, (s, p) => s + shop.stockOf(p.id) * p.cost);
    Widget line(String a, String b, {Color? color}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(child: Text(a, style: t.bodyMedium)),
          Text(
            b,
            style: moneyStyle(t.bodyMedium, color: color, weight: FontWeight.w600),
          ),
        ],
      ),
    );
    return _Card(
      title: 'Stock on hand',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          line('Worth at cost', Fmt.money(v.cost)),
          line('Worth at selling price', Fmt.money(v.value)),
          line('Profit in it', Fmt.money(v.value - v.cost), color: c.inText),
          const Divider(height: 20),
          line('Not sold in 30 days', '${dead.length} products', color: dead.isEmpty ? null : warnColor(context)),
          if (dead.isNotEmpty) ...[
            Text(
              '${Fmt.money(deadValue)} at cost: ${dead.take(4).map((p) => p.name).join(', ')}${dead.length > 4 ? ' and more' : ''}',
              style: t.bodySmall?.copyWith(color: c.muted),
            ),
          ],
        ],
      ),
    );
  }
}

class _Expiring extends StatelessWidget {
  const _Expiring();

  @override
  Widget build(BuildContext context) {
    final shop = context.watch<ShopController>();
    final t = Theme.of(context).textTheme;
    final list = shop.expiring();
    return _Card(
      title: 'Expiring soon',
      child: Column(
        children: [
          for (final e in list.take(7))
            () {
              final p = shop.product(e.productId)!;
              return InkWell(
                onTap: () => openProductDetail(context, p),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 5),
                  child: Row(
                    children: [
                      Icon(Icons.event_busy_outlined, size: 18, color: expiryColor(context, e.expiry)),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          '${p.name}, ${stockText(e.quantity, p.unit)}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: t.bodyMedium,
                        ),
                      ),
                      Text(expiryText(e.expiry), style: t.bodySmall?.copyWith(color: expiryColor(context, e.expiry))),
                    ],
                  ),
                ),
              );
            }(),
        ],
      ),
    );
  }
}

class _Owed extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final shop = context.watch<ShopController>();
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final owe = [
      for (final p in shop.credit.people)
        if (p.theyOwe) p,
    ];
    return _Card(
      title: 'Credit',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: Text('Customers owe you', style: t.bodyMedium)),
              Text(Fmt.money(shop.credit.toGet), style: moneyStyle(t.bodyMedium, color: c.inText)),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(child: Text('You owe suppliers', style: t.bodyMedium)),
              Text(Fmt.money(shop.credit.toGive), style: moneyStyle(t.bodyMedium, color: c.outText)),
            ],
          ),
          if (owe.isNotEmpty) ...[
            const Divider(height: 20),
            for (final p in owe.take(4))
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(p.person.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.bodySmall),
                    ),
                    Text(Fmt.money(p.balance), style: moneyStyle(t.bodySmall, weight: FontWeight.w600)),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class _Staff extends StatelessWidget {
  final ShopStats stats;
  final Map<String, String> names;

  const _Staff({required this.stats, required this.names});

  @override
  Widget build(BuildContext context) {
    final c = context.cash;
    final rows = stats.byStaff.entries.toList()..sort((a, b) => b.value.$2.compareTo(a.value.$2));
    final all = rows.fold(0.0, (s, r) => s + r.value.$2);
    return _Card(
      title: 'Sales by person',
      child: Column(
        children: [
          for (final r in rows)
            _BarRow(
              label: '${names[r.key] ?? 'Someone else'}  ·  ${r.value.$1} ${r.value.$1 == 1 ? 'sale' : 'sales'}',
              value: Fmt.money(r.value.$2),
              share: all == 0 ? 0 : r.value.$2 / all,
              color: c.inButton,
            ),
        ],
      ),
    );
  }
}

Future<void> openTillDialog(BuildContext context) async {
  final shop = shopOf(context);
  final till = shop.till;
  final amount = TextEditingController();
  final note = TextEditingController();
  final expected = till == null ? null : await shop.expectedCash();
  final past = await shop.shifts();
  if (!context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) {
        final t = Theme.of(ctx).textTheme;
        final c = ctx.cash;
        final counted = readAmount(amount.text);
        final diff = counted == null || expected == null ? null : counted - expected;
        Widget line(String a, String b, {Color? color}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(
            children: [
              Expanded(child: Text(a, style: t.bodyMedium)),
              Text(
                b,
                style: moneyStyle(t.bodyMedium, color: color, weight: FontWeight.w600),
              ),
            ],
          ),
        );
        final closed = [
          for (final s in past)
            if (!s.isOpen) s,
        ];
        return AlertDialog(
          title: Text(till == null ? 'Open the till' : 'Close the till'),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (till == null) ...[
                    Text('Count the cash in the drawer before the first sale.', style: t.bodyMedium),
                    const SizedBox(height: 14),
                    AmountField(
                      controller: amount,
                      label: 'Cash in the drawer',
                      autofocus: true,
                      onChanged: (_) => setState(() {}),
                    ),
                  ] else ...[
                    line('Opened', Fmt.stamp(till.openedAt)),
                    line('Cash at the start', Fmt.money(till.opening)),
                    line('Cash expected now', Fmt.money(expected ?? 0)),
                    Text(
                      'The start, plus cash sales and other cash lines since, less cash paid out.',
                      style: t.bodySmall?.copyWith(color: c.muted),
                    ),
                    const SizedBox(height: 14),
                    AmountField(
                      controller: amount,
                      label: 'Cash counted',
                      autofocus: true,
                      onChanged: (_) => setState(() {}),
                    ),
                    if (diff != null) ...[
                      const SizedBox(height: 8),
                      line(
                        diff.abs() < 0.005 ? 'Matches' : (diff > 0 ? 'More than expected' : 'Short'),
                        Fmt.money(diff.abs()),
                        color: diff.abs() < 0.005 ? c.inText : (diff > 0 ? c.inText : c.outText),
                      ),
                    ],
                    const SizedBox(height: 10),
                    TextField(
                      controller: note,
                      decoration: const InputDecoration(labelText: 'Note (optional)'),
                    ),
                  ],
                  if (closed.isNotEmpty) ...[
                    const SizedBox(height: 18),
                    Text('Last closes', style: t.labelLarge),
                    const SizedBox(height: 4),
                    for (final s in closed.take(5))
                      () {
                        final d = s.difference ?? 0;
                        return line(
                          '${Fmt.dayShort(s.closedAt!)}, ${Fmt.time(s.closedAt!)}',
                          d.abs() < 0.005 ? 'Matched' : '${d > 0 ? 'Over' : 'Short'} ${Fmt.money(d.abs())}',
                          color: d.abs() < 0.005 ? c.muted : (d > 0 ? c.inText : c.outText),
                        );
                      }(),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            FilledButton(
              onPressed: counted == null || counted < 0
                  ? null
                  : () async {
                      Navigator.pop(ctx);
                      if (till == null) {
                        await shop.openTill(counted);
                      } else {
                        await shop.closeTill(counted, note: note.text);
                      }
                    },
              child: Text(till == null ? 'Open' : 'Close the till'),
            ),
          ],
        );
      },
    ),
  );
}
