import '../core/utils/formatters.dart';
import '../data/models/models.dart';
import '../data/repositories/grocery_repository.dart';

int _c(double v) => (v * 100).round();
double _m(int cents) => cents / 100;
int _q(double v) => (v * 1000).round();

DateTime monthOfDay(DateTime d) => DateTime(d.year, d.month);

/// [then] to [now] as a whole percent: "up 8%", "down 5%", "no change".
String priceChangeText(double? percent) {
  if (percent == null) return '';
  final p = percent.round();
  if (p == 0) return 'no change';
  return p > 0 ? 'up $p%' : 'down ${-p}%';
}

double? changePercent(double? then, double? now) {
  if (then == null || now == null || then <= 0) return null;
  return (now - then) / then * 100;
}

class GroceryLineState {
  final GroceryLine line;

  /// The household item, unless it was removed from the list.
  final GroceryItem? item;

  /// Oldest first.
  final List<GroceryPurchase> purchases;

  GroceryLineState(this.line, this.item, this.purchases);

  String get id => line.id;
  String get name => item?.name ?? line.name;

  /// The line's own unit: a past month keeps the unit it was bought in.
  ShopUnit get unit => line.unit;
  GroceryCategory get category => item?.category ?? line.category;

  double get planned => line.planned;
  double get plannedPrice => line.price;
  int get plannedCents => _c(planned * plannedPrice);
  double get plannedCost => _m(plannedCents);

  double get bought => purchases.fold(0, (s, p) => s + _q(p.quantity)) / 1000;
  int get spentCents => purchases.fold(0, (s, p) => s + p.cents);
  double get spent => _m(spentCents);

  double get left => _q(planned) > _q(bought) ? (_q(planned) - _q(bought)) / 1000 : 0;

  bool get onList => _q(planned) > 0;

  /// Planned and bought in full, in one trip or several.
  bool get done => onList && _q(bought) >= _q(planned);

  /// Bought though nothing was planned.
  bool get extra => !onList && purchases.isNotEmpty;

  bool get over => onList && _q(bought) > _q(planned);
  bool get partly => onList && purchases.isNotEmpty && !done;
  bool get toBuy => onList && !done;

  /// What it last cost here, else what was planned.
  double get lastPrice => purchases.isEmpty ? plannedPrice : purchases.last.price;

  /// The latest price paid against the price it was planned at.
  double? get change => purchases.isEmpty ? null : changePercent(plannedPrice, lastPrice);

  /// What is left to buy, at the last price.
  int get leftCents => _c(left * lastPrice);

  String qty(double q) => '${qtyText(q)} ${unit.short}';
}

class GroceryCategoryTotal {
  final GroceryCategory category;
  final double planned;
  final double spent;

  const GroceryCategoryTotal(this.category, this.planned, this.spent);

  double get difference => _m(_c(planned) - _c(spent));
}

class GroceryMonthState {
  final GroceryMonth month;
  final List<GroceryLineState> lines;

  GroceryMonthState(this.month, this.lines);

  String get id => month.id;
  DateTime get start => month.month;
  double get budget => month.budget;

  double get planned => _m(lines.fold(0, (s, l) => s + l.plannedCents));
  double get spent => _m(lines.fold(0, (s, l) => s + l.spentCents));

  /// Below zero when over budget.
  double get left => _m(_c(budget) - _c(spent));
  bool get overBudget => budget > 0 && _c(spent) > _c(budget);

  List<GroceryLineState> get listed => [
    for (final l in lines)
      if (l.onList) l,
  ];
  int get itemCount => listed.length;
  int get doneCount => listed.where((l) => l.done).length;

  List<GroceryLineState> get toBuy => [
    for (final l in lines)
      if (l.toBuy) l,
  ];
  List<GroceryLineState> get bought => [
    for (final l in lines)
      if (l.done || l.extra) l,
  ];
  List<GroceryLineState> get extras => [
    for (final l in lines)
      if (l.extra) l,
  ];

