import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/responsive.dart';
import '../../data/models/models.dart';
import '../../services/scan_feedback.dart';
import '../../state/shop_controller.dart';
import '../widgets/common.dart';
import 'charge_dialog.dart';
import 'customers_view.dart';
import 'overview_view.dart';
import 'products_view.dart';
import 'sales_view.dart';
import 'scanner.dart';
import 'shop_widgets.dart';

class SellView extends StatefulWidget {
  final PreferredSizeWidget tabs;
  final VoidCallback onLowStock;

  const SellView({super.key, required this.tabs, required this.onLowStock});

  @override
  State<SellView> createState() => _SellViewState();
}

class _SellViewState extends State<SellView> {
  static const _beside = 900.0;

  final _search = TextEditingController();
  final _searchFocus = FocusNode();
  String? _category;

  @override
  void dispose() {
    _search.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  static bool get _typing =>
      FocusManager.instance.primaryFocus?.context?.findAncestorStateOfType<EditableTextState>() != null;

  Future<String?> _scanned(String code) async {
    final shop = shopOf(context);
    if (!shop.canEdit) {
      toast(context, 'You can only view this shop.');
      return null;
    }
    final result = await shop.scan(code);
    if (!mounted) return null;
    if (result.unknown) {
      ScanFeedback.unknown();
      final create = await confirm(
        context,
        title: 'New barcode',
        message: 'No product has the code ${result.code}. Add it as a new product?',
        confirmLabel: 'Add product',
        destructive: false,
      );
      if (create && mounted) {
        final p = await openProductForm(context, barcode: result.code);
        if (p != null && mounted) {
          if (shop.instantSale) {
            await shop.scan(p.barcode);
          } else {
            shop.addToTicket(p);
          }
        }
      }
      return null;
    }
    ScanFeedback.found();
    final p = result.product!;
    if (result.sale != null) {
      if (mounted) toast(context, 'Sold ${p.name} for ${Fmt.money(result.sale!.total)}');
      return 'Sold ${p.name}: ${Fmt.money(result.sale!.total)}';
    }
    final q = shop.ticket.line(p.id)?.quantity ?? 1;
    return '${p.name}  x${qtyText(q)}   ${Fmt.money(shop.ticket.total)} in all';
  }

  void _camera() => openCameraScanner(context, onCode: _scanned);

  Future<void> _tapProduct(ShopProduct p) async {
    final shop = shopOf(context);
    if (!shop.canEdit) {
      toast(context, 'You can only view this shop.');
      return;
    }
    if (p.unit.loose) {
      final q = await askLooseQuantity(context, p, shop.ticket.wholesale);
      if (q != null && q > 0) shop.addToTicket(p, quantity: q);
      return;
    }
    shop.addToTicket(p);
  }

  Future<void> _quick(ShopCategory? c) async {
    final shop = shopOf(context);
    if (!shop.canEdit) return;
    final amount = await askAmount(context, title: c == null ? 'Quick sale' : 'Quick sale: ${c.name}');
    if (amount != null && amount > 0) shop.addQuick(c, amount);
  }

  void _submitSearch(String text) {
    final shop = shopOf(context);
    final q = text.trim();
    if (q.isEmpty) return;
    if (shop.byBarcode(q) != null || RegExp(r'^\d{6,}$').hasMatch(q)) {
      unawaited(_scanned(q));
    } else {
      final hits = shop.search(q, categoryId: _category);
      if (hits.isEmpty) {
        toast(context, 'No product matches "$q".');
        return;
      }
      unawaited(_tapProduct(hits.first));
    }
    _search.clear();
    setState(() {});
    _searchFocus.requestFocus();
  }

  void _step(double by) {
    final shop = shopOf(context);
    final last = shop.ticket.lines.lastOrNull;
    if (last == null) return;
    shop.setQuantity(last.key, last.quantity + by);
  }

  /// Keys that type a character are left to a focused text field.
  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is KeyUpEvent) return KeyEventResult.ignored;
    final k = e.logicalKey;
    final ctrl = HardwareKeyboard.instance.isControlPressed || HardwareKeyboard.instance.isMetaPressed;
    final shop = shopOf(context);
    void Function()? act;
    if (k == LogicalKeyboardKey.f9 || (ctrl && (k == LogicalKeyboardKey.enter || k == LogicalKeyboardKey.numpadEnter))) {
      act = _charge;
    } else if (k == LogicalKeyboardKey.f2 || (ctrl && k == LogicalKeyboardKey.keyF)) {
      act = _searchFocus.requestFocus;
    } else if (k == LogicalKeyboardKey.f4) {
      act = shop.hold;
    } else if (k == LogicalKeyboardKey.escape) {
      act = () {
        _search.clear();
        setState(() {});
        FocusManager.instance.primaryFocus?.unfocus();
      };
    } else if (!_typing && !ctrl) {
      if (k == LogicalKeyboardKey.slash) {
        act = _searchFocus.requestFocus;
      } else if (k == LogicalKeyboardKey.equal || k == LogicalKeyboardKey.add || k == LogicalKeyboardKey.numpadAdd) {
        act = () => _step(1);
      } else if (k == LogicalKeyboardKey.minus || k == LogicalKeyboardKey.numpadSubtract) {
        act = () => _step(-1);
      } else if (k == LogicalKeyboardKey.delete) {
        act = () {
          final last = shop.ticket.lines.lastOrNull;
          if (last != null) shop.removeLine(last.key);
        };
      }
    }
    if (act == null) return KeyEventResult.ignored;
    if (e is KeyDownEvent) act();
    return KeyEventResult.handled;
  }

  void _charge() {
    final shop = shopOf(context);
    if (shop.ticket.isEmpty || !shop.canEdit) return;
    unawaited(openCharge(context));
  }

  @override
  Widget build(BuildContext context) {
    final shop = context.watch<ShopController>();
    final hits = shop.search(_search.text, categoryId: _category);

    final searchRow = _SearchRow(
      controller: _search,
      focusNode: _searchFocus,
      onChanged: () => setState(() {}),
      onSubmitted: _submitSearch,
      onCamera: _camera,
    );

    final body = shop.loading
        ? const Center(child: CircularProgressIndicator())
        : LayoutBuilder(
            builder: (context, box) {
              final grid = _ProductGrid(
                products: hits,
                category: shop.category(_category),
                searching: _search.text.trim().isNotEmpty,
                onTap: _tapProduct,
                onQuick: _quick,
              );
              if (box.maxWidth < _beside) {
                return Column(
                  children: [
                    Padding(padding: const EdgeInsets.fromLTRB(12, 10, 12, 4), child: searchRow),
                    _CategoryChips(selected: _category, onSelect: (c) => setState(() => _category = c)),
                    Expanded(child: grid),
                    _TicketBar(onCharge: _charge),
                  ],
                );
              }
              return Column(
                children: [
                  TodayStrip(onLowStock: widget.onLowStock),
                  Expanded(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SizedBox(
                          width: box.maxWidth >= 1200 ? 220 : 190,
                          child: _CategoryRail(selected: _category, onSelect: (c) => setState(() => _category = c)),
                        ),
                        VerticalDivider(width: 1, color: context.cash.hairline),
                        Expanded(
                          child: Column(
                            children: [
                              Padding(padding: const EdgeInsets.fromLTRB(16, 14, 16, 6), child: searchRow),
                              Expanded(child: grid),
                              const _KeyHints(),
                            ],
                          ),
                        ),
                        VerticalDivider(width: 1, color: context.cash.hairline),
                        SizedBox(
                          width: box.maxWidth >= 1250 ? 400 : 360,
                          child: TicketPanel(onCharge: _charge),
                        ),
                      ],
                    ),
                  ),
                ],
              );
            },
          );

    return Focus(
      onKeyEvent: _onKey,
      child: Focus(
        autofocus: true,
        child: ScanCatcher(
          onScan: _scanned,
          child: ShopScaffold(tabs: widget.tabs, actions: const [_SellMenu()], body: body),
        ),
      ),
    );
  }
}

