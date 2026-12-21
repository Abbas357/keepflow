import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/responsive.dart';
import '../../data/models/models.dart';
import '../../state/grocery_controller.dart';
import '../debt/debt_widgets.dart' show DebtButton;
import '../dues/cash_book_choice.dart';
import '../shop/shop_widgets.dart' show moneyStyle;
import '../widgets/common.dart';
import 'grocery_forms.dart';
import 'grocery_widgets.dart';

/// The shopping view: still to buy first, by category, with the trip's total and what is left of the budget always in sight.
Future<void> openShopping(BuildContext context) {
  final g = context.read<GroceryController>();
  return openAdaptive<void>(context, ChangeNotifierProvider.value(value: g, child: const ShoppingPage()), width: 640, height: 900);
}

class ShoppingPage extends StatefulWidget {
  const ShoppingPage({super.key});

  @override
  State<ShoppingPage> createState() => _ShoppingPageState();
}

class _ShoppingPageState extends State<ShoppingPage> {
  final _tripId = GroceryController.newTrip();
  final _shop = TextEditingController();
  DateTime _on = DateTime.now();
  bool _record = false;
  Account? _cashBook;
  bool _saving = false;

  GroceryController get _g => context.read<GroceryController>();

  GroceryTrip get _trip => (id: _tripId, on: groceryDay(_g.book.current, _on), shop: _shop.text.trim());

  @override
  void initState() {
    super.initState();
    _cashBook = _g.cashBooks.firstOrNull;
    _g.lastCashBook().then((last) {
      if (!mounted) return;
      setState(() {
        if (last != null) _cashBook = last;
        _record = last != null;
      });
    });
  }

  @override
  void dispose() {
    _shop.dispose();
    super.dispose();
  }

  Account? get _book {
    final books = _g.cashBooks;
    return books.where((a) => a.id == _cashBook?.id).firstOrNull ?? books.firstOrNull;
  }

  Future<void> _pickDate() async {
    final m = _g.book.current;
    final r = groceryDays(m);
    final d = await showDatePicker(context: context, initialDate: groceryDay(m, _on), firstDate: r.first, lastDate: r.last);
    if (d != null) setState(() => _on = d);
  }

  Future<void> _buy(GroceryLineState? line) async {
    if (!_g.canEdit) return;
    await openBuyForm(context, line: line, trip: _trip);
  }

  /// Leaving by Back or by closing the dialog still writes the trip's Cash Out line.
  Future<void> _recordTrip(GroceryController g) async {
    final book = _book;
    if (_record && book != null && g.trip(_tripId).any((p) => p.entryId == null)) await g.finishTrip(_tripId, book);
  }

  Future<void> _finish() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await _recordTrip(_g);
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
    final side = context.isPhone ? 12.0 : 20.0;
    final m = g.book.current;
    final trip = g.trip(_tripId);
    final tripTotal = trip.fold(0, (s, p) => s + p.cents) / 100;
    final inTrip = {for (final p in trip) p.lineId};

    return PopScope(
      onPopInvokedWithResult: (popped, _) {
        if (popped && !_saving) _recordTrip(g);
      },
      child: Scaffold(
        appBar: AppBar(
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Shopping'),
              if (m != null) Text(Fmt.month(m.start), style: t.labelSmall),
            ],
          ),
          actions: [
            TextButton.icon(onPressed: _pickDate, icon: const Icon(Icons.calendar_today_outlined, size: 18), label: Text(Fmt.dayShort(groceryDay(m, _on)))),
            const SizedBox(width: 8),
          ],
        ),
        body: m == null
            ? const EmptyState(icon: Icons.event_note_outlined, title: 'No month yet', message: 'Start a month to shop from its list.')
            : ListView(
                padding: EdgeInsets.fromLTRB(side, 8, side, 16),
                children: [
                  ShopField(controller: _shop, shops: g.book.shops),
                  const SizedBox(height: 6),
                  Text('Tap what you put in the basket. Each one is saved at once, so home sees it too.', style: t.bodySmall?.copyWith(color: c.muted)),
                  if (m.toBuy.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 20),
                      child: Text(
                        'Everything on the list is bought.',
                        style: t.titleSmall?.copyWith(color: c.inText),
                        textAlign: TextAlign.center,
                      ),
                    ),
                  for (final MapEntry(key: cat, value: lines) in GroceryMonthState.grouped(m.toBuy).entries) ...[
                    CategoryHeading(cat, trailing: '${lines.length} to buy'),
                    _Group(lines: lines, onTap: _buy),
                  ],
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                    onPressed: g.canEdit ? () => _buy(null) : null,
                    icon: const Icon(Icons.add_shopping_cart_rounded),
                    label: const Text('Something not on the list'),
                  ),
                  if (m.bought.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 14, 4, 6),
                      child: Text('BOUGHT', style: t.labelMedium?.copyWith(letterSpacing: 0.6, color: c.muted)),
                    ),
                    _Group(
                      lines: [
                        for (final l in m.bought)
                          if (inTrip.contains(l.id)) l,
                        for (final l in m.bought)
                          if (!inTrip.contains(l.id)) l,
                      ],
                      onTap: (l) => showLineSheet(context, l!, editable: true, trip: _trip),
                    ),
                  ],
                ],
              ),
        bottomNavigationBar: m == null
            ? null
            : Material(
                color: Theme.of(context).colorScheme.surface,
                child: Container(
                  decoration: BoxDecoration(
                    border: Border(top: BorderSide(color: c.hairline)),
                  ),
                  child: SafeArea(
                    top: false,
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(side, 10, side, 10),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Row(
                            children: [
                              _Sum('This trip', Fmt.money(tripTotal), null),
                              _Sum('Spent this month', Fmt.money(m.spent), null),
                              _Sum(
                                m.overBudget ? 'Over budget' : 'Left of budget',
                                m.budget < 0.005 ? '-' : Fmt.money(m.left.abs()),
                                m.overBudget ? c.outText : c.inText,
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          if (g.cashBooks.isNotEmpty)
                            CashBookChoice(
                              record: _record,
                              book: _book,
                              books: g.cashBooks,
                              onRecord: (v) => setState(() => _record = v),
                              onBook: (a) => setState(() => _cashBook = a),
                              none: '',
                            ),
                          const SizedBox(height: 8),
                          DebtButton(
                            label: trip.isEmpty ? 'Done' : 'Finish the trip',
                            icon: Icons.check_rounded,
                            color: groceryColors(context).add,
                            onTap: _saving ? null : _finish,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
      ),
    );
  }
}

class _Group extends StatelessWidget {
  final List<GroceryLineState> lines;
  final ValueChanged<GroceryLineState?> onTap;

  const _Group({required this.lines, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = context.cash;
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (final (n, l) in lines.indexed) ...[
            if (n > 0) Divider(height: 1, indent: 56, color: c.hairline),
            LineTile(line: l, large: true, onTap: () => onTap(l)),
          ],
        ],
      ),
    );
  }
}

class _Sum extends StatelessWidget {
  final String label;
  final String value;
  final Color? color;

  const _Sum(this.label, this.value, this.color);

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Expanded(
      child: Column(
        children: [
          Text(label, style: t.labelSmall, maxLines: 1, overflow: TextOverflow.ellipsis),
          const SizedBox(height: 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(value, style: moneyStyle(t.titleMedium, color: color)),
          ),
        ],
      ),
    );
  }
}