  /// What the rest of the list should cost, at the last prices.
  double get stillToSpend => _m(toBuy.fold(0, (s, l) => s + l.leftCents));

  GroceryLineState? line(String id) => lines.where((l) => l.id == id).firstOrNull;

  GroceryLineState? lineOf(String itemId) => lines.where((l) => l.line.itemId == itemId).firstOrNull;

  List<GroceryCategoryTotal> get byCategory => [
    for (final c in GroceryCategory.values)
      if (lines.any((l) => l.category == c && (l.onList || l.purchases.isNotEmpty)))
        GroceryCategoryTotal(
          c,
          _m(lines.where((l) => l.category == c).fold(0, (s, l) => s + l.plannedCents)),
          _m(lines.where((l) => l.category == c).fold(0, (s, l) => s + l.spentCents)),
        ),
  ];

  static Map<GroceryCategory, List<GroceryLineState>> grouped(List<GroceryLineState> lines) => {
    for (final c in GroceryCategory.values)
      if (lines.any((l) => l.category == c))
        c: [
          for (final l in lines)
            if (l.category == c) l,
        ],
  };
}

typedef GroceryPrice = ({DateTime on, double price, double quantity, String shop});

class GroceryBook {
  final List<GroceryItem> items;

  /// Oldest first.
  final List<GroceryMonthState> months;

  final DateTime today;

  /// Every purchase of an item, in any month, oldest first.
  final Map<String, List<GroceryPurchase>> _byItem;

  GroceryBook._(this.items, this.months, this.today, this._byItem);

  static final empty = GroceryBook._(const [], const [], DateTime.now(), const {});

  factory GroceryBook.of({
    required List<GroceryItem> items,
    required List<GroceryMonth> months,
    required List<GroceryLine> lines,
    required List<GroceryPurchase> purchases,
    DateTime? now,
  }) {
    final n = now ?? DateTime.now();
    final itemById = {for (final i in items) i.id: i};
    final byLine = <String, List<GroceryPurchase>>{};
    final sorted = [...purchases]
      ..sort((a, b) {
        final d = a.boughtOn.compareTo(b.boughtOn);
        return d != 0 ? d : a.createdAt.compareTo(b.createdAt);
      });
    for (final p in sorted) {
      (byLine[p.lineId] ??= []).add(p);
    }
    final lineItem = <String, String>{};
    final lineUnit = <String, ShopUnit>{};
    final byMonth = <String, List<GroceryLineState>>{};
    for (final l in lines) {
      final s = GroceryLineState(l, l.itemId == null ? null : itemById[l.itemId], byLine[l.id] ?? const []);
      (byMonth[l.monthId] ??= []).add(s);
      if (l.itemId != null) lineItem[l.id] = l.itemId!;
      lineUnit[l.id] = l.unit;
    }
    final order = {for (final (n, i) in items.indexed) i.id: n};
    int rank(GroceryLineState l) => order[l.line.itemId] ?? 1 << 30;
    for (final list in byMonth.values) {
      list.sort((a, b) {
        final c = a.category.index.compareTo(b.category.index);
        if (c != 0) return c;
        final r = rank(a).compareTo(rank(b));
        return r != 0 ? r : a.line.createdAt.compareTo(b.line.createdAt);
      });
    }
    final byItem = <String, List<GroceryPurchase>>{};
    // Prices in another unit are not compared with today's.
    for (final p in sorted) {
      final item = itemById[lineItem[p.lineId]];
      if (item != null && lineUnit[p.lineId] == item.unit) (byItem[item.id] ??= []).add(p);
    }
    final ms = [...months]..sort((a, b) => a.month.compareTo(b.month));
    return GroceryBook._(items, [for (final m in ms) GroceryMonthState(m, byMonth[m.id] ?? const [])], DateTime(n.year, n.month, n.day), byItem);
  }

