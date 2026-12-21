import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/responsive.dart';
import '../../data/models/models.dart';
import '../../state/grocery_controller.dart';
import '../debt/debt_widgets.dart' show DebtButton;
import '../dues/cash_book_choice.dart';
import '../shop/shop_widgets.dart' show AmountField, moneyStyle, qtyFormatter, readAmount;
import '../widgets/common.dart';
import 'grocery_widgets.dart';
import 'item_page.dart';

String _plain(double v) => qtyText(v);

double? _readQty(String text) => double.tryParse(text.trim());

/// The days a purchase can be dated: inside the month it is filed under, and not after today.
({DateTime first, DateTime last}) groceryDays(GroceryMonthState? m) {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  if (m == null) return (first: DateTime(2000), last: today);
  final end = DateTime(m.start.year, m.start.month + 1, 0);
  final last = end.isBefore(today) ? end : today;
  return (first: m.start, last: last.isBefore(m.start) ? m.start : last);
}

DateTime groceryDay(GroceryMonthState? m, DateTime d) {
  final r = groceryDays(m);
  return d.isBefore(r.first) ? r.first : (d.isAfter(r.last) ? r.last : d);
}

/// The trip a purchase belongs to in the shopping view: its day and shop come from there, and its Cash Out line is written at the end.
typedef GroceryTrip = ({String id, DateTime on, String shop});

Future<T?> _open<T>(BuildContext context, Widget page, {double height = 720}) {
  final g = context.read<GroceryController>();
  return openAdaptive<T>(
    context,
    ChangeNotifierProvider.value(value: g, child: page),
    height: height,
  );
}

/// Buy [line], or with no line something not on the list.
Future<GroceryPurchase?> openBuyForm(BuildContext context, {GroceryLineState? line, GroceryTrip? trip}) => _open(
  context,
  BuyFormPage(lineId: line?.id, trip: trip),
  height: trip == null ? 780 : 560,
);

class BuyFormPage extends StatefulWidget {
  final String? lineId;
  final GroceryTrip? trip;

  const BuyFormPage({super.key, this.lineId, this.trip});

  @override
  State<BuyFormPage> createState() => _BuyFormPageState();
}

class _BuyFormPageState extends State<BuyFormPage> {
  final _name = TextEditingController();
  final _qty = TextEditingController();
  final _price = TextEditingController();
  final _shop = TextEditingController();
  DateTime _on = DateTime.now();
  ShopUnit _unit = ShopUnit.piece;
  GroceryCategory _category = GroceryCategory.other;
  GroceryItem? _item;
  bool _record = false;
  Account? _cashBook;
  String? _nameError, _qtyError, _priceError;
  bool _saving = false;

  GroceryController get _g => context.read<GroceryController>();

  GroceryLineState? get _line => widget.lineId == null ? null : _g.book.current?.line(widget.lineId!);

  @override
  void initState() {
    super.initState();
    final l = _line;
    if (l != null) {
      _qty.text = _plain(l.left > 0 ? l.left : (l.onList ? l.planned : 1));
      final price = l.line.itemId == null ? l.lastPrice : _g.book.latestPrice(l.item ?? _stub(l));
      _price.text = price > 0 ? _plain(price) : '';
    }
    if (widget.trip == null) {
      _cashBook = _g.cashBooks.firstOrNull;
      _g.lastCashBook().then((last) {
        if (!mounted) return;
        setState(() {
          if (last != null) _cashBook = last;
          _record = last != null;
        });
      });
    }
  }

  GroceryItem _stub(GroceryLineState l) => GroceryItem(
    id: l.line.itemId ?? '',
    accountId: l.line.accountId,
    name: l.name,
    price: l.plannedPrice,
    createdAt: l.line.createdAt,
    updatedAt: l.line.updatedAt,
  );

  @override
  void dispose() {
    for (final c in [_name, _qty, _price, _shop]) {
      c.dispose();
    }
    super.dispose();
  }

  void _pickItem(GroceryItem i) {
    _item = i;
    _name.text = i.name;
    _unit = i.unit;
    _category = i.category;
    final price = _g.book.latestPrice(i);
    _price.text = price > 0 ? _plain(price) : '';
    if (_qty.text.isEmpty) _qty.text = _plain(i.usual > 0 ? i.usual : 1);
    setState(() => _nameError = null);
  }