class _SearchRow extends StatelessWidget {
  final TextEditingController controller;
  final FocusNode focusNode;
  final VoidCallback onChanged;
  final ValueChanged<String> onSubmitted;
  final VoidCallback onCamera;

  const _SearchRow({
    required this.controller,
    required this.focusNode,
    required this.onChanged,
    required this.onSubmitted,
    required this.onCamera,
  });

  @override
  Widget build(BuildContext context) {
    final shop = context.watch<ShopController>();
    final phone = context.isPhone;
    return Row(
      children: [
        Expanded(
          child: TextField(
            controller: controller,
            focusNode: focusNode,
            onChanged: (_) => onChanged(),
            onSubmitted: onSubmitted,
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              hintText: phone ? 'Name or barcode' : 'Search by name or barcode   ( / )',
              prefixIcon: const Icon(Icons.search_rounded),
              isDense: true,
              suffixIcon: controller.text.isEmpty
                  ? null
                  : IconButton(
                      tooltip: 'Clear',
                      icon: const Icon(Icons.close_rounded, size: 20),
                      onPressed: () {
                        controller.clear();
                        onChanged();
                      },
                    ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        IconButton.filledTonal(
          tooltip: 'Scan with the camera',
          onPressed: onCamera,
          style: IconButton.styleFrom(
            minimumSize: const Size(48, 48),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppTheme.radius)),
          ),
          icon: const Icon(Icons.qr_code_scanner_rounded),
        ),
        const SizedBox(width: 8),
        Tooltip(
          message: 'Instant sale: each scan is a sale at once, with no Charge step',
          waitDuration: const Duration(milliseconds: 500),
          child: FilterChip(
            avatar: Icon(Icons.bolt_rounded, size: 18, color: shop.instantSale ? Colors.white : null),
            label: Text(phone ? 'Instant' : 'Instant sale'),
            selected: shop.instantSale,
            showCheckmark: false,
            selectedColor: context.cash.inButton,
            labelStyle: TextStyle(color: shop.instantSale ? Colors.white : null, fontWeight: FontWeight.w600),
            onSelected: shop.canEdit ? shop.setInstantSale : null,
          ),
        ),
      ],
    );
  }
}

class _CategoryRail extends StatelessWidget {
  final String? selected;
  final ValueChanged<String?> onSelect;

  const _CategoryRail({required this.selected, required this.onSelect});

