import 'dart:convert';

import '../core/utils/formatters.dart';
import '../data/models/models.dart';
import '../data/repositories/ledger_repository.dart';
import '../data/repositories/shop_repository.dart';
import '../services/reminders.dart';
import 'debts.dart';

/// Amounts closer than this are the same amount.
const _cent = 0.005;

class TicketLine {
  /// The product's id, or `quick:<n>` for a quick sale by category.
  final String key;
  final String? productId;
  final String? categoryId;
  final String name;
  final ShopUnit unit;
  final double price;
  final double cost;
  final double quantity;

  const TicketLine({
    required this.key,
    this.productId,
    this.categoryId,
    required this.name,
    this.unit = ShopUnit.piece,
    required this.price,
    this.cost = 0,
    this.quantity = 1,
  });

  double get total => price * quantity;

  TicketLine copyWith({double? quantity, double? price}) => TicketLine(
    key: key,
    productId: productId,
    categoryId: categoryId,
    name: name,
    unit: unit,
    price: price ?? this.price,
    cost: cost,
    quantity: quantity ?? this.quantity,
  );

  SaleLine toSaleLine() => SaleLine(
    id: '',
    saleId: '',
    productId: productId,
    categoryId: categoryId,
    name: name,
    unit: unit,
    quantity: quantity,
    price: price,
    cost: cost,
  );

  Map<String, Object?> toJson() => {
    'key': key,
    'product': productId,
    'category': categoryId,
    'name': name,
    'unit': unit.name,
    'price': price,
    'cost': cost,
    'qty': quantity,
  };

  factory TicketLine.fromJson(Map<String, Object?> j) => TicketLine(
    key: j['key'] as String,
    productId: j['product'] as String?,
    categoryId: j['category'] as String?,
    name: j['name'] as String,
    unit: ShopUnit.parse(j['unit'] as String?),
    price: (j['price'] as num).toDouble(),
    cost: (j['cost'] as num? ?? 0).toDouble(),
    quantity: (j['qty'] as num).toDouble(),
  );
}

/// Kept on the device, so it survives a refresh or the app being closed.
class Ticket {
  final List<TicketLine> lines;

  final double discount;
  final bool percent;

  final bool wholesale;
  final String? customerId;

  final DateTime? heldAt;

  const Ticket({
    this.lines = const [],
    this.discount = 0,
    this.percent = false,
    this.wholesale = false,
    this.customerId,
    this.heldAt,
  });

  static const empty = Ticket();

  bool get isEmpty => lines.isEmpty;
  double get subtotal => lines.fold(0, (s, l) => s + l.total);

  double get discountAmount {
    final d = percent ? subtotal * discount.clamp(0, 100) / 100 : discount;
    return d.clamp(0, subtotal).toDouble();
  }

  double get total => subtotal - discountAmount;

  /// A line sold by weight counts as one item.
  double get itemCount => lines.fold(0, (s, l) => s + (l.unit.loose ? 1 : l.quantity));

  TicketLine? line(String key) => lines.where((l) => l.key == key).firstOrNull;

  Ticket _with(List<TicketLine> lines) => Ticket(
    lines: lines,
    discount: discount,
    percent: percent,
    wholesale: wholesale,
    customerId: customerId,
    heldAt: heldAt,
  );

  /// Scanning twice makes one line of two.
  Ticket add(ShopProduct p, {double quantity = 1}) {
    final existing = line(p.id);
    if (existing != null) {
      return _with([for (final l in lines) l.key == p.id ? l.copyWith(quantity: _round(l.quantity + quantity)) : l]);
    }
    return _with([
      ...lines,
      TicketLine(
        key: p.id,
        productId: p.id,
        categoryId: p.categoryId,
        name: p.name,
        unit: p.unit,
        price: p.priceFor(wholesale: wholesale),
        cost: p.cost,
        quantity: quantity,
      ),
    ]);
  }