  Future<void> _pickDate() async {
    final m = _g.book.current;
    final r = groceryDays(m);
    final d = await showDatePicker(context: context, initialDate: groceryDay(m, _on), firstDate: r.first, lastDate: r.last);
    if (d != null) setState(() => _on = d);
  }

  Future<void> _save() async {
    if (_saving) return;
    final l = _line;
    final q = _readQty(_qty.text) ?? 0;
    final price = readAmount(_price.text);
    final name = _name.text.trim();
    final item = _item != null && _item!.name.toLowerCase() == name.toLowerCase() ? _item : null;
    setState(() {
      _nameError = l == null && name.isEmpty ? 'What did you buy?' : null;
      _qtyError = q <= 0 ? 'How much?' : null;
      _priceError = price == null || price < 0 ? 'The price of one ${(l?.unit ?? _unit).short}' : null;
    });
    if (_nameError != null || _qtyError != null || _priceError != null) return;
    if (widget.lineId != null && l == null) {
      toast(context, 'This is no longer on the list.');
      return;
    }
    setState(() => _saving = true);
    try {
      final trip = widget.trip;
      final bought = await _g.buy(
        line: l,
        item: l == null ? item : null,
        extra: l == null && item == null ? (name: name, unit: _unit, category: _category) : null,
        quantity: q,
        price: price!,
        on: groceryDay(_g.book.current, trip?.on ?? _on),
        shop: trip?.shop ?? _shop.text,
        tripId: trip?.id,
        cashBook: trip == null && _record ? _book : null,
      );
      if (mounted) Navigator.pop(context, bought);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Account? get _book {
    final books = _g.cashBooks;
    return books.where((a) => a.id == _cashBook?.id).firstOrNull ?? books.firstOrNull;
  }

  @override
  Widget build(BuildContext context) {
    final g = context.watch<GroceryController>();
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final side = context.isPhone ? 16.0 : 24.0;
    final l = _line;
    final unit = l?.unit ?? _unit;
    final q = _readQty(_qty.text);
    final price = readAmount(_price.text);
    final total = q == null || price == null ? null : (q * price * 100).round() / 100;
    final trip = widget.trip;
    final onList = {
      for (final x in g.book.current?.lines ?? const <GroceryLineState>[])
        if (x.onList) x.line.itemId,
    };
    final shops = g.book.shops;

    return Scaffold(
      appBar: AppBar(title: Text(l == null ? 'Bought, not on the list' : 'Buy ${l.name}')),
      body: ListView(
        padding: EdgeInsets.fromLTRB(side, 12, side, 16),
        children: [
          if (l != null) ...[
            Text(
              l.onList
                  ? '${l.qty(l.planned)} planned${l.plannedPrice > 0 ? ' at ${Fmt.money(l.plannedPrice)}' : ''}${l.bought > 0 ? ', ${l.qty(l.bought)} bought so far' : ''}.'
                  : 'Not planned this month: it counts as extra.',
              style: t.bodyMedium?.copyWith(color: c.muted),
            ),
            const SizedBox(height: 16),
          ] else ...[
            Autocomplete<GroceryItem>(
              optionsBuilder: (v) {
                final q = v.text.trim().toLowerCase();
                if (q.isEmpty) return const [];
                return [
                  for (final i in g.book.items)
                    if (i.name.toLowerCase().contains(q) && !onList.contains(i.id)) i,
                ].take(8);
              },
              displayStringForOption: (i) => i.name,
              onSelected: _pickItem,
              fieldViewBuilder: (context, ctrl, focus, submit) {
                return TextField(
                  controller: ctrl,
                  focusNode: focus,
                  autofocus: true,
                  textCapitalization: TextCapitalization.sentences,
                  onChanged: (v) => setState(() {
                    _name.text = v;
                    _nameError = null;
                  }),
                  decoration: InputDecoration(labelText: 'What', hintText: 'Candles', errorText: _nameError),
                );
              },
            ),
            if (_item == null || _item!.name.toLowerCase() != _name.text.trim().toLowerCase()) ...[
              const SizedBox(height: 14),
              UnitCategoryFields(unit: _unit, category: _category, onUnit: (u) => setState(() => _unit = u), onCategory: (x) => setState(() => _category = x)),
            ],
            const SizedBox(height: 16),
          ],
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: TextField(
                  controller: _qty,
                  autofocus: l != null,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  inputFormatters: [qtyFormatter],
                  onChanged: (_) => setState(() => _qtyError = null),
                  decoration: InputDecoration(labelText: 'Quantity', suffixText: unit.short, errorText: _qtyError),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: AmountField(
                  controller: _price,
                  label: 'Price of 1 ${unit.short}',
                  error: _priceError,
                  onChanged: (_) => setState(() => _priceError = null),
                  onSubmitted: (_) => _save(),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(color: c.outSoft, borderRadius: BorderRadius.circular(AppTheme.radius)),
            child: Row(
              children: [
                Expanded(child: Text('Total', style: t.titleSmall)),
                Text(total == null ? '-' : Fmt.money(total), style: moneyStyle(t.titleLarge, color: c.outText)),
              ],
            ),
          ),
          if (trip == null) ...[
            const SizedBox(height: 16),
            InkWell(
              onTap: _pickDate,
              borderRadius: BorderRadius.circular(AppTheme.radius),
              child: InputDecorator(
                decoration: const InputDecoration(labelText: 'Bought on', prefixIcon: Icon(Icons.calendar_today_outlined)),
                child: Text(Fmt.day(_on)),
              ),
            ),
            const SizedBox(height: 14),
            ShopField(controller: _shop, shops: shops),
            const SizedBox(height: 14),
            CashBookChoice(
              record: _record,
              book: _book,
              books: g.cashBooks,
              onRecord: (v) => setState(() => _record = v),
              onBook: (a) => setState(() => _cashBook = a),
              none: 'Add an Expense Tracker to keep the ration in a cash book too.',
            ),
          ],
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(side, 8, side, 12 + MediaQuery.viewInsetsOf(context).bottom),
          child: DebtButton(
            label: l == null ? 'Add as bought' : 'Bought',
            icon: Icons.check_rounded,
            color: groceryColors(context).buy,
            onTap: _saving || !g.canEdit ? null : _save,
          ),
        ),
      ),
    );
  }
}

class ShopField extends StatelessWidget {
  final TextEditingController controller;
  final List<String> shops;

  const ShopField({super.key, required this.controller, required this.shops});

  @override
  Widget build(BuildContext context) => Autocomplete<String>(
    initialValue: controller.value,
    optionsBuilder: (v) {
      final q = v.text.trim().toLowerCase();
      return [
        for (final s in shops)
          if (q.isEmpty || s.toLowerCase().contains(q))
            if (s.toLowerCase() != q) s,
      ].take(6);
    },
    onSelected: (s) => controller.text = s,
    fieldViewBuilder: (context, ctrl, focus, submit) => TextField(
      controller: ctrl,
      focusNode: focus,
      textCapitalization: TextCapitalization.words,
      onChanged: (v) => controller.text = v,
      decoration: const InputDecoration(labelText: 'Shop (optional)', prefixIcon: Icon(Icons.storefront_outlined)),
    ),
  );
}

class UnitCategoryFields extends StatelessWidget {
  final ShopUnit unit;
  final GroceryCategory category;
  final ValueChanged<ShopUnit> onUnit;
  final ValueChanged<GroceryCategory> onCategory;

  const UnitCategoryFields({super.key, required this.unit, required this.category, required this.onUnit, required this.onCategory});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Unit', style: t.labelLarge),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final u in ShopUnit.values) ChoiceChip(label: Text(u.label), selected: unit == u, showCheckmark: false, onSelected: (_) => onUnit(u)),
          ],
        ),
        const SizedBox(height: 14),
        Text('Category', style: t.labelLarge),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final x in GroceryCategory.values)
              ChoiceChip(
                avatar: Icon(categoryLook(x).$1, size: 18),
                label: Text(x.label),
                selected: category == x,
                showCheckmark: false,
                onSelected: (_) => onCategory(x),
              ),
          ],
        ),
      ],
    );
  }
}