  @override
  Widget build(BuildContext context) {
    final shop = context.watch<ShopController>();
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;

    Widget row(String? id, String name, int count, {int? color}) {
      final on = selected == id;
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
        child: Material(
          color: on ? scheme.primary.withValues(alpha: 0.10) : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: () => onSelect(id),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
              child: Row(
                children: [
                  if (color == null)
                    Icon(Icons.apps_rounded, size: 16, color: on ? scheme.primary : context.cash.muted)
                  else
                    Container(
                      width: 12,
                      height: 12,
                      decoration: BoxDecoration(color: tint(context, color), shape: BoxShape.circle),
                    ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: t.bodyMedium?.copyWith(
                        fontWeight: on ? FontWeight.w700 : FontWeight.w500,
                        color: on ? scheme.primary : null,
                      ),
                    ),
                  ),
                  Text('$count', style: t.labelSmall?.copyWith(color: context.cash.muted)),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return ListView(
      padding: const EdgeInsets.symmetric(vertical: 12),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(22, 4, 16, 8),
          child: Text('CATEGORIES', style: t.labelSmall?.copyWith(letterSpacing: 1.1, color: context.cash.muted)),
        ),
        row(null, 'All products', shop.products.length),
        for (final c in shop.categories)
          row(c.id, c.name, shop.products.where((p) => p.categoryId == c.id).length, color: c.color),
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 8, 14, 0),
          child: Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: shop.canEdit ? () => manageCategories(context) : null,
              icon: const Icon(Icons.tune_rounded, size: 18),
              label: const Text('Categories'),
            ),
          ),
        ),
      ],
    );
  }
}

class _CategoryChips extends StatelessWidget {
  final String? selected;
  final ValueChanged<String?> onSelect;

  const _CategoryChips({required this.selected, required this.onSelect});

  @override
  Widget build(BuildContext context) {
    final shop = context.watch<ShopController>();
    if (shop.categories.isEmpty) return const SizedBox(height: 6);
    return SizedBox(
      height: 48,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        children: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: ChoiceChip(
              label: const Text('All'),
              selected: selected == null,
              showCheckmark: false,
              visualDensity: VisualDensity.compact,
              onSelected: (_) => onSelect(null),
            ),
          ),
          for (final c in shop.categories)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ChoiceChip(
                avatar: CircleAvatar(radius: 5, backgroundColor: tint(context, c.color)),
                label: Text(c.name),
                selected: selected == c.id,
                showCheckmark: false,
                visualDensity: VisualDensity.compact,
                onSelected: (_) => onSelect(selected == c.id ? null : c.id),
              ),
            ),
        ],
      ),
    );
  }
}

class _ProductGrid extends StatelessWidget {
  final List<ShopProduct> products;
  final ShopCategory? category;
  final bool searching;
  final ValueChanged<ShopProduct> onTap;
  final ValueChanged<ShopCategory?> onQuick;

  const _ProductGrid({
    required this.products,
    required this.category,
    required this.searching,
    required this.onTap,
    required this.onQuick,
  });

  @override
  Widget build(BuildContext context) {
    final shop = context.watch<ShopController>();
    final phone = context.isPhone;

    if (shop.products.isEmpty && !searching) {
      return EmptyState(
        icon: Icons.storefront_outlined,
        title: shop.categories.isEmpty ? 'Set up your shop' : 'Sell by category',
        message: shop.categories.isEmpty
            ? 'Add products with their price and barcode, or sell without a list: '
                  'use Quick sale and type the amount.'
            : 'Tap a category and type the amount, or add products to sell them by name or barcode.',
        action: shop.canEdit
            ? Wrap(
                spacing: 10,
                runSpacing: 10,
                alignment: WrapAlignment.center,
                children: [
                  FilledButton.icon(
                    onPressed: () => openProductForm(context),
                    icon: const Icon(Icons.add_rounded),
                    label: const Text('Add a product'),
                  ),
                  if (shop.categories.isEmpty)
                    OutlinedButton.icon(
                      onPressed: () => onQuick(null),
                      icon: const Icon(Icons.bolt_rounded),
                      label: const Text('Quick sale'),
                    )
                  else
                    for (final c in shop.categories.take(6)) _QuickChip(category: c, onTap: () => onQuick(c)),
                ],
              )
            : null,
      );
    }
    final quick = category != null && !searching;
    if (products.isEmpty && !quick) {
      return EmptyState(
        icon: Icons.search_off_rounded,
        title: 'Nothing here',
        message: searching ? 'No product has that name or barcode.' : 'No products in this category yet.',
      );
    }
    final count = products.length + (quick ? 1 : 0);
    return GridView.builder(
      padding: EdgeInsets.fromLTRB(phone ? 12 : 16, 8, phone ? 12 : 16, 16),
      gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: phone ? 136 : 172,
        mainAxisExtent: phone ? 142 : 152,
        crossAxisSpacing: 10,
        mainAxisSpacing: 10,
      ),
      itemCount: count,
      itemBuilder: (context, i) {
        if (quick && i == 0) return _QuickTile(category: category!, onTap: () => onQuick(category));
        final p = products[i - (quick ? 1 : 0)];
        return _ProductTile(product: p, onTap: () => onTap(p));
      },
    );
  }
}