  Ticket addQuick(ShopCategory? c, double amount) {
    var n = lines.length + 1;
    while (line('quick:$n') != null) {
      n++;
    }
    return _with([...lines, TicketLine(key: 'quick:$n', categoryId: c?.id, name: c?.name ?? 'Item', price: amount)]);
  }

  /// Zero or less takes the line off.
  Ticket setQuantity(String key, double quantity) => _with([
    for (final l in lines)
      if (l.key != key) l else if (quantity > 0) l.copyWith(quantity: _round(quantity)),
  ]);

  Ticket setPrice(String key, double price) =>
      _with([for (final l in lines) l.key == key ? l.copyWith(price: price) : l]);

  Ticket remove(String key) => _with([
    for (final l in lines)
      if (l.key != key) l,
  ]);

  Ticket withDiscount(double value, {bool percent = false}) => Ticket(
    lines: lines,
    discount: value < 0 ? 0 : value,
    percent: percent,
    wholesale: wholesale,
    customerId: customerId,
    heldAt: heldAt,
  );

  Ticket withWholesale(bool on, ShopProduct? Function(String id) product) => Ticket(
    lines: [
      for (final l in lines)
        if (l.productId != null && product(l.productId!) != null)
          l.copyWith(price: product(l.productId!)!.priceFor(wholesale: on))
        else
          l,
    ],
    discount: discount,
    percent: percent,
    wholesale: on,
    customerId: customerId,
    heldAt: heldAt,
  );

  Ticket withCustomer(String? id) =>
      Ticket(lines: lines, discount: discount, percent: percent, wholesale: wholesale, customerId: id, heldAt: heldAt);

  Ticket held(DateTime at) => Ticket(
    lines: lines,
    discount: discount,
    percent: percent,
    wholesale: wholesale,
    customerId: customerId,
    heldAt: at,
  );

  Map<String, Object?> toJson() => {
    'lines': [for (final l in lines) l.toJson()],
    'discount': discount,
    'percent': percent,
    'wholesale': wholesale,
    'customer': customerId,
    'held': heldAt?.toIso8601String(),
  };

  String encode() => jsonEncode(toJson());

  /// An empty ticket when [text] cannot be read.
  static Ticket decode(String? text) {
    if (text == null || text.isEmpty) return empty;
    try {
      final j = (jsonDecode(text) as Map).cast<String, Object?>();
      return Ticket(
        lines: [for (final l in j['lines'] as List) TicketLine.fromJson((l as Map).cast<String, Object?>())],
        discount: (j['discount'] as num? ?? 0).toDouble(),
        percent: j['percent'] == true,
        wholesale: j['wholesale'] == true,
        customerId: j['customer'] as String?,
        heldAt: j['held'] == null ? null : DateTime.tryParse(j['held'] as String),
      );
    } catch (_) {
      return empty;
    }
  }
}

double _round(double q) => (q * 1000).roundToDouble() / 1000;

double quantityFor(double amount, double price) => price <= 0 ? 0 : _round(amount / price);

enum StockLevel {
  ok('In stock'),
  low('Low stock'),
  out('Out of stock');

  final String label;
  const StockLevel(this.label);

  /// At or under the minimum is low; at zero or less, out.
  static StockLevel of(double stock, double minimum) {
    if (stock <= _cent) return out;
    if (stock <= minimum + _cent) return low;
    return ok;
  }
}

typedef BestSeller = ({String name, String? productId, double quantity, ShopUnit unit, double revenue});

class ShopStats {
  final double sales;
  final int count;
  final double profit;
  final double discounts;
  final double refunds;

  /// Sold with no cost price, so all of it counts as profit.
  final double uncosted;

  final double onCredit;
  final Map<String?, double> byCategory;
  final List<BestSeller> best;

  final Map<PayMethod, double> byMethod;

  final List<double> byHour;

  final Map<String, (int, double)> byStaff;

  const ShopStats({
    this.sales = 0,
    this.count = 0,
    this.profit = 0,
    this.discounts = 0,
    this.refunds = 0,
    this.uncosted = 0,
    this.onCredit = 0,
    this.byCategory = const {},
    this.best = const [],
    this.byMethod = const {},
    this.byHour = const [],
    this.byStaff = const {},
  });