/// Add item: something for this month's list, from the household list or a one-off.
Future<void> openAddToMonth(BuildContext context) => _open<void>(context, const AddToMonthPage(), height: 700);

class AddToMonthPage extends StatefulWidget {
  const AddToMonthPage({super.key});

  @override
  State<AddToMonthPage> createState() => _AddToMonthPageState();
}

class _AddToMonthPageState extends State<AddToMonthPage> {
  final _name = TextEditingController();
  final _qty = TextEditingController();
  final _price = TextEditingController();
  ShopUnit _unit = ShopUnit.piece;
  GroceryCategory _category = GroceryCategory.other;
  GroceryItem? _item;
  bool _keep = false;
  String? _nameError, _qtyError;
  bool _saving = false;

  GroceryController get _g => context.read<GroceryController>();

  @override
  void dispose() {
    _name.dispose();
    _qty.dispose();
    _price.dispose();
    super.dispose();
  }

  GroceryItem? get _match {
    final n = _name.text.trim().toLowerCase();
    return _item != null && _item!.name.toLowerCase() == n ? _item : _g.book.items.where((i) => i.name.toLowerCase() == n).firstOrNull;
  }

  void _pick(GroceryItem i) {
    _item = i;
    _name.text = i.name;
    _qty.text = _plain(i.usual > 0 ? i.usual : 1);
    final p = _g.book.latestPrice(i);
    _price.text = p > 0 ? _plain(p) : '';
    setState(() => _nameError = null);
  }

