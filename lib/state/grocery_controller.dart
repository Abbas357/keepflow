import 'dart:async';

import 'package:flutter/foundation.dart';

import '../data/models/models.dart';
import '../data/repositories/grocery_repository.dart';
import '../data/repositories/ledger_repository.dart';
import 'grocery.dart';
import 'ledger_controller.dart';

export '../data/repositories/grocery_repository.dart' show GroceryOneOff, GroceryPlan;
export 'grocery.dart';

typedef GroceryItemDraft = ({String name, ShopUnit unit, double usual, GroceryCategory category, double price});

class GroceryController extends ChangeNotifier {
  final LedgerController ledger;
  final GroceryRepository repo;
  final String accountId;

  GroceryController(this.ledger) : repo = GroceryRepository(ledger.repo), accountId = ledger.current!.id {
    ledger.addListener(_onLedger);
  }

  bool loading = true;
  bool _writing = false;
  int _seen = -1;

  GroceryBook book = GroceryBook.empty;

  List<Account> cashBooks = const [];

  /// Each Cash Out line a trip wrote: the cash book's name, whether it was deleted there, and its id.
  Map<String, (String, bool, String)> lines = const {};

  bool get canEdit => ledger.current?.id == accountId && (ledger.current?.canEdit ?? false);

  String get name => ledger.accounts.where((a) => a.id == accountId).firstOrNull?.name ?? 'Grocery';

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
    await _reload();
    loading = false;
    notifyListeners();
  }

  Future<void> _reload() async {
    _seen = ledger.revision;
    final purchases = await repo.purchases(accountId);
    book = GroceryBook.of(
      items: await repo.items(accountId),
      months: await repo.months(accountId),
      lines: await repo.lines(accountId),
      purchases: purchases,
    );
    final accounts = ledger.accounts;
    cashBooks = [
      for (final a in accounts)
        if (a.isCashBook && a.canEdit) a,
    ];
    final names = {for (final a in accounts) a.id: a.name};
    lines = {
      for (final MapEntry(key: id, value: (account, gone)) in (await ledger.repo.entryAccounts([
        for (final p in purchases) ?p.entryId,
      ])).entries)
        if (names[account] != null) id: (names[account]!, gone, account),
    };
    notifyListeners();
  }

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

  Set<String> get _books => {for (final a in cashBooks) a.id};

  /// New items, and on the current month's list too when one is started.
  Future<void> addItems(List<GroceryItemDraft> drafts, {bool toMonth = true, bool starter = false}) =>
      _write(() => repo.addItems(accountId, drafts, alsoInMonth: toMonth ? book.current?.id : null, starter: starter));

  Future<void> updateItem(GroceryItem old, GroceryItemDraft d) =>
      _write(() => repo.updateItem(old, name: d.name, unit: d.unit, usual: d.usual, category: d.category, price: d.price));

  Future<void> deleteItem(GroceryItem item) => _write(() => repo.deleteItem(item, monthId: book.current?.id));

  Future<GroceryMonth> startMonth(DateTime month, {required double budget}) =>
      _write(() => repo.startMonth(accountId, month, budget: budget, plan: book.plan()));

  Future<void> setBudget(GroceryMonthState m, double budget) => _write(() => repo.setBudget(m.month, budget));

  Future<String> addToMonth({GroceryItem? item, GroceryOneOff? oneOff, required double quantity, required double price}) {
    final m = book.current;
    if (m == null) throw StateError('Start a month first');
    return _write(() => repo.addToMonth(accountId, m.id, item: item, oneOff: oneOff, quantity: quantity, price: price));
  }

  Future<void> setPlanned(GroceryLineState l, double quantity) => _write(() => repo.setPlanned(l.line, quantity));

  Future<void> removeLine(GroceryLineState l) => _write(() => repo.removeLine(l.line));

  /// On [line], else on [item]'s line, else an extra. With [cashBook] the trip is recorded at once.
  Future<GroceryPurchase> buy({
    GroceryLineState? line,
    GroceryItem? item,
    GroceryOneOff? extra,
    required double quantity,
    required double price,
    required DateTime on,
    String shop = '',
    String? tripId,
    Account? cashBook,
  }) {
    final m = book.current;
    if (m == null) throw StateError('Start a month first');
    return _write(
      () => repo.buy(
        accountId: accountId,
        monthId: line?.line.monthId ?? m.id,
        lineId: line?.id,
        item: item,
        extra: extra,
        quantity: quantity,
        price: price,
        on: on,
        shop: shop,
        tripId: tripId,
        cashBook: cashBook?.id,
      ),
    );
  }

  Future<void> finishTrip(String tripId, Account cashBook) => _write(() => repo.finishTrip(tripId, cashBook.id));

  Future<void> undo(GroceryPurchase p) => _write(() => repo.undo(p, cashBooks: _books));

  /// The trip's purchases, for its running total.
  List<GroceryPurchase> trip(String tripId) => [
    for (final m in book.months)
      for (final l in m.lines)
        for (final p in l.purchases)
          if (p.tripId == tripId) p,
  ];

  Future<Account?> lastCashBook() async {
    final id = await repo.lastCashBook(accountId);
    return cashBooks.where((a) => a.id == id).firstOrNull;
  }

  static String newTrip() => LedgerRepository.newId();
}
