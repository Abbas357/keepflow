import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/models/models.dart';
import '../data/repositories/shop_repository.dart';
import 'debts.dart';
import 'ledger_controller.dart';
import 'shop.dart';

export 'shop.dart';

class ScanOutcome {
  final String code;

  final ShopProduct? product;

  final ShopSale? sale;

  const ScanOutcome(this.code, {this.product, this.sale});

  bool get unknown => product == null;
}

class ShopController extends ChangeNotifier {
  final LedgerController ledger;
  final ShopRepository repo;
  final String accountId;

  ShopController(this.ledger) : repo = ShopRepository(ledger.repo), accountId = ledger.current!.id {
    ledger.addListener(_onLedger);
  }

  SharedPreferences? _prefs;
  bool loading = true;
  bool _writing = false;
  int _seen = -1;

  ShopDetails details = const ShopDetails(accountId: '');
  List<ShopCategory> categories = [];
  List<ShopProduct> products = [];
  Map<String, double> _stock = {};
  List<StockMove> _lots = [];
  List<Person> people = [];
  ShopCredit? _credit;
  DebtBook credit = DebtBook.empty;
  List<ShopSale> today = [];
  ShopStats todayStats = const ShopStats();
  ShopShift? till;

  Ticket ticket = Ticket.empty;
  List<Ticket> held = [];
  bool instantSale = false;

  String get _ticketKey => 'shop_ticket_$accountId';
  String get _heldKey => 'shop_held_$accountId';
  String get _instantKey => 'shop_instant_$accountId';

  bool get canEdit => ledger.current?.id == accountId && (ledger.current?.canEdit ?? false);

  @override
  void dispose() {
    ledger.removeListener(_onLedger);
    super.dispose();
  }

  void _onLedger() {
    if (_writing || loading || ledger.revision == _seen || ledger.current?.id != accountId) return;
    unawaited(_reload());
  }

  Future<void> load() async {
    _prefs ??= await SharedPreferences.getInstance();
    ticket = Ticket.decode(_prefs!.getString(_ticketKey));
    held = [for (final t in _prefs!.getStringList(_heldKey) ?? const <String>[]) Ticket.decode(t)]
      ..removeWhere((t) => t.isEmpty);
    instantSale = _prefs!.getBool(_instantKey) ?? false;
    await _reload();
    loading = false;
    notifyListeners();
  }

  Future<void> _reload() async {
    _seen = ledger.revision;
    final start = DateTime.now();
    final midnight = DateTime(start.year, start.month, start.day);
    details = await repo.details(accountId);
    categories = await repo.categories(accountId);
    products = await repo.products(accountId);
    _stock = await repo.stock(accountId);
    _lots = await repo.lots(accountId);
    people = await ledger.repo.people(accountId: accountId);
    if (ticket.customerId != null && person(ticket.customerId) == null) _setTicket(ticket.withCustomer(null));
    _credit = await repo.credit(accountId);
    credit = creditBook(people, _credit!);
    today = await repo.sales(accountId, from: midnight);
    todayStats = ShopStats.of(today);
    till = (await repo.shifts(accountId, limit: 1)).where((s) => s.isOpen).firstOrNull;
    notifyListeners();
  }

  /// After any write: the ledger reloads its cash book, then this.
  Future<T> _write<T>(Future<T> Function() work) async {
    _writing = true;
    try {
      final result = await work();
      await ledger.changed();
      await _reload();
      return result;
    } finally {
      _writing = false;
    }
  }

  double stockOf(String productId) => _stock[productId] ?? 0;

  StockLevel levelOf(ShopProduct p) => StockLevel.of(stockOf(p.id), p.minStock);

  ShopCategory? category(String? id) => id == null ? null : categories.where((c) => c.id == id).firstOrNull;

  ShopProduct? product(String id) => products.where((p) => p.id == id).firstOrNull;

  Person? person(String? id) => id == null ? null : people.where((p) => p.id == id).firstOrNull;

  ShopProduct? byBarcode(String code) {
    final c = code.trim();
    return c.isEmpty ? null : products.where((p) => p.barcode == c).firstOrNull;
  }