class _QuickChip extends StatelessWidget {
  final ShopCategory category;
  final VoidCallback onTap;

  const _QuickChip({required this.category, required this.onTap});

  @override
  Widget build(BuildContext context) => ActionChip(
    avatar: CircleAvatar(radius: 6, backgroundColor: tint(context, category.color)),
    label: Text(category.name),
    onPressed: onTap,
  );
}

class _QuickTile extends StatelessWidget {
  final ShopCategory category;
  final VoidCallback onTap;

  const _QuickTile({required this.category, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = tint(context, category.color);
    final t = Theme.of(context).textTheme;
    return Material(
      color: c.withValues(alpha: 0.08),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: c.withValues(alpha: 0.45), width: 1.2),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(10)),
                child: const Icon(Icons.dialpad_rounded, color: Colors.white, size: 22),
              ),
              const Spacer(),
              Text(
                'Quick sale',
                style: t.titleSmall?.copyWith(fontWeight: FontWeight.w700, color: c),
              ),
              const SizedBox(height: 2),
              Text('Type an amount', style: t.bodySmall?.copyWith(color: context.cash.muted)),
            ],
          ),
        ),
      ),
    );
  }
}

class _ProductTile extends StatelessWidget {
  final ShopProduct product;
  final VoidCallback onTap;

