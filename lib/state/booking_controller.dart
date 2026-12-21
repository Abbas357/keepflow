import 'dart:async';

import 'package:flutter/foundation.dart';

import '../data/models/models.dart';
import '../data/repositories/booking_repository.dart';
import 'bookings.dart';
import 'ledger_controller.dart';

export '../data/repositories/booking_repository.dart' show BookingFull, BookingLocked, NewPerson;
export 'bookings.dart';

class BookingController extends ChangeNotifier {
  final LedgerController ledger;
  final BookingRepository repo;
  final String accountId;

  BookingController(this.ledger) : repo = BookingRepository(ledger.repo), accountId = ledger.current!.id {
    ledger.addListener(_onLedger);
  }

  bool loading = true;
  bool _writing = false;
  int _seen = -1;

  BookingBook book = BookingBook.empty;

  List<Account> cashBooks = const [];

  /// Each Cash In line a payment wrote: the cash book's name, whether it was deleted there, and its id.
  Map<String, (String, bool, String)> lines = const {};

  bool get canEdit => ledger.current?.id == accountId && (ledger.current?.canEdit ?? false);

  String get name => ledger.accounts.where((a) => a.id == accountId).firstOrNull?.name ?? 'Bookings';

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
    book = await repo.book(accountId);
    final accounts = ledger.accounts;
    cashBooks = [
      for (final a in accounts)
        if (a.isCashBook && a.canEdit) a,
    ];
    final names = {for (final a in accounts) a.id: a.name};
    lines = {
      for (final MapEntry(key: id, value: (account, gone)) in (await ledger.repo.entryAccounts([
        for (final b in book.bookings)
          for (final p in b.payments) ?p.entryId,
      ])).entries)
        if (names[account] != null) id: (names[account]!, gone, account),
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

  BookingState? booking(String id) => book.booking(id);

  Set<String> get _books => {for (final a in cashBooks) a.id};

  Future<BookingItem> saveItem({
    String? id,
    required String name,
    required ChargeBy by,
    required double rate,
    required int quantity,
    double deposit = 0,
  }) => _write(
    () => repo.saveItem(accountId: accountId, id: id, name: name, by: by, rate: rate, quantity: quantity, deposit: deposit),
  );

  Future<void> deleteItem(BookingItem i) => _write(() => repo.deleteItem(i));

  Future<Booking> save({
    String? id,
    String? personId,
    NewPerson? newPerson,
    required DateTime starts,
    required DateTime ends,
    bool timed = false,
    String place = '',
    required List<LineDraft> lines,
    List<(String, double)> extras = const [],
    double discount = 0,
    double deposit = 0,
    String note = '',
  }) => _write(
    () => repo.save(
      accountId: accountId,
      id: id,
      personId: personId,
      newPerson: newPerson,
      starts: starts,
      ends: ends,
      timed: timed,
      place: place,
      lines: lines,
      extras: extras,
      discount: discount,
      deposit: deposit,
      note: note,
    ),
  );

  Future<void> handOver(Booking b, DateTime at) => _write(() => repo.handOver(b, at));

  Future<void> returned(
    Booking b, {
    required DateTime at,
    double late = 0,
    double damage = 0,
    String damageNote = '',
    double depositBack = 0,
    PayMethod method = PayMethod.cash,
  }) => _write(
    () => repo.returned(b, at: at, late: late, damage: damage, damageNote: damageNote, depositBack: depositBack, method: method),
  );

  Future<void> cancel(Booking b, {required DateTime at, double keep = 0, PayMethod method = PayMethod.cash}) =>
      _write(() => repo.cancel(b, at: at, keep: keep, method: method, cashBooks: _books));

  Future<void> updatePerson(Person p) => _write(() => ledger.repo.updatePerson(p));

  /// Returns the receipt id.
  Future<String> receive({
    required String bookingId,
    double payment = 0,
    double deposit = 0,
    required DateTime at,
    PayMethod method = PayMethod.cash,
    String note = '',
    Account? cashBook,
  }) => _write(() {
    final b = book.booking(bookingId);
    if (b == null || !b.live) throw StateError('This booking can no longer take a payment');
    if ((payment * 100).round() > (b.balance * 100).round()) {
      throw ArgumentError.value(payment, 'payment', 'More than the booking still owes');
    }
    return repo.receive(
      booking: b.booking,
      customer: b.name,
      payment: payment,
      deposit: deposit,
      at: at,
      method: method,
      note: note,
      cashBook: cashBook?.id,
    );
  });

  Future<void> deleteReceipt(String receiptId) => _write(() => repo.deleteReceipt(accountId, receiptId, cashBooks: _books));

  bool canTakeLine(String? entryId) {
    final line = entryId == null ? null : lines[entryId];
    return line != null && !line.$2 && cashBooks.any((a) => a.id == line.$3);
  }

  Future<Account?> lastCashBook() async {
    final id = await repo.lastCashBook(accountId);
    return cashBooks.where((a) => a.id == id).firstOrNull;
  }

  Future<List<String>> places() => repo.places(accountId);

  Future<List<String>> notes() => repo.notes(accountId);
}
