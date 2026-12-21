import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/responsive.dart';
import '../../data/models/models.dart';
import '../../state/grocery_controller.dart';
import '../dues/due_widgets.dart' show dayMonth;
import '../shop/shop_widgets.dart' show moneyStyle;
import '../widgets/common.dart';
import 'grocery_forms.dart';
import 'grocery_widgets.dart';

Future<void> openItems(BuildContext context) {
  final g = context.read<GroceryController>();
  return Navigator.of(context).push(
    MaterialPageRoute(
      builder: (_) => ChangeNotifierProvider.value(value: g, child: const ItemsPage()),
    ),
  );
}

Future<void> openItemPage(BuildContext context, String itemId) {
  final g = context.read<GroceryController>();
  return Navigator.of(context).push(
    MaterialPageRoute(
      builder: (_) => ChangeNotifierProvider.value(
        value: g,
        child: ItemPage(itemId: itemId),
      ),
    ),
  );
}

/// The household list: what is usually bought, by category, with the latest price and how it moved.
class ItemsPage extends StatelessWidget {
  const ItemsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final g = context.watch<GroceryController>();
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final items = g.book.items;
    final groups = {
      for (final x in GroceryCategory.values)
        if (items.any((i) => i.category == x))
          x: [
            for (final i in items)
              if (i.category == x) i,
          ],
    };
    return Scaffold(
      appBar: AppBar(title: const Text('Household items')),
      floatingActionButton: g.canEdit
          ? FloatingActionButton.extended(onPressed: () => openItemForm(context), icon: const Icon(Icons.add_rounded), label: const Text('New item'))
          : null,
      body: items.isEmpty
          ? const EmptyState(
              icon: Icons.list_alt_rounded,
              title: 'No items yet',
              message: 'Add what your household usually buys in a month, with the usual quantity.',
            )
          : ListView(
              padding: EdgeInsets.fromLTRB(context.isPhone ? 12 : 24, 8, context.isPhone ? 12 : 24, 96).clearOfSystemBars(context),
              children: [
                MaxWidth(
                  maxWidth: 760,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text('Each new month starts from these quantities, at the latest price paid.', style: t.bodyMedium?.copyWith(color: c.muted)),
                      for (final MapEntry(key: cat, value: list) in groups.entries) ...[
                        CategoryHeading(cat, trailing: '${list.length}'),
                        Card(
                          margin: EdgeInsets.zero,
                          child: Column(
                            children: [
                              for (final (n, i) in list.indexed) ...[if (n > 0) Divider(height: 1, indent: 16, color: c.hairline), _ItemRow(item: i)],
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
    );
  }
}

class _ItemRow extends StatelessWidget {
  final GroceryItem item;

  const _ItemRow({required this.item});

  @override
  Widget build(BuildContext context) {
    final g = context.watch<GroceryController>();
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final change = g.book.changeSinceLastMonth(item);
    return ListTile(
      onTap: () => openItemPage(context, item.id),
      title: Text(item.name, style: t.bodyLarge?.copyWith(fontWeight: FontWeight.w600)),
      subtitle: Text(item.usual > 0 ? '${qtyText(item.usual)} ${item.unit.short} a month' : 'Only when needed', style: t.bodySmall?.copyWith(color: c.muted)),
      trailing: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Text(change.now > 0 ? '${Fmt.money(change.now)} / ${item.unit.short}' : 'No price', style: moneyStyle(t.bodyMedium)),
          PriceChange(change.percent),
        ],
      ),
    );
  }
}

/// An item's price over time, the change since last month, and the shop it was cheapest at.
class ItemPage extends StatelessWidget {
  final String itemId;

  const ItemPage({super.key, required this.itemId});

  @override
  Widget build(BuildContext context) {
    final g = context.watch<GroceryController>();
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final item = g.book.item(itemId);
    if (item == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const EmptyState(icon: Icons.remove_shopping_cart_outlined, title: 'Removed', message: 'This item is no longer on the household list.'),
      );
    }
    final history = g.book.history(item.id);
    final month = g.book.changeSinceLastMonth(item);
    final three = g.book.changeSince(item, 3);
    final cheapest = g.book.cheapestShop(item.id);
    final unit = item.unit.short;
    return Scaffold(
      appBar: AppBar(
        title: Text(item.name),
        actions: [
          if (g.canEdit)
            IconButton(
              tooltip: 'Change',
              onPressed: () => openItemForm(context, item: item),
              icon: const Icon(Icons.edit_outlined),
            ),
          const SizedBox(width: 4),
        ],
      ),
      body: PageBody(
        maxWidth: 720,
        children: [
          Card(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      CategoryIcon(item.category),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          '${item.category.label}  ·  ${item.usual > 0 ? '${qtyText(item.usual)} $unit a month' : 'only when needed'}',
                          style: t.bodyMedium?.copyWith(color: c.muted),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Text('Latest price', style: t.labelLarge?.copyWith(color: c.muted)),
                  const SizedBox(height: 4),
                  Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 10,
                    children: [
                      Text(month.now > 0 ? '${Fmt.money(month.now)} / $unit' : 'Not known yet', style: moneyStyle(t.headlineSmall, weight: FontWeight.w800)),
                      PriceChange(month.percent, style: t.labelLarge),
                    ],
                  ),
                  const SizedBox(height: 12),
                  _Since('Since last month', month.then, month.percent, unit),
                  _Since('Since three months ago', three.then, three.percent, unit),
                  if (cheapest != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Row(
                        children: [
                          Icon(Icons.storefront_outlined, size: 18, color: c.inText),
                          const SizedBox(width: 8),
                          Expanded(child: Text('Cheapest at ${cheapest.shop}: ${Fmt.money(cheapest.price)} / $unit', style: t.bodyMedium)),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          SectionCardLike(
            title: 'Price over time',
            child: history.length < 2
                ? Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Text(
                      history.isEmpty ? 'Nothing bought yet. Each purchase keeps its price.' : 'Bought once so far.',
                      style: t.bodyMedium?.copyWith(color: c.muted),
                    ),
                  )
                : SizedBox(
                    height: 160,
                    child: _PriceLine(history: history, color: c.outText, grid: c.hairline, text: c.muted),
                  ),
          ),
          const SizedBox(height: 16),
          if (history.isNotEmpty)
            SectionCardLike(
              title: 'Every purchase',
              child: Column(
                children: [
                  for (final p in history.reversed)
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text('${Fmt.money(p.price)} / $unit', style: moneyStyle(t.bodyMedium)),
                      subtitle: Text(
                        [Fmt.dayShort(p.on), '${qtyText(p.quantity)} $unit', if (p.shop.isNotEmpty) p.shop].join('  ·  '),
                        style: t.bodySmall?.copyWith(color: c.muted),
                      ),
                      trailing: Text(Fmt.money((p.quantity * p.price * 100).round() / 100), style: moneyStyle(t.bodyMedium)),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _Since extends StatelessWidget {
  final String label;
  final double? then;
  final double? percent;
  final String unit;

  const _Since(this.label, this.then, this.percent, this.unit);

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Expanded(
            child: Text(label, style: t.bodyMedium?.copyWith(color: c.muted)),
          ),
          Text(then == null ? 'no price then' : '${Fmt.money(then!)} / $unit', style: t.bodyMedium),
          const SizedBox(width: 10),
          SizedBox(
            width: 84,
            child: Align(alignment: Alignment.centerRight, child: PriceChange(percent)),
          ),
        ],
      ),
    );
  }
}

class SectionCardLike extends StatelessWidget {
  final String title;
  final Widget child;

  const SectionCardLike({super.key, required this.title, required this.child});

  @override
  Widget build(BuildContext context) => Card(
    margin: EdgeInsets.zero,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 10),
          child,
        ],
      ),
    ),
  );
}

class _PriceLine extends StatelessWidget {
  final List<GroceryPrice> history;
  final Color color;
  final Color grid;
  final Color text;

  const _PriceLine({required this.history, required this.color, required this.grid, required this.text});

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.labelSmall?.copyWith(color: text);
    final lo = history.map((p) => p.price).reduce((a, b) => a < b ? a : b);
    final hi = history.map((p) => p.price).reduce((a, b) => a > b ? a : b);
    return Column(
      children: [
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Column(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(Fmt.compact(hi), style: style),
                  Text(Fmt.compact(lo), style: style),
                ],
              ),
              const SizedBox(width: 8),
              Expanded(child: CustomPaint(painter: _LinePainter([for (final p in history) p.price], lo, hi, color, grid))),
            ],
          ),
        ),
        const SizedBox(height: 6),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Padding(
              padding: const EdgeInsets.only(left: 36),
              child: Text(dayMonth(history.first.on), style: style),
            ),
            Text(dayMonth(history.last.on), style: style),
          ],
        ),
      ],
    );
  }
}