  const _ProductTile({required this.product, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final shop = context.watch<ShopController>();
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final category = shop.category(product.categoryId);
    final inTicket = shop.ticket.line(product.id)?.quantity;
    final level = shop.levelOf(product);
    final price = product.priceFor(wholesale: shop.ticket.wholesale);
    final accent = tint(context, category?.color);

    return Material(
      color: scheme.surface,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: inTicket != null ? scheme.primary : context.cash.hairline,
          width: inTicket != null ? 1.6 : 1,
        ),
      ),
      child: InkWell(
        onTap: onTap,
        onLongPress: () => openProductDetail(context, product),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(height: 3, color: category == null ? Colors.transparent : accent),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(11, 9, 11, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        ProductThumb(product: product, name: product.name, color: category?.color, size: 38),
                        const Spacer(),
                        if (inTicket != null)
                          Container(
                            constraints: const BoxConstraints(minWidth: 26),
                            height: 26,
                            padding: const EdgeInsets.symmetric(horizontal: 7),
                            alignment: Alignment.center,
                            decoration: BoxDecoration(color: scheme.primary, borderRadius: BorderRadius.circular(13)),
                            child: Text(
                              qtyText(inTicket),
                              style: TextStyle(color: scheme.onPrimary, fontWeight: FontWeight.w800, fontSize: 12),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Expanded(
                      child: Text(
                        product.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: t.bodyMedium?.copyWith(fontWeight: FontWeight.w600, height: 1.25),
                      ),
                    ),
                    Row(
                      children: [
                        Expanded(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Text(
                              product.unit == ShopUnit.piece
                                  ? Fmt.money(price)
                                  : '${Fmt.money(price)}/${product.unit.short}',
                              style: moneyStyle(t.bodyMedium, weight: FontWeight.w800),
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        Flexible(
                          child: StockPill(
                            stock: shop.stockOf(product.id),
                            unit: product.unit,
                            level: level,
                            dense: true,
                          ),
                        ),
                      ],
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

class _KeyHints extends StatelessWidget {
  const _KeyHints();

  @override
  Widget build(BuildContext context) {
    final muted = context.cash.muted;
    final style = TextStyle(fontSize: 12, color: muted);
    Widget key(String k) => Container(
      margin: const EdgeInsets.only(right: 5),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        border: Border.all(color: context.cash.hairline),
        borderRadius: BorderRadius.circular(5),
      ),
      child: Text(k, style: style.copyWith(fontWeight: FontWeight.w600)),
    );
    Widget hint(String k, String what) => Padding(
      padding: const EdgeInsets.only(right: 16),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          key(k),
          Text(what, style: style),
        ],
      ),
    );
    return Container(
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: context.cash.hairline)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            hint('/', 'Search'),
            hint('Enter', 'Add'),
            hint('+ -', 'Quantity'),
            hint('Del', 'Remove'),
            hint('F4', 'Hold'),
            hint('F9', 'Charge'),
            Icon(Icons.barcode_reader, size: 15, color: muted),
            const SizedBox(width: 6),
            Text('A barcode scanner works anywhere on this screen', style: style),
          ],
        ),
      ),
    );
  }
}

class TodayStrip extends StatelessWidget {
  final VoidCallback onLowStock;

  const TodayStrip({super.key, required this.onLowStock});

  @override
  Widget build(BuildContext context) {
    final shop = context.watch<ShopController>();
    final s = shop.todayStats;
    final c = context.cash;
    final low = shop.reorder.length;
    final till = shop.till;
    return Container(
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        border: Border(bottom: BorderSide(color: c.hairline)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
      child: IntrinsicHeight(
        child: Row(
          children: [
            _StripTile(
              icon: Icons.trending_up_rounded,
              label: "Today's sales",
              value: Fmt.money(s.sales),
              color: c.inText,
            ),
            VerticalDivider(width: 1, color: c.hairline),
            _StripTile(icon: Icons.receipt_outlined, label: 'Sales', value: '${s.count}'),
            VerticalDivider(width: 1, color: c.hairline),
            _StripTile(icon: Icons.savings_outlined, label: 'Profit', value: Fmt.money(s.profit)),
            VerticalDivider(width: 1, color: c.hairline),
            _StripTile(icon: Icons.shopping_basket_outlined, label: 'Average sale', value: Fmt.money(s.average)),
            VerticalDivider(width: 1, color: c.hairline),
            _StripTile(
              icon: Icons.inventory_outlined,
              label: 'Low stock',
              value: low == 0 ? 'All good' : '$low to reorder',
              color: low == 0 ? null : warnColor(context),
              onTap: onLowStock,
            ),
            VerticalDivider(width: 1, color: c.hairline),
            _StripTile(
              icon: Icons.point_of_sale_outlined,
              label: 'Till',
              value: till == null ? 'Closed' : 'Open since ${Fmt.time(till.openedAt)}',
              color: till == null ? c.muted : null,
              onTap: shop.canEdit ? () => openTillDialog(context) : null,
            ),
          ],
        ),
      ),
    );
  }
}

class _StripTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  final Color? color;
  final VoidCallback? onTap;

  const _StripTile({required this.icon, required this.label, required this.value, this.color, this.onTap});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    return Expanded(
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
          child: Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: (color ?? scheme.primary).withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Icon(icon, size: 18, color: color ?? scheme.primary),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.labelSmall),
                    const SizedBox(height: 2),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        value,
                        style: moneyStyle(t.titleSmall, color: color, weight: FontWeight.w800),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class TicketPanel extends StatelessWidget {
  final VoidCallback onCharge;

  /// In the phone's sheet, which closes before Charge opens.
  final bool inSheet;

  const TicketPanel({super.key, required this.onCharge, this.inSheet = false});

  @override
  Widget build(BuildContext context) {
    final shop = context.watch<ShopController>();
    final ticket = shop.ticket;
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final scheme = Theme.of(context).colorScheme;
    final customer = shop.person(ticket.customerId);
    final owes = customer == null ? null : shop.credit.person(customer.id);
    final hasWholesale = shop.products.any((p) => p.wholesale > 0);

    return Material(
      color: scheme.surface,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 12, 8, 6),
            child: Row(
              children: [
                Text('Ticket', style: t.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
                const SizedBox(width: 8),
                if (!ticket.isEmpty)
                  Tag(
                    '${qtyText(ticket.itemCount)} ${ticket.itemCount == 1 ? 'item' : 'items'}',
                    color: scheme.primary,
                  ),
                const Spacer(),
                if (shop.held.isNotEmpty)
                  Badge(
                    label: Text('${shop.held.length}'),
                    offset: const Offset(-4, 4),
                    child: IconButton(
                      tooltip: 'Tickets on hold',
                      icon: const Icon(Icons.inventory_rounded),
                      onPressed: () => showHeldTickets(context),
                    ),
                  ),
                IconButton(
                  tooltip: 'Hold this ticket (F4)',
                  icon: const Icon(Icons.pause_circle_outline_rounded),
                  onPressed: ticket.isEmpty ? null : shop.hold,
                ),
                IconButton(
                  tooltip: 'Clear the ticket',
                  icon: const Icon(Icons.delete_sweep_outlined),
                  onPressed: ticket.isEmpty
                      ? null
                      : () async {
                          if (await confirm(
                            context,
                            title: 'Clear the ticket?',
                            message: 'Everything on it is taken off. Nothing is sold.',
                            confirmLabel: 'Clear',
                          )) {
                            shop.clearTicket();
                          }
                        },
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                InputChip(
                  avatar: Icon(customer == null ? Icons.person_add_alt_1_outlined : Icons.person_rounded, size: 18),
                  label: Text(
                    customer == null
                        ? 'Customer'
                        : (owes != null && owes.theyOwe
                              ? '${customer.name}  owes ${Fmt.money(owes.balance)}'
                              : customer.name),
                  ),
                  onPressed: shop.canEdit
                      ? () async {
                          final p = await pickPerson(context, title: 'Customer');
                          if (p != null) shop.setCustomer(p.id);
                        }
                      : null,
                  onDeleted: customer == null ? null : () => shop.setCustomer(null),
                ),
                if (hasWholesale)
                  FilterChip(
                    label: const Text('Wholesale'),
                    selected: ticket.wholesale,
                    onSelected: shop.canEdit ? shop.setWholesale : null,
                  ),
              ],
            ),
          ),
          Divider(height: 1, color: c.hairline),
          Expanded(
            child: ticket.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(28),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.shopping_cart_outlined, size: 40, color: c.muted.withValues(alpha: 0.6)),
                          const SizedBox(height: 10),
                          Text(
                            'Tap a product or scan a barcode',
                            style: t.bodyMedium?.copyWith(color: c.muted),
                            textAlign: TextAlign.center,
                          ),
                        ],
                      ),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    itemCount: ticket.lines.length,
                    separatorBuilder: (_, _) => Divider(height: 1, indent: 16, endIndent: 16, color: c.hairline),
                    itemBuilder: (context, i) => _TicketLineRow(line: ticket.lines[i]),
                  ),
          ),
          Divider(height: 1, color: c.hairline),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 10, 18, 0),
            child: Column(
              children: [
                _SumRow('Subtotal', Fmt.money(ticket.subtotal)),
                InkWell(
                  onTap: ticket.isEmpty || !shop.canEdit ? null : () => askDiscount(context),
                  borderRadius: BorderRadius.circular(6),
                  child: ticket.discountAmount > 0
                      ? _SumRow(
                          ticket.percent ? 'Discount (${qtyText(ticket.discount)}%)' : 'Discount',
                          '-${Fmt.money(ticket.discountAmount)}',
                          color: c.outText,
                        )
                      : Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Row(
                            children: [
                              Icon(Icons.sell_outlined, size: 16, color: ticket.isEmpty ? c.muted : scheme.primary),
                              const SizedBox(width: 6),
                              Text(
                                'Add a discount',
                                style: t.bodyMedium?.copyWith(
                                  color: ticket.isEmpty ? c.muted : scheme.primary,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                ),
                const SizedBox(height: 6),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text('Total', style: t.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                    const Spacer(),
                    Flexible(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          Fmt.money(ticket.total),
                          style: moneyStyle(t.headlineSmall, weight: FontWeight.w800),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
              child: shop.canEdit
                  ? ChargeButton(
                      total: ticket.total,
                      enabled: !ticket.isEmpty,
                      onTap: () {
                        if (inSheet) Navigator.of(context).pop();
                        onCharge();
                      },
                    )
                  : const ViewOnlyNote(),
            ),
          ),
        ],
      ),
    );
  }
}

class _SumRow extends StatelessWidget {
  final String label;
  final String value;
  final Color? color;

  const _SumRow(this.label, this.value, {this.color});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Text(label, style: t.bodyMedium?.copyWith(color: color ?? context.cash.muted)),
          const Spacer(),
          Text(
            value,
            style: moneyStyle(t.bodyMedium, color: color, weight: FontWeight.w600),
          ),
        ],
      ),
    );
  }
}

