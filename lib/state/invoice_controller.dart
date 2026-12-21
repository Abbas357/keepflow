import 'dart:async';

import 'package:flutter/foundation.dart';

import '../data/models/models.dart';
import '../data/repositories/invoice_repository.dart';
import 'invoices.dart';
import 'ledger_controller.dart';

export '../data/repositories/invoice_repository.dart' show InvoiceLineDraft, InvoiceLocked, NewPerson;
export 'invoices.dart';

class InvoiceController extends ChangeNotifier {
  final LedgerController ledger;
  final InvoiceRepository repo;
  final String accountId;

  InvoiceController(this.ledger) : repo = InvoiceRepository(ledger.repo), accountId = ledger.current!.id {
    ledger.addListener(_onLedger);
  }

  bool loading = true;
  bool _writing = false;
  int _seen = -1;

  InvoiceBook book = InvoiceBook.empty;

  List<Account> cashBooks = const [];

  /// Each Cash In line a payment wrote: the cash book's name, whether it was deleted there, and its id.
  Map<String, (String, bool, String)> lines = const {};

  bool get canEdit => ledger.current?.id == accountId && (ledger.current?.canEdit ?? false);

  String get name => ledger.accounts.where((a) => a.id == accountId).firstOrNull?.name ?? 'Invoices';

  /// The name at the top of an invoice: the business set here, else the account's name.
  String get business => book.settings.name.trim().isEmpty ? name : book.settings.name.trim();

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
    final payments = await repo.payments(accountId);
    book = InvoiceBook.of(
      settings: await repo.settings(accountId),
      invoices: await repo.invoices(accountId),
      lines: await repo.lines(accountId),
      payments: payments,
      people: await ledger.repo.people(accountId: accountId),
      items: await repo.items(accountId),
    );
    final accounts = ledger.accounts;
    cashBooks = [
      for (final a in accounts)
        if (a.isCashBook && a.canEdit) a,
    ];
    final names = {for (final a in accounts) a.id: a.name};
    lines = {
      for (final MapEntry(key: id, value: (account, gone)) in (await ledger.repo.entryAccounts([
        for (final p in payments) ?p.entryId,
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

  InvoiceState? invoice(String id) => book.invoice(id);

  Set<String> get _books => {for (final a in cashBooks) a.id};

  Future<void> saveSettings(InvoiceSettings s) => _write(() => repo.saveSettings(s));

  Future<InvoiceItem> saveItem({String? id, required String name, required double price}) =>
      _write(() => repo.saveItem(accountId: accountId, id: id, name: name, price: price));

  Future<void> deleteItem(InvoiceItem i) => _write(() => repo.deleteItem(i));

  Future<Invoice> save({
    String? id,
    String? personId,
    NewPerson? newPerson,
    required DateTime issuedOn,
    required DateTime dueOn,
    required List<InvoiceLineDraft> lines,
    double discount = 0,
    DiscountKind discountKind = DiscountKind.amount,
    double taxPercent = 0,
    String note = '',
    bool issue = false,
  }) => _write(
    () => repo.save(
      accountId: accountId,
      id: id,
      personId: personId,
      newPerson: newPerson,
      issuedOn: issuedOn,
      dueOn: dueOn,
      lines: lines,
      discount: discount,
      discountKind: discountKind,
      taxPercent: taxPercent,
      note: note,
      issue: issue,
    ),
  );

  Future<Invoice> issue(Invoice i) => _write(() => repo.issue(i));

  Future<Invoice> renumber(Invoice i) => _write(() => repo.renumber(i));

  Future<void> cancel(Invoice i) => _write(() => repo.cancel(i));

  Future<void> deleteEstimate(Invoice i) => _write(() => repo.deleteEstimate(i));

  Future<void> updatePerson(Person p) => _write(() => ledger.repo.updatePerson(p));

  /// [amount] from the customer of [invoiceId] pays that invoice, else their oldest first. Returns the receipt id.
  Future<String> receive({
    required String personId,
    String? invoiceId,
    required double amount,
    required DateTime at,
    PayMethod method = PayMethod.cash,
    String note = '',
    Account? cashBook,
  }) => _write(() {
    final parts = invoiceId == null ? book.allocate(personId, amount) : _onOne(invoiceId, amount);
    return repo.receive(
      accountId: accountId,
      customer: book.customer(personId)?.person.name ?? '',
      parts: [for (final (i, a) in parts) (i.invoice, a)],
      at: at,
      method: method,
      note: note,
      cashBook: cashBook?.id,
    );
  });

  List<(InvoiceState, double)> _onOne(String invoiceId, double amount) {
    final i = book.invoice(invoiceId);
    if (i == null || !i.counts) throw StateError('This invoice can no longer take a payment');
    if ((amount * 100).round() > (i.balance * 100).round()) {
      throw ArgumentError.value(amount, 'amount', 'More than the invoice still owes');
    }
    return [(i, amount)];
  }

  Future<void> deleteReceipt(String receiptId) => _write(() => repo.deleteReceipt(accountId, receiptId, cashBooks: _books));

  bool canTakeLine(String? entryId) {
    final line = entryId == null ? null : lines[entryId];
    return line != null && !line.$2 && cashBooks.any((a) => a.id == line.$3);
  }

  Future<Account?> lastCashBook() async {
    final id = await repo.lastCashBook(accountId);
    return cashBooks.where((a) => a.id == id).firstOrNull;
  }

  Future<Map<String, double>> usedLines() => repo.usedLines(accountId);

  Future<List<String>> notes() => repo.notes(accountId);
}