  /// The month written to: the latest one started. Earlier months are read.
  GroceryMonthState? get current => months.lastOrNull;

  GroceryMonthState? month(String id) => months.where((m) => m.id == id).firstOrNull;

  GroceryMonthState? monthAt(DateTime m) => months.where((x) => x.start.year == m.year && x.start.month == m.month).firstOrNull;

  /// This calendar month, when it is later than every month started.
  DateTime? get toStart {
    final now = monthOfDay(today);
    final last = current?.start;
    return last == null || last.isBefore(now) ? now : null;
  }

  GroceryItem? item(String id) => items.where((i) => i.id == id).firstOrNull;

  List<GroceryPrice> history(String itemId) => [
    for (final p in _byItem[itemId] ?? const <GroceryPurchase>[]) (on: p.boughtOn, price: p.price, quantity: p.quantity, shop: p.shop),
  ];

  /// The last price paid, or the price typed after it.
  double latestPrice(GroceryItem item) {
    final last = (_byItem[item.id] ?? const []).lastOrNull;
    if (last == null) return item.price;
    final typed = item.pricedAt;
    return typed != null && item.price > 0 && typed.isAfter(last.createdAt) ? item.price : last.price;
  }

  /// The price as it stood at the end of [month]: the last paid by then, else the price it was planned at in the latest month up to it.
  double? priceAt(String itemId, DateTime month) {
    final end = DateTime(month.year, month.month + 1);
    final paid = (_byItem[itemId] ?? const []).where((p) => p.boughtOn.isBefore(end)).lastOrNull;
    if (paid != null) return paid.price;
    for (final m in months.reversed) {
      if (!m.start.isBefore(end)) continue;
      final l = m.lineOf(itemId);
      if (l != null && l.plannedPrice > 0 && l.unit == item(itemId)?.unit) return l.plannedPrice;
    }
    return null;
  }

  /// The price now against the end of last month; with nothing then, against what it was planned at this month.
  ({double now, double? then, double? percent}) changeSinceLastMonth(GroceryItem item) {
    final now = latestPrice(item);
    final thisMonth = monthOfDay(today);
    var then = priceAt(item.id, DateTime(thisMonth.year, thisMonth.month - 1));
    if (then == null) {
      final l = monthAt(thisMonth)?.lineOf(item.id);
      if (l != null && l.plannedPrice > 0 && l.unit == item.unit) then = l.plannedPrice;
    }
    return (now: now, then: then, percent: changePercent(then, now));
  }

  /// Against the end of the month three months before this one.
  ({double now, double? then, double? percent}) changeSince(GroceryItem item, int monthsAgo) {
    final now = latestPrice(item);
    final m = monthOfDay(today);
    final then = priceAt(item.id, DateTime(m.year, m.month - monthsAgo));
    return (now: now, then: then, percent: changePercent(then, now));
  }

  /// The shop it cost least at, by unit price, of the purchases that named one.
  ({String shop, double price})? cheapestShop(String itemId) {
    ({String shop, double price})? best;
    for (final p in _byItem[itemId] ?? const <GroceryPurchase>[]) {
      if (p.shop.trim().isEmpty) continue;
      if (best == null || p.price < best.price) best = (shop: p.shop.trim(), price: p.price);
    }
    return best;
  }

  /// A new month: every item with a usual quantity, at its latest price. Nothing bought.
  List<GroceryPlan> plan() => [
    for (final i in items)
      if (i.usual > 0) (item: i, quantity: i.usual, price: latestPrice(i)),
  ];

  double plannedCost(List<GroceryPlan> plan) => _m(plan.fold(0, (s, p) => s + _c(p.quantity * p.price)));

  /// Last month's budget, else what the list should cost.
  double suggestedBudget() {
    final last = current?.budget ?? 0;
    return last > 0 ? last : plannedCost(plan());
  }