  double get average => count == 0 ? 0 : sales / count;

  static ShopStats of(List<ShopSale> sales) {
    var total = 0.0, profit = 0.0, discounts = 0.0, refunds = 0.0, credit = 0.0, uncosted = 0.0;
    final byCategory = <String?, double>{};
    final best = <String, BestSeller>{};
    final byMethod = <PayMethod, double>{};
    final byHour = List<double>.filled(24, 0);
    final byStaff = <String, (int, double)>{};
    for (final s in sales) {
      final net = s.total - s.refunded;
      total += net;
      discounts += s.discount;
      refunds += s.refunded;
      profit += s.total - s.cost - (s.refunded - s.returnedCost);
      if (s.onCredit) credit += s.owed;
      if (s.paid >= _cent) byMethod[s.method] = (byMethod[s.method] ?? 0) + s.paid;
      byHour[s.occurredAt.hour] += net;
      final staff = byStaff[s.createdBy] ?? (0, 0.0);
      byStaff[s.createdBy] = (staff.$1 + 1, staff.$2 + net);
      final share = s.subtotal <= 0 ? 0.0 : s.total / s.subtotal;
      for (final l in s.lines) {
        final revenue = l.total * share;
        if (l.cost < _cent) uncosted += revenue;
        byCategory[l.categoryId] = (byCategory[l.categoryId] ?? 0) + revenue;
        final key = l.productId ?? 'name:${l.name}';
        final b = best[key];
        best[key] = (
          name: l.name,
          productId: l.productId,
          quantity: (b?.quantity ?? 0) + l.quantity,
          unit: l.unit,
          revenue: (b?.revenue ?? 0) + revenue,
        );
      }
    }
    final ranked = best.values.toList()..sort((a, b) => b.revenue.compareTo(a.revenue));
    return ShopStats(
      sales: total,
      count: sales.length,
      profit: profit,
      discounts: discounts,
      refunds: refunds,
      uncosted: uncosted,
      onCredit: credit,
      byCategory: byCategory,
      best: ranked,
      byMethod: byMethod,
      byHour: byHour,
      byStaff: byStaff,
    );
  }
}

/// Sales by day, or by month when [months]; a day or month with no sale is left out.
Map<DateTime, ShopStats> statsBy(List<ShopSale> sales, {bool months = false}) {
  final groups = <DateTime, List<ShopSale>>{};
  for (final s in sales) {
    final d = s.occurredAt;
    (groups[months ? DateTime(d.year, d.month) : DateTime(d.year, d.month, d.day)] ??= []).add(s);
  }
  final keys = groups.keys.toList()..sort();
  return {for (final k in keys) k: ShopStats.of(groups[k]!)};
}

/// Built from the shop's own rows; nothing is written to `debt_entries`. A credit sale is a give, stock bought on credit a take.
DebtBook creditBook(List<Person> people, ShopCredit c, {DateTime? now}) {
  DebtEntry line(
    String id,
    String accountId,
    String person,
    DebtKind kind,
    EntryType type,
    double amount,
    DateTime at, {
    DateTime? due,
    String note = '',
  }) => DebtEntry(
    id: id,
    accountId: accountId,
    personId: person,
    kind: kind,
    type: type,
    amount: amount,
    note: note,
    occurredAt: at,
    dueOn: due,
    createdAt: at,
    updatedAt: at,
  );
  final entries = <DebtEntry>[
    for (final s in c.sales)
      if (s.onCredit)
        line(
          s.id,
          s.accountId,
          s.customerId!,
          DebtKind.give,
          EntryType.cashOut,
          s.owed,
          s.occurredAt,
          due: s.dueOn,
          note: 'Sale ${s.number}',
        ),
    for (final p in c.purchases)
      if (p.owed >= _cent)
        line(
          p.id,
          p.accountId,
          p.supplierId!,
          DebtKind.take,
          EntryType.cashIn,
          p.owed,
          p.occurredAt,
          note: 'Stock bought',
        ),
    for (final p in c.payments)
      line(p.id, p.accountId, p.personId, DebtKind.settle, p.type, p.amount, p.occurredAt, note: p.method.label),
    for (final (m, customer) in c.returnCredits)
      line(m.id, m.accountId, customer, DebtKind.settle, EntryType.cashIn, m.credited, m.occurredAt, note: 'Returned'),
  ]..sort((a, b) => a.occurredAt.compareTo(b.occurredAt));
  return DebtBook.of(people, entries, now: now);
}