  Future<void> _save() async {
    if (_saving) return;
    final name = _name.text.trim();
    final q = _readQty(_qty.text) ?? 0;
    final price = readAmount(_price.text) ?? 0;
    setState(() {
      _nameError = name.isEmpty ? 'What do you need?' : null;
      _qtyError = q <= 0 ? 'How much this month?' : null;
    });
    if (_nameError != null || _qtyError != null) return;
    setState(() => _saving = true);
    try {
      final item = _match;
      if (item != null) {
        await _g.addToMonth(item: item, quantity: q, price: price > 0 ? price : _g.book.latestPrice(item));
      } else if (_keep) {
        await _g.addItems([(name: name, unit: _unit, usual: q, category: _category, price: price)]);
      } else {
        await _g.addToMonth(oneOff: (name: name, unit: _unit, category: _category), quantity: q, price: price);
      }
      if (mounted) Navigator.pop(context);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final g = context.watch<GroceryController>();
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final side = context.isPhone ? 16.0 : 24.0;
    final m = g.book.current;
    final listed = {
      for (final l in m?.lines ?? const <GroceryLineState>[])
        if (l.onList) l.line.itemId,
    };
    final notListed = [
      for (final i in g.book.items)
        if (!listed.contains(i.id)) i,
    ];
    final match = _match;
    final unit = match?.unit ?? _unit;
    final onAlready = match != null && listed.contains(match.id);

    return Scaffold(
      appBar: AppBar(title: Text(m == null ? 'Add item' : 'Add to ${Fmt.month(m.start)}')),
      body: ListView(
        padding: EdgeInsets.fromLTRB(side, 12, side, 16),
        children: [
          Autocomplete<GroceryItem>(
            optionsBuilder: (v) {
              final q = v.text.trim().toLowerCase();
              return [
                for (final i in g.book.items)
                  if (q.isEmpty ? !listed.contains(i.id) : i.name.toLowerCase().contains(q)) i,
              ].take(8);
            },
            displayStringForOption: (i) => i.name,
            onSelected: _pick,
            fieldViewBuilder: (context, ctrl, focus, submit) => TextField(
              controller: ctrl,
              focusNode: focus,
              autofocus: true,
              textCapitalization: TextCapitalization.sentences,
              onChanged: (v) => setState(() {
                _name.text = v;
                _nameError = null;
              }),
              decoration: InputDecoration(labelText: 'What', hintText: 'Biscuits', errorText: _nameError),
            ),
          ),
          if (notListed.isNotEmpty && _name.text.isEmpty) ...[
            const SizedBox(height: 10),
            Text('On your household list, not this month', style: t.labelLarge),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [for (final i in notListed.take(12)) ActionChip(label: Text(i.name), onPressed: () => _pick(i))],
            ),
          ],
          const SizedBox(height: 16),
          if (match == null) ...[
            UnitCategoryFields(unit: _unit, category: _category, onUnit: (u) => setState(() => _unit = u), onCategory: (x) => setState(() => _category = x)),
            const SizedBox(height: 16),
          ] else
            Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: Text(
                onAlready ? 'Already on this month\'s list: the quantity is added to it.' : 'From your household list, for this month.',
                style: t.bodyMedium?.copyWith(color: c.muted),
              ),
            ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: TextField(
                  controller: _qty,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  inputFormatters: [qtyFormatter],
                  onChanged: (_) => setState(() => _qtyError = null),
                  decoration: InputDecoration(labelText: 'Quantity this month', suffixText: unit.short, errorText: _qtyError),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: AmountField(controller: _price, label: 'Price of 1 ${unit.short}', onChanged: (_) => setState(() {})),
              ),
            ],
          ),
          if (match == null) ...[
            const SizedBox(height: 10),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: _keep,
              onChanged: (v) => setState(() => _keep = v),
              title: const Text('Keep on the household list'),
              subtitle: Text(_keep ? 'Planned every month from now, at this quantity.' : 'For this month only.', style: t.bodySmall),
            ),
          ],
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(side, 8, side, 12 + MediaQuery.viewInsetsOf(context).bottom),
          child: DebtButton(
            label: 'Add to the list',
            icon: addItemIcon,
            color: groceryColors(context).add,
            onTap: _saving || !g.canEdit || m == null ? null : _save,
          ),
        ),
      ),
    );
  }
}