class _LinePainter extends CustomPainter {
  final List<double> values;
  final double lo;
  final double hi;
  final Color color;
  final Color grid;

  _LinePainter(this.values, this.lo, this.hi, this.color, this.grid);

  @override
  void paint(Canvas canvas, Size size) {
    final g = Paint()
      ..color = grid
      ..strokeWidth = 1;
    canvas.drawLine(Offset(0, 6), Offset(size.width, 6), g);
    canvas.drawLine(Offset(0, size.height - 6), Offset(size.width, size.height - 6), g);
    final span = hi - lo;
    Offset at(int i) => Offset(
      values.length == 1 ? size.width / 2 : size.width * i / (values.length - 1),
      span <= 0 ? size.height / 2 : 6 + (size.height - 12) * (1 - (values[i] - lo) / span),
    );
    final path = Path()..moveTo(at(0).dx, at(0).dy);
    for (var i = 1; i < values.length; i++) {
      path.lineTo(at(i).dx, at(i).dy);
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4
        ..strokeJoin = StrokeJoin.round,
    );
    final dot = Paint()..color = color;
    for (var i = 0; i < values.length; i++) {
      canvas.drawCircle(at(i), 3.5, dot);
    }
  }

  @override
  bool shouldRepaint(_LinePainter old) => old.values != values || old.color != color;
}