  List<ShopProduct> search(String query, {String? categoryId}) {
    final q = query.trim().toLowerCase();
    final list = [
      for (final p in products)
        if ((categoryId == null || p.categoryId == categoryId) &&
            (q.isEmpty || p.name.toLowerCase().contains(q) || p.barcode.contains(q)))
          p,
    ];
    if (q.isNotEmpty) {
      int rank(ShopProduct p) => p.barcode == q ? 0 : (p.name.toLowerCase().startsWith(q) ? 1 : 2);
      list.sort((a, b) => rank(a).compareTo(rank(b)));
    }
    return list;
  }

  List<ShopProduct> get reorder {
    final list = [
      for (final p in products)
        if (levelOf(p) != StockLevel.ok) p,
    ];
    list.sort((a, b) => (stockOf(a.id) - a.minStock).compareTo(stockOf(b.id) - b.minStock));
    return list;
  }

  List<({String productId, DateTime expiry, double quantity})> expiring({int days = 30}) {
    final limit = dayAfter(DateTime.now(), days);
    return [
      for (final e in expiringStock(_lots, _stock))
        if (!e.expiry.isAfter(limit) && product(e.productId) != null) e,
    ];
  }

  ({double cost, double value}) get stockValue {
    var cost = 0.0, value = 0.0;
    for (final p in products) {
      final q = stockOf(p.id);
      if (q <= 0) continue;
      cost += q * p.cost;
      value += q * p.price;
    }
    return (cost: cost, value: value);
  }

  Future<void> saveDetails(ShopDetails d) => _write(() => repo.saveDetails(d));

  Future<ShopCategory> addCategory(String name, int color) => _write(() => repo.addCategory(accountId, name, color));

  Future<void> updateCategory(ShopCategory c) => _write(() => repo.updateCategory(c));

  Future<void> deleteCategory(ShopCategory c) => _write(() => repo.deleteCategory(c));

  Future<ShopProduct> addProduct(ShopProduct draft, {double opening = 0, DateTime? expiry}) =>
      _write(() => repo.addProduct(draft, opening: opening, expiry: expiry));

  Future<void> updateProduct(ShopProduct p) => _write(() => repo.updateProduct(p));

  Future<void> deleteProduct(ShopProduct p) => _write(() => repo.deleteProduct(p));

  Future<void> correctStock(ShopProduct p, double counted, String reason) =>
      _write(() => repo.correct(p, change: counted - stockOf(p.id), reason: reason));

  Future<ShopPurchase> purchase({
    required List<({ShopProduct product, double quantity, double cost, DateTime? expiry})> items,
    Person? supplier,
    required double paid,
    PayMethod method = PayMethod.cash,
    String note = '',
  }) => _write(
    () => repo.purchase(accountId: accountId, items: items, supplier: supplier, paid: paid, method: method, note: note),
  );

  Future<void> undoPurchase(String id) => _write(() => repo.undoPurchase(id));

  void _setTicket(Ticket t) {
    ticket = t;
    unawaited(_prefs?.setString(_ticketKey, t.encode()));
    notifyListeners();
  }

  void addToTicket(ShopProduct p, {double quantity = 1}) => _setTicket(ticket.add(p, quantity: quantity));

  void addQuick(ShopCategory? c, double amount) => _setTicket(ticket.addQuick(c, amount));

  void setQuantity(String key, double q) => _setTicket(ticket.setQuantity(key, q));

  void setPrice(String key, double price) => _setTicket(ticket.setPrice(key, price));

  void removeLine(String key) => _setTicket(ticket.remove(key));

  void setDiscount(double value, {bool percent = false}) => _setTicket(ticket.withDiscount(value, percent: percent));

  void setWholesale(bool on) => _setTicket(ticket.withWholesale(on, product));

  void setCustomer(String? id) => _setTicket(ticket.withCustomer(id));

  void clearTicket() => _setTicket(Ticket.empty);

  void _saveHeld() => unawaited(_prefs?.setStringList(_heldKey, [for (final t in held) t.encode()]));