/// An item of the household list: new, or [item] changed.
Future<void> openItemForm(BuildContext context, {GroceryItem? item}) => _open<void>(context, ItemFormPage(item: item), height: 720);

class ItemFormPage extends StatefulWidget {
  final GroceryItem? item;

  const ItemFormPage({super.key, this.item});

  @override
  State<ItemFormPage> createState() => _ItemFormPageState();
}

class _ItemFormPageState extends State<ItemFormPage> {
  late final _name = TextEditingController(text: widget.item?.name ?? '');
  late final _usual = TextEditingController(text: widget.item == null ? '' : _plain(widget.item!.usual));
  late final _price = TextEditingController();
  late ShopUnit _unit = widget.item?.unit ?? ShopUnit.kg;
  late GroceryCategory _category = widget.item?.category ?? GroceryCategory.staples;
  bool _toMonth = true;
  String? _nameError;
  bool _saving = false;

  GroceryController get _g => context.read<GroceryController>();

  @override
  void initState() {
    super.initState();
    final i = widget.item;
    final p = i == null ? 0.0 : _g.book.latestPrice(i);
    _price.text = p > 0 ? _plain(p) : '';
  }

  @override
  void dispose() {
    _name.dispose();
    _usual.dispose();
    _price.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    final name = _name.text.trim();
    setState(() => _nameError = name.isEmpty ? 'Give it a name' : null);
    if (_nameError != null) return;
    final usual = _readQty(_usual.text) ?? 0;
    final typed = readAmount(_price.text) ?? 0;
    final old = widget.item;
    setState(() => _saving = true);
    try {
      if (old == null) {
        await _g.addItems([(name: name, unit: _unit, usual: usual, category: _category, price: typed)], toMonth: _toMonth);
      } else {
        // Only a price typed differently from the latest counts as a new price.
        final latest = _g.book.latestPrice(old);
        final price = (typed * 100).round() == (latest * 100).round() ? old.price : typed;
        await _g.updateItem(old, (name: name, unit: _unit, usual: usual, category: _category, price: price));
      }
      if (mounted) Navigator.pop(context);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _delete() async {
    final i = widget.item!;
    final ok = await confirm(
      context,
      title: 'Remove ${i.name}?',
      message: 'It leaves the household list and this month\'s list. What was already bought stays in its month.',
      confirmLabel: 'Remove',
    );
    if (!ok || !mounted) return;
    await _g.deleteItem(i);
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final g = context.watch<GroceryController>();
    final t = Theme.of(context).textTheme;
    final side = context.isPhone ? 16.0 : 24.0;
    final editing = widget.item != null;
    return Scaffold(
      appBar: AppBar(
        title: Text(editing ? 'Change item' : 'New item'),
        actions: [
          if (editing && g.canEdit) IconButton(tooltip: 'Remove', onPressed: _delete, icon: const Icon(Icons.delete_outline_rounded)),
          const SizedBox(width: 4),
        ],
      ),
      body: ListView(
        padding: EdgeInsets.fromLTRB(side, 12, side, 16),
        children: [
          TextField(
            controller: _name,
            autofocus: !editing,
            textCapitalization: TextCapitalization.sentences,
            onChanged: (_) => setState(() => _nameError = null),
            decoration: InputDecoration(labelText: 'Name', hintText: 'Flour', errorText: _nameError),
          ),
          const SizedBox(height: 16),
          UnitCategoryFields(unit: _unit, category: _category, onUnit: (u) => setState(() => _unit = u), onCategory: (x) => setState(() => _category = x)),
          const SizedBox(height: 16),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: TextField(
                  controller: _usual,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  inputFormatters: [qtyFormatter],
                  decoration: InputDecoration(labelText: 'Usual for a month', suffixText: _unit.short, helperText: '0 to plan it only when needed'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: AmountField(controller: _price, label: 'Price of 1 ${_unit.short}', helper: 'Filled in by what you pay'),
              ),
            ],
          ),
          if (!editing && g.book.current != null) ...[
            const SizedBox(height: 10),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: _toMonth,
              onChanged: (v) => setState(() => _toMonth = v),
              title: Text('Also on ${Fmt.month(g.book.current!.start)}\'s list'),
              subtitle: Text('At the usual quantity.', style: t.bodySmall),
            ),
          ],
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(side, 8, side, 12 + MediaQuery.viewInsetsOf(context).bottom),
          child: FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50)),
            onPressed: _saving || !g.canEdit ? null : _save,
            child: Text(editing ? 'Save' : 'Add to the household list'),
          ),
        ),
      ),
    );
  }
}