/// The oldest stock counts as sold first.
List<({String productId, DateTime expiry, double quantity})> expiringStock(
  List<StockMove> lots,
  Map<String, double> stock,
) {
  final left = Map<String, double>.of(stock);
  final out = <({String productId, DateTime expiry, double quantity})>[];
  for (final lot in lots) {
    final have = left[lot.productId] ?? 0;
    if (have <= _cent) continue;
    final take = have < lot.quantity ? have : lot.quantity;
    left[lot.productId] = have - take;
    if (lot.expiryOn != null) out.add((productId: lot.productId, expiry: lot.expiryOn!, quantity: take));
  }
  out.sort((a, b) => a.expiry.compareTo(b.expiry));
  return out;
}

Future<List<DueItem>> shopDue(LedgerRepository repo) async {
  final shops = [
    for (final a in await repo.accounts())
      if (a.type == AccountType.shop && a.canEdit) a,
  ];
  final shop = ShopRepository(repo);
  return [
    for (final a in shops)
      for (final p in creditBook(await repo.people(accountId: a.id), await shop.credit(a.id)).people)
        for (final lot in p.open)
          if (lot.dueOn != null)
            DueItem(
              key: 'shop:${lot.entry.id}',
              due: lot.dueOn!,
              title: a.name,
              say: (days) => debtReminderText(
                person: p.person.name,
                amount: Fmt.money(lot.remaining),
                theyOwe: p.theyOwe,
                days: days,
              ),
            ),
  ];
}

/// EAN-13 starting with 2, the range kept for a shop's own use, so it never matches a maker's code.
String inStoreBarcode(int seed) {
  final body = '2${(seed % 100000000000).toString().padLeft(11, '0')}';
  return '$body${_eanCheck(body)}';
}

int _eanCheck(String twelve) {
  var sum = 0;
  for (var i = 0; i < 12; i++) {
    sum += int.parse(twelve[i]) * (i.isEven ? 1 : 3);
  }
  return (10 - sum % 10) % 10;
}

bool isEan13(String code) =>
    RegExp(r'^\d{13}$').hasMatch(code) && _eanCheck(code.substring(0, 12)) == int.parse(code[12]);

String receiptText({required String shopName, required ShopDetails details, required ShopSale sale, String? customer}) {
  final b = StringBuffer()
    ..writeln(shopName)
    ..writeln('Receipt ${sale.number}, ${Fmt.stamp(sale.occurredAt)}');
  if (customer != null) b.writeln('Customer: $customer');
  b.writeln();
  for (final l in sale.lines) {
    b.writeln('${l.name}: ${qtyText(l.quantity)} x ${Fmt.money(l.price)} = ${Fmt.money(l.total)}');
  }
  b.writeln();
  if (sale.discount > 0) b.writeln('Discount: -${Fmt.money(sale.discount)}');
  b.writeln('Total: ${Fmt.money(sale.total)}');
  if (sale.paid > 0) b.writeln('Paid by ${sale.method.label.toLowerCase()}: ${Fmt.money(sale.paid)}');
  if (sale.onCredit) {
    b.writeln('On credit: ${Fmt.money(sale.owed)}${sale.dueOn == null ? '' : ', due ${Fmt.dayShort(sale.dueOn!)}'}');
  }
  if (sale.refunded > 0) b.writeln('Returned: -${Fmt.money(sale.refunded)}');
  b
    ..writeln()
    ..write(details.footer.isEmpty ? 'Thank you' : details.footer);
  return b.toString();
}