class _TicketLineRow extends StatelessWidget {
  final TicketLine line;

  const _TicketLineRow({required this.line});

  @override
  Widget build(BuildContext context) {
    final shop = context.watch<ShopController>();
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final scheme = Theme.of(context).colorScheme;
    final loose = line.unit.loose;

    Widget step(IconData icon, VoidCallback? onTap) => SizedBox(
      width: 30,
      height: 30,
      child: IconButton(padding: EdgeInsets.zero, iconSize: 18, onPressed: onTap, icon: Icon(icon)),
    );

    return InkWell(
      onTap: shop.canEdit ? () => editTicketLine(context, line) : null,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 9, 12, 9),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    line.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: t.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    loose
                        ? '${qtyText(line.quantity)} ${line.unit.short} at ${Fmt.money(line.price)}'
                        : '${Fmt.money(line.price)} each',
                    style: moneyStyle(t.bodySmall, color: c.muted, weight: FontWeight.w400),
                  ),
                ],
              ),
            ),
            if (!loose && shop.canEdit)
              Container(
                decoration: BoxDecoration(
                  border: Border.all(color: c.hairline),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    step(
                      line.quantity <= 1 ? Icons.delete_outline_rounded : Icons.remove_rounded,
                      () => shop.setQuantity(line.key, line.quantity - 1),
                    ),
                    ConstrainedBox(
                      constraints: const BoxConstraints(minWidth: 26),
                      child: Text(
                        qtyText(line.quantity),
                        textAlign: TextAlign.center,
                        style: moneyStyle(t.bodyMedium, color: scheme.onSurface, weight: FontWeight.w700),
                      ),
                    ),
                    step(Icons.add_rounded, () => shop.setQuantity(line.key, line.quantity + 1)),
                  ],
                ),
              ),
            const SizedBox(width: 10),
            SizedBox(
              width: 84,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerRight,
                child: Text(Fmt.money(line.total), style: moneyStyle(t.bodyMedium, weight: FontWeight.w700)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class ChargeButton extends StatelessWidget {
  final double total;
  final bool enabled;
  final VoidCallback onTap;
  final double height;
  final String label;

  final bool showTotal;

  const ChargeButton({
    super.key,
    required this.total,
    required this.enabled,
    required this.onTap,
    this.height = 56,
    this.label = 'Charge',
    this.showTotal = true,
  });

  @override
  Widget build(BuildContext context) {
    return FilledButton(
      onPressed: enabled ? onTap : null,
      style: FilledButton.styleFrom(
        backgroundColor: context.cash.inButton,
        foregroundColor: Colors.white,
        minimumSize: Size.fromHeight(height),
        padding: const EdgeInsets.symmetric(horizontal: 16),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppTheme.radius)),
        textStyle: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(Icons.point_of_sale_rounded, size: 22),
          const SizedBox(width: 10),
          Flexible(child: FittedBox(fit: BoxFit.scaleDown, child: Text(label))),
          if (showTotal) ...[
            const Spacer(),
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(Fmt.money(total), style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()])),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _TicketBar extends StatelessWidget {
  final VoidCallback onCharge;

  const _TicketBar({required this.onCharge});

  @override
  Widget build(BuildContext context) {
    final shop = context.watch<ShopController>();
    final ticket = shop.ticket;
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final scheme = Theme.of(context).colorScheme;
    final n = ticket.itemCount;
    return Material(
      color: scheme.surface,
      child: Container(
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: c.hairline)),
        ),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 10, 12, 10),
            child: Row(
              children: [
                Expanded(
                  child: InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: () => _openSheet(context, onCharge),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      child: Row(
                        children: [
                          Badge(
                            isLabelVisible: shop.held.isNotEmpty,
                            label: Text('${shop.held.length}'),
                            child: Icon(Icons.shopping_cart_outlined, color: ticket.isEmpty ? c.muted : scheme.primary),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  ticket.isEmpty ? 'No items yet' : '${qtyText(n)} ${n == 1 ? 'item' : 'items'}',
                                  style: t.labelMedium?.copyWith(color: c.muted),
                                ),
                                FittedBox(
                                  fit: BoxFit.scaleDown,
                                  alignment: Alignment.centerLeft,
                                  child: Text(
                                    Fmt.money(ticket.total),
                                    style: moneyStyle(t.titleLarge, weight: FontWeight.w800),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Icon(Icons.keyboard_arrow_up_rounded, color: c.muted),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  width: 150,
                  child: shop.canEdit
                      ? ChargeButton(
                          total: ticket.total,
                          enabled: !ticket.isEmpty,
                          onTap: onCharge,
                          height: 52,
                          showTotal: false,
                        )
                      : const ViewOnlyNote(),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  static void _openSheet(BuildContext context, VoidCallback onCharge) {
    final shop = shopOf(context);
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => ChangeNotifierProvider.value(
        value: shop,
        child: SizedBox(
          height: MediaQuery.sizeOf(context).height * 0.82,
          child: TicketPanel(onCharge: onCharge, inSheet: true),
        ),
      ),
    );
  }
}

class _SellMenu extends StatelessWidget {
  const _SellMenu();

  @override
  Widget build(BuildContext context) {
    final shop = context.watch<ShopController>();
    return PopupMenuButton<String>(
      tooltip: 'More',
      icon: const Icon(Icons.more_vert_rounded),
      position: PopupMenuPosition.under,
      onSelected: (v) {
        switch (v) {
          case 'quick':
            askAmount(context, title: 'Quick sale').then((a) {
              if (a != null && a > 0) shop.addQuick(null, a);
            });
          case 'held':
            showHeldTickets(context);
          case 'till':
            openTillDialog(context);
          case 'last':
            openLastSale(context);
          case 'details':
            editShopDetails(context);
        }
      },
      itemBuilder: (_) => [
        if (shop.canEdit) _item('quick', Icons.bolt_rounded, 'Quick sale (no product)'),
        _item('held', Icons.inventory_rounded, 'Tickets on hold (${shop.held.length})'),
        _item('last', Icons.receipt_rounded, 'Last receipt'),
        if (shop.canEdit)
          _item('till', Icons.point_of_sale_outlined, shop.till == null ? 'Open the till' : 'Close the till'),
        if (shop.canEdit) _item('details', Icons.storefront_outlined, 'Shop details for receipts'),
      ],
    );
  }

  static PopupMenuItem<String> _item(String v, IconData icon, String label) => PopupMenuItem(
    value: v,
    child: Row(children: [Icon(icon, size: 20), const SizedBox(width: 12), Text(label)]),
  );
}

Future<double?> askAmount(BuildContext context, {required String title, String label = 'Amount', double? initial}) {
  final ctrl = TextEditingController(text: initial == null ? '' : qtyText(initial));
  return showDialog<double>(
    context: context,
    builder: (ctx) {
      void done() {
        final v = readAmount(ctrl.text);
        if (v != null && v > 0) Navigator.pop(ctx, v);
      }

      return AlertDialog(
        title: Text(title),
        content: SizedBox(
          width: 340,
          child: AmountField(controller: ctrl, label: label, autofocus: true, onSubmitted: (_) => done()),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: done, child: const Text('Add')),
        ],
      );
    },
  );
}

Future<double?> askLooseQuantity(BuildContext context, ShopProduct p, bool wholesale, {double? initial}) {
  final price = p.priceFor(wholesale: wholesale);
  final qty = TextEditingController(text: initial == null ? '' : qtyText(initial));
  final amount = TextEditingController(text: initial == null ? '' : qtyText(initial * price));
  return showDialog<double>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) {
        void done() {
          final q = double.tryParse(qty.text.trim());
          if (q != null && q > 0) Navigator.pop(ctx, q);
        }

        return AlertDialog(
          title: Text(p.name),
          content: SizedBox(
            width: 360,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('${Fmt.money(price)} a ${p.unit.label.toLowerCase()}', style: TextStyle(color: ctx.cash.muted)),
                const SizedBox(height: 14),
                TextField(
                  controller: qty,
                  autofocus: true,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  inputFormatters: [qtyFormatter],
                  decoration: InputDecoration(labelText: 'Quantity', suffixText: p.unit.short),
                  onChanged: (v) {
                    final q = double.tryParse(v.trim());
                    amount.text = q == null ? '' : qtyText((q * price * 100).roundToDouble() / 100);
                  },
                  onSubmitted: (_) => done(),
                ),
                const SizedBox(height: 14),
                AmountField(
                  controller: amount,
                  label: 'Or the amount',
                  helper: 'Type what the customer wants to spend',
                  onChanged: (v) {
                    final a = readAmount(v);
                    qty.text = a == null ? '' : qtyText(quantityFor(a, price));
                  },
                  onSubmitted: (_) => done(),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            FilledButton(onPressed: done, child: const Text('Add')),
          ],
        );
      },
    ),
  );
}

Future<void> editTicketLine(BuildContext context, TicketLine line) async {
  final shop = shopOf(context);
  final qty = TextEditingController(text: qtyText(line.quantity));
  final price = TextEditingController(text: qtyText(line.price));
  await showDialog<void>(
    context: context,
    builder: (ctx) {
      void save() {
        final q = double.tryParse(qty.text.trim());
        final p = readAmount(price.text);
        if (q == null || p == null || p < 0) return;
        shop.setPrice(line.key, p);
        shop.setQuantity(line.key, q);
        Navigator.pop(ctx);
      }

      return AlertDialog(
        title: Text(line.name),
        content: SizedBox(
          width: 340,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: qty,
                autofocus: true,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: [qtyFormatter],
                decoration: InputDecoration(labelText: 'Quantity', suffixText: line.unit.short),
                onSubmitted: (_) => save(),
              ),
              const SizedBox(height: 14),
              AmountField(controller: price, label: 'Price each', onSubmitted: (_) => save()),
            ],
          ),
        ),
        actions: [
          TextButton.icon(
            onPressed: () {
              shop.removeLine(line.key);
              Navigator.pop(ctx);
            },
            style: TextButton.styleFrom(foregroundColor: AppTheme.errorColor),
            icon: const Icon(Icons.delete_outline_rounded),
            label: const Text('Remove'),
          ),
          FilledButton(onPressed: save, child: const Text('Save')),
        ],
      );
    },
  );
}

Future<void> askDiscount(BuildContext context) async {
  final shop = shopOf(context);
  final t = shop.ticket;
  var percent = t.percent;
  final ctrl = TextEditingController(text: t.discount > 0 ? qtyText(t.discount) : '');
  await showDialog<void>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) {
        void save() {
          final v = readAmount(ctrl.text) ?? 0;
          shop.setDiscount(v, percent: percent);
          Navigator.pop(ctx);
        }

        return AlertDialog(
          title: const Text('Discount'),
          content: SizedBox(
            width: 340,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(value: false, label: Text('Amount')),
                    ButtonSegment(value: true, label: Text('Percent')),
                  ],
                  selected: {percent},
                  onSelectionChanged: (s) => setState(() => percent = s.first),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: ctrl,
                  autofocus: true,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  inputFormatters: [amountFormatter],
                  decoration: InputDecoration(
                    labelText: percent ? 'Percent off' : 'Amount off',
                    suffixText: percent ? '%' : null,
                    prefixText: percent || Fmt.currency.isEmpty ? null : '${Fmt.currency} ',
                  ),
                  onSubmitted: (_) => save(),
                ),
                const SizedBox(height: 8),
                Text('On a total of ${Fmt.money(t.subtotal)}', style: TextStyle(color: ctx.cash.muted)),
              ],
            ),
          ),
          actions: [
            if (t.discountAmount > 0)
              TextButton(
                onPressed: () {
                  shop.setDiscount(0);
                  Navigator.pop(ctx);
                },
                child: const Text('No discount'),
              ),
            FilledButton(onPressed: save, child: const Text('Apply')),
          ],
        );
      },
    ),
  );
}

