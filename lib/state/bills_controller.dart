import 'dart:async';

import 'package:flutter/foundation.dart';

import '../data/models/models.dart';
import '../data/repositories/bills_repository.dart';
import 'bills.dart';
import 'ledger_controller.dart';

export 'bills.dart';

class BillsController extends ChangeNotifier {
  final LedgerController ledger;
  final BillsRepository repo;
  final String accountId;

  BillsController(this.ledger) : repo = BillsRepository(ledger.repo), accountId = ledger.current!.id {
    ledger.addListener(_onLedger);
  }

  bool loading = true;
  bool _writing = false;
  int _seen = -1;

  BillsBook book = BillsBook.empty;

  List<Account> cashBooks = const [];

  /// Lines in a cash book not on this device are missing.
  Map<String, (String, bool, String)> lines = const {};

  Map<String, String> names = const {};

  bool get canEdit => ledger.current?.id == accountId && (ledger.current?.canEdit ?? false);

  bool get shared => ledger.current?.id == accountId && (ledger.current?.isShared ?? false);

  String get me => ledger.repo.actor.id;

  String nameOf(String userId) => userId == me ? 'You' : (names[userId] ?? 'Someone');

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
    final payments = await repo.payments(accountId: accountId);
    book = BillsBook.of(await repo.bills(accountId: accountId), payments);
    final accounts = ledger.accounts;
    cashBooks = [
      for (final a in accounts)
        if (a.type == AccountType.expense && a.canEdit) a,
    ];
    final names = {for (final a in accounts) a.id: a.name};
    lines = {
      for (final MapEntry(key: id, value: (account, gone)) in (await repo.entryAccounts([
        for (final p in payments) ?p.entryId,
      ])).entries)
        if (names[account] != null) id: (names[account]!, gone, account),
    };
    this.names = {
      for (final m in await ledger.repo.members(accountId))
        m.userId: m.displayName.isNotEmpty ? m.displayName : (m.email.isNotEmpty ? m.email : m.phone),
    };
    notifyListeners();
  }

  /// After any write: the ledger tells sync and reminders, then this reloads.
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

  BillState? bill(String id) => book.bill(id);

  Future<Bill> addBill(Bill bill) => _write(() => repo.addBill(bill));

  Future<void> updateBill(Bill bill) => _write(() => repo.updateBill(bill));

  Future<void> deleteBill(Bill bill) => _write(() => repo.deleteBill(bill));

  Future<void> setPaused(BillState s, bool paused) =>
      paused ? _write(() => repo.updateBill(s.bill.copyWith(pausedOn: DateTime.now()))) : _restart(s);

  Future<void> setEnded(BillState s, bool ended) =>
      ended ? _write(() => repo.updateBill(s.bill.copyWith(endedOn: DateTime.now()))) : _restart(s);

  Future<void> _restart(BillState s) {
    final (bill, skipped) = s.restarted();
    return _write(() => repo.restart(bill, skipped));
  }

  Future<BillPayment> pay({
    required Bill bill,
    required DateTime period,
    required double amount,
    required DateTime at,
    String note = '',
    Account? cashBook,
  }) => _write(() => repo.pay(bill: bill, period: period, amount: amount, at: at, note: note, cashBook: cashBook?.id));

  Future<BillPayment> skip({required Bill bill, required DateTime period}) =>
      _write(() => repo.skip(bill: bill, period: period));

  Future<void> undo(BillPayment payment) =>
      _write(() => repo.undo(payment, cashBooks: {for (final a in cashBooks) a.id}));

  bool canTakeLine(BillPayment payment) {
    final line = payment.entryId == null ? null : lines[payment.entryId!];
    return line != null && !line.$2 && cashBooks.any((a) => a.id == line.$3);
  }

  Future<Account?> lastCashBook(String billId) async {
    final id = await repo.lastCashBook(accountId: accountId, billId: billId);
    return cashBooks.where((a) => a.id == id).firstOrNull;
  }

  Future<List<String>> noteSuggestions() => repo.noteSuggestions(accountId);
}