  /// The shops typed before, most used first.
  List<String> get shops {
    final count = <String, int>{};
    for (final m in months) {
      for (final l in m.lines) {
        for (final p in l.purchases) {
          if (p.shop.trim().isNotEmpty) count[p.shop.trim()] = (count[p.shop.trim()] ?? 0) + 1;
        }
      }
    }
    return [...count.keys]..sort((a, b) => count[b]!.compareTo(count[a]!));
  }
}

/// "Send the list": what is still to buy, by category.
String groceryListText(GroceryMonthState m) {
  final buf = StringBuffer('Still to buy, ${Fmt.month(m.start)}:');
  final groups = GroceryMonthState.grouped(m.toBuy);
  if (groups.isEmpty) return '${buf.toString()}\n\nNothing. Everything on the list is bought.';
  for (final MapEntry(key: c, value: lines) in groups.entries) {
    buf.write('\n\n${c.label}');
    for (final l in lines) {
      buf.write('\n- ${l.name}: ${l.qty(l.left)}');
    }
  }
  return buf.toString();
}

/// The household items offered on set up: every one can be changed or removed.
const groceryStarter = <({String name, ShopUnit unit, double usual, GroceryCategory category})>[
  (name: 'Flour', unit: ShopUnit.kg, usual: 20, category: GroceryCategory.staples),
  (name: 'Rice', unit: ShopUnit.kg, usual: 5, category: GroceryCategory.staples),
  (name: 'Sugar', unit: ShopUnit.kg, usual: 3, category: GroceryCategory.staples),
  (name: 'Cooking oil', unit: ShopUnit.litre, usual: 5, category: GroceryCategory.staples),
  (name: 'Lentils', unit: ShopUnit.kg, usual: 2, category: GroceryCategory.staples),
  (name: 'Chickpeas', unit: ShopUnit.kg, usual: 1, category: GroceryCategory.staples),
  (name: 'Tea', unit: ShopUnit.pack, usual: 2, category: GroceryCategory.staples),
  (name: 'Salt', unit: ShopUnit.pack, usual: 1, category: GroceryCategory.staples),
  (name: 'Spices', unit: ShopUnit.pack, usual: 4, category: GroceryCategory.staples),
  (name: 'Onions', unit: ShopUnit.kg, usual: 5, category: GroceryCategory.produce),
  (name: 'Potatoes', unit: ShopUnit.kg, usual: 5, category: GroceryCategory.produce),
  (name: 'Tomatoes', unit: ShopUnit.kg, usual: 4, category: GroceryCategory.produce),
  (name: 'Garlic and ginger', unit: ShopUnit.kg, usual: 1, category: GroceryCategory.produce),
  (name: 'Fruit', unit: ShopUnit.kg, usual: 6, category: GroceryCategory.produce),
  (name: 'Milk', unit: ShopUnit.litre, usual: 30, category: GroceryCategory.dairy),
  (name: 'Yogurt', unit: ShopUnit.kg, usual: 4, category: GroceryCategory.dairy),
  (name: 'Eggs', unit: ShopUnit.piece, usual: 30, category: GroceryCategory.dairy),
  (name: 'Butter', unit: ShopUnit.pack, usual: 1, category: GroceryCategory.dairy),
  (name: 'Chicken', unit: ShopUnit.kg, usual: 4, category: GroceryCategory.meat),
  (name: 'Beef or mutton', unit: ShopUnit.kg, usual: 2, category: GroceryCategory.meat),
  (name: 'Dish soap', unit: ShopUnit.piece, usual: 2, category: GroceryCategory.cleaning),
  (name: 'Washing powder', unit: ShopUnit.pack, usual: 2, category: GroceryCategory.cleaning),
  (name: 'Bath soap', unit: ShopUnit.piece, usual: 4, category: GroceryCategory.cleaning),
  (name: 'Tissues', unit: ShopUnit.pack, usual: 4, category: GroceryCategory.cleaning),
];