/// A new month from the usual quantities and the latest prices, with its budget.
Future<void> openStartMonth(BuildContext context, DateTime month) async {
  final g = context.read<GroceryController>();
  final plan = g.book.plan();
  final suggested = g.book.suggestedBudget();
  final ctrl = TextEditingController(text: suggested > 0 ? _plain(suggested) : '');
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) {
      final t = Theme.of(ctx).textTheme;
      return AlertDialog(
        title: Text('Start ${Fmt.month(month)}'),
        content: SizedBox(
          width: 400,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                plan.isEmpty
                    ? 'No item has a usual quantity yet. Add items to the list after starting.'
                    : g.book.plannedCost(plan) > 0
                    ? '${plan.length} ${plan.length == 1 ? 'item' : 'items'} at their usual quantities and latest prices: '
                          '${Fmt.money(g.book.plannedCost(plan))} planned. Nothing is ticked yet.'
                    : '${plan.length} ${plan.length == 1 ? 'item' : 'items'} at their usual quantities. Prices fill in as you shop.',
                style: t.bodyMedium,
              ),
              const SizedBox(height: 16),
              AmountField(controller: ctrl, label: 'Budget for the month', autofocus: true),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size(88, 44)),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Start'),
          ),
        ],
      );
    },
  );
  final budget = readAmount(ctrl.text) ?? 0;
  ctrl.dispose();
  if (ok == true) await g.startMonth(month, budget: budget);
}

Future<void> openBudget(BuildContext context, GroceryMonthState m) async {
  final g = context.read<GroceryController>();
  final ctrl = TextEditingController(text: m.budget > 0 ? _plain(m.budget) : '');
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text('Budget for ${Fmt.month(m.start)}'),
      content: SizedBox(
        width: 380,
        child: AmountField(controller: ctrl, label: 'Budget', autofocus: true),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
        FilledButton(
          style: FilledButton.styleFrom(minimumSize: const Size(88, 44)),
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('Save'),
        ),
      ],
    ),
  );
  final budget = readAmount(ctrl.text) ?? 0;
  ctrl.dispose();
  if (ok == true) await g.setBudget(m, budget);
}

/// A line of the month: what was planned, each purchase with its day and shop, and what can be done with it.
/// From the shopping view, [trip] makes Buy part of that trip.
Future<void> showLineSheet(BuildContext context, GroceryLineState line, {required bool editable, GroceryTrip? trip}) {
  final g = context.read<GroceryController>();
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    constraints: const BoxConstraints(maxWidth: 560),
    builder: (_) => ChangeNotifierProvider.value(
      value: g,
      child: _LineSheet(lineId: line.id, monthId: line.line.monthId, editable: editable, trip: trip),
    ),
  );
}

class _LineSheet extends StatelessWidget {
  final String lineId;
  final String monthId;
  final bool editable;
  final GroceryTrip? trip;

  const _LineSheet({required this.lineId, required this.monthId, required this.editable, this.trip});