  void hold() {
    if (ticket.isEmpty) return;
    held = [...held, ticket.held(DateTime.now())];
    _saveHeld();
    _setTicket(Ticket.empty);
  }

  /// One in progress is held in its place.
  void resume(Ticket t) {
    held = [
      for (final h in held)
        if (!identical(h, t)) h,
    ];
    if (!ticket.isEmpty) held = [...held, ticket.held(DateTime.now())];
    _saveHeld();
    _setTicket(
      Ticket(
        lines: t.lines,
        discount: t.discount,
        percent: t.percent,
        wholesale: t.wholesale,
        customerId: t.customerId,
      ),
    );
  }

  void dropHeld(Ticket t) {
    held = [
      for (final h in held)
        if (!identical(h, t)) h,
    ];
    _saveHeld();
    notifyListeners();
  }

  void setInstantSale(bool on) {
    instantSale = on;
    unawaited(_prefs?.setBool(_instantKey, on));
    notifyListeners();
  }

  Future<ScanOutcome> scan(String code) async {
    final p = byBarcode(code);
    if (p == null) return ScanOutcome(code.trim());
    if (instantSale && canEdit) {
      final sale = await _write(() {
        final line = Ticket.empty.add(p).lines.single;
        return repo.sell(accountId: accountId, lines: [line.toSaleLine()], paid: line.total);
      });
      return ScanOutcome(code, product: p, sale: sale);
    }
    addToTicket(p);
    return ScanOutcome(code, product: p);
  }

  /// [paid] defaults to the whole total; any less is owed by the ticket's customer.
  Future<ShopSale> charge({
    PayMethod method = PayMethod.cash,
    double? paid,
    double received = 0,
    DateTime? dueOn,
    String note = '',
  }) async {
    final t = ticket;
    final sale = await _write(
      () => repo.sell(
        accountId: accountId,
        lines: [for (final l in t.lines) l.toSaleLine()],
        discount: t.discountAmount,
        paid: paid ?? t.total,
        received: received,
        method: method,
        customerId: t.customerId,
        dueOn: dueOn,
        note: note,
      ),
    );
    _setTicket(Ticket.empty);
    return sale;
  }

  Future<void> undoSale(ShopSale sale) => _write(() => repo.undoSale(sale));

  Future<void> returnItems(ShopSale sale, Map<String, double> quantities, double refund, {double? maxCredit}) =>
      _write(() => repo.returnItems(sale, quantities, refund: refund, maxCredit: maxCredit ?? double.infinity));

  Future<List<ShopSale>> sales({DateTime? from, DateTime? to, String? customerId}) =>
      repo.sales(accountId, from: from, to: to, customerId: customerId);

  Future<Person> addPerson({required String name, String phone = '', String email = ''}) =>
      _write(() => ledger.repo.addPerson(accountId: accountId, name: name, phone: phone, email: email));

  Future<void> updatePerson(Person p) => _write(() => ledger.repo.updatePerson(p));

  /// Old sales keep the person's id, shown with no name.
  Future<void> deletePerson(Person p) => _write(() => ledger.repo.deletePerson(p));

  List<ShopPayment> paymentsOf(String personId) => [
    for (final p in _credit?.payments ?? const <ShopPayment>[])
      if (p.personId == personId) p,
  ].reversed.toList();

  List<ShopPurchase> purchasesFrom(String personId) => [
    for (final p in _credit?.purchases ?? const <ShopPurchase>[])
      if (p.supplierId == personId) p,
  ].reversed.toList();

  Future<ShopPayment> pay(Person person, EntryType type, double amount, {PayMethod method = PayMethod.cash}) =>
      _write(() => repo.pay(person: person, type: type, amount: amount, method: method));

  Future<void> deletePayment(ShopPayment p) => _write(() => repo.deletePayment(p));

  Future<void> openTill(double opening) => _write(() => repo.openTill(accountId, opening));

  Future<double> expectedCash() async => till == null ? 0 : repo.expectedCash(till!);

  Future<ShopShift> closeTill(double counted, {String note = ''}) =>
      _write(() => repo.closeTill(till!, counted: counted, note: note));

  Future<List<ShopShift>> shifts() => repo.shifts(accountId);
}