Future<void> showHeldTickets(BuildContext context) {
  final shop = shopOf(context);
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    constraints: const BoxConstraints(maxWidth: 560),
    builder: (_) => ChangeNotifierProvider.value(
      value: shop,
      child: Consumer<ShopController>(
        builder: (ctx, shop, _) {
          final t = Theme.of(ctx).textTheme;
          if (shop.held.isEmpty) {
            return const SizedBox(
              height: 220,
              child: EmptyState(
                icon: Icons.inventory_rounded,
                title: 'No tickets on hold',
                message: 'Hold a ticket to serve someone else, then pick it up here.',
              ),
            );
          }
          return ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.only(bottom: 16),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Text('Tickets on hold', style: t.titleMedium),
              ),
              for (final h in shop.held)
                ListTile(
                  leading: const Icon(Icons.receipt_outlined),
                  title: Text(
                    [
                      '${qtyText(h.itemCount)} items',
                      if (shop.person(h.customerId) != null) shop.person(h.customerId)!.name,
                    ].join('  ·  '),
                  ),
                  subtitle: Text(
                    '${h.heldAt == null ? '' : 'Held at ${Fmt.time(h.heldAt!)}:  '}'
                    '${h.lines.take(3).map((l) => l.name).join(', ')}${h.lines.length > 3 ? '...' : ''}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(Fmt.money(h.total), style: moneyStyle(t.titleSmall)),
                      IconButton(
                        tooltip: 'Throw away',
                        icon: const Icon(Icons.close_rounded),
                        onPressed: () => shop.dropHeld(h),
                      ),
                    ],
                  ),
                  onTap: () {
                    shop.resume(h);
                    Navigator.pop(ctx);
                  },
                ),
            ],
          );
        },
      ),
    ),
  );
}