  Future<void> _quantity(BuildContext context, GroceryLineState l) async {
    final g = context.read<GroceryController>();
    final ctrl = TextEditingController(text: _plain(l.planned));
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('${l.name} this month'),
        content: SizedBox(
          width: 360,
          child: TextField(
            controller: ctrl,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [qtyFormatter],
            decoration: InputDecoration(labelText: 'Quantity', suffixText: l.unit.short, helperText: 'The household list keeps its usual quantity'),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Save')),
        ],
      ),
    );
    final q = _readQty(ctrl.text);
    ctrl.dispose();
    if (ok == true && q != null) await g.setPlanned(l, q);
  }

  Future<void> _undo(BuildContext context, GroceryPurchase p) async {
    final g = context.read<GroceryController>();
    final line = p.entryId == null ? null : g.lines[p.entryId];
    final mine = line != null && !line.$2 && g.cashBooks.any((a) => a.id == line.$3);
    final ok = await confirm(
      context,
      title: 'Take this purchase back?',
      message: line == null || line.$2
          ? 'It no longer counts as bought or spent.'
          : mine
          ? 'It no longer counts as bought or spent, and the trip\'s Cash Out line in ${line.$1} is written again without it.'
          : 'It no longer counts as bought or spent. The trip\'s Cash Out line in ${line.$1} stays as it is, as you cannot change that cash book.',
      confirmLabel: 'Take back',
    );
    if (ok) await g.undo(p);
  }

  @override
  Widget build(BuildContext context) {
    final g = context.watch<GroceryController>();
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final l = g.book.month(monthId)?.line(lineId);
    if (l == null) return const SizedBox(height: 120, child: Center(child: Text('No longer on the list.')));
    final can = editable && g.canEdit;
    final item = l.line.itemId == null ? null : g.book.item(l.line.itemId!);
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CategoryIcon(l.category),
                const SizedBox(width: 12),
                Expanded(child: Text(l.name, style: t.titleLarge)),
                if (l.change != null) PriceChange(l.change, style: t.labelMedium),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              l.extra
                  ? 'Not on the list: ${l.qty(l.bought)} bought for ${Fmt.money(l.spent)}.'
                  : '${l.qty(l.planned)} planned${l.plannedPrice > 0 ? ' at ${Fmt.money(l.plannedPrice)}: ${Fmt.money(l.plannedCost)}' : ''}. '
                        '${l.bought > 0 ? '${l.qty(l.bought)} bought for ${Fmt.money(l.spent)}.' : 'Nothing bought yet.'}'
                        '${l.over ? ' Bought more than planned.' : (l.left > 0 && l.bought > 0 ? ' ${l.qty(l.left)} still to buy.' : '')}',
              style: t.bodyMedium,
            ),
            if (l.purchases.isNotEmpty) ...[
              const SizedBox(height: 14),
              Text('Bought', style: t.labelLarge),
              for (final p in l.purchases.reversed)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text('${l.qty(p.quantity)} at ${Fmt.money(p.price)}', style: moneyStyle(t.bodyMedium, weight: FontWeight.w600)),
                  subtitle: Text(
                    [
                      Fmt.dayShort(p.boughtOn),
                      if (p.shop.isNotEmpty) p.shop,
                      if (p.entryId != null && g.lines[p.entryId] != null) 'Cash Out in ${g.lines[p.entryId]!.$1}',
                    ].join('  ·  '),
                    style: t.bodySmall?.copyWith(color: c.muted),
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(Fmt.money(p.amount), style: moneyStyle(t.bodyLarge)),
                      if (can) IconButton(tooltip: 'Take back', icon: const Icon(Icons.undo_rounded), onPressed: () => _undo(context, p)),
                    ],
                  ),
                ),
            ],
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (can)
                  FilledButton.icon(
                    onPressed: () => openBuyForm(context, line: l, trip: trip),
                    icon: const Icon(buyIcon, size: 18),
                    label: const Text('Buy'),
                  ),
                if (can)
                  OutlinedButton.icon(
                    onPressed: () => _quantity(context, l),
                    icon: const Icon(Icons.edit_outlined, size: 18),
                    label: const Text('Quantity this month'),
                  ),
                if (can && l.onList)
                  OutlinedButton.icon(
                    onPressed: () async {
                      await g.removeLine(l);
                      if (context.mounted) Navigator.pop(context);
                    },
                    icon: const Icon(Icons.remove_circle_outline_rounded, size: 18),
                    label: const Text('Not this month'),
                  ),
                if (item != null)
                  OutlinedButton.icon(
                    onPressed: () => openItemPage(context, item.id),
                    icon: const Icon(Icons.show_chart_rounded, size: 18),
                    label: const Text('Prices'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
