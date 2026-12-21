import 'dart:async';

import 'package:flutter/foundation.dart';

import '../data/models/models.dart';
import '../data/repositories/clinic_repository.dart';
import 'clinic.dart';
import 'ledger_controller.dart';

export '../data/repositories/clinic_repository.dart' show ClinicLocked, DoctorDraft, NewPerson, ServiceSetup;
export 'clinic.dart';

class ClinicController extends ChangeNotifier {
  final LedgerController ledger;
  final ClinicRepository repo;
  final String accountId;

  ClinicController(this.ledger) : repo = ClinicRepository(ledger.repo), accountId = ledger.current!.id {
    ledger.addListener(_onLedger);
  }

  bool loading = true;
  bool _writing = false;
  int _seen = -1;

  ClinicBook book = ClinicBook.empty;

  List<Account> cashBooks = const [];

  /// Each Cash In line a payment wrote: the cash book's name, whether it was deleted there, and its id.
  Map<String, (String, bool, String)> lines = const {};

  bool get canEdit => ledger.current?.id == accountId && (ledger.current?.canEdit ?? false);

  String get name => ledger.accounts.where((a) => a.id == accountId).firstOrNull?.name ?? 'Clinic';

  /// What a receipt is headed with: the clinic's own name, or the account's.
  String get issuer => clinicName(book.details, name);

  List<String> get issuerLines => clinicLines(book.details);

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
        for (final v in book.visits)
          for (final p in v.payments) ?p.entryId,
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

  VisitState? visit(String id) => book.visit(id);

  Set<String> get _books => {for (final a in cashBooks) a.id};

  Future<void> setUp(ClinicDetails details, List<DoctorDraft> doctors, List<ServiceSetup> services) =>
      _write(() => repo.setUp(accountId, details, doctors, services));

  Future<void> saveDetails(ClinicDetails d) => _write(() => repo.saveDetails(d));

  Future<ClinicDoctor> saveDoctor({String? id, required String name, required ShareKind kind, double value = 0}) =>
      _write(() => repo.saveDoctor(accountId: accountId, id: id, name: name, kind: kind, value: value));

  Future<void> setDoctorLeft(ClinicDoctor d, {required bool left}) => _write(() => repo.setDoctorLeft(d, left: left));

  Future<void> deleteDoctor(ClinicDoctor d) => _write(() => repo.deleteDoctor(d));

  Future<ClinicService> saveService({String? id, required String name, required double fee, bool shareApplies = true, ServiceKind kind = ServiceKind.other}) =>
      _write(() => repo.saveService(accountId: accountId, id: id, name: name, fee: fee, shareApplies: shareApplies, kind: kind));

  Future<void> deleteService(ClinicService s) => _write(() => repo.deleteService(s));

  Future<ClinicVisit> saveVisit({
    String? id,
    String? personId,
    NewPerson? newPerson,
    required String doctorId,
    required DateTime at,
    int? age,
    required List<ServiceDraft> lines,
    double discount = 0,
    bool free = false,
    String reason = '',
    DateTime? nextOn,
    double paidNow = 0,
    PayMethod method = PayMethod.cash,
    Account? cashBook,
  }) => _write(
    () => repo.saveVisit(
      accountId: accountId,
      id: id,
      personId: personId,
      newPerson: newPerson,
      doctorId: doctorId,
      at: at,
      age: age,
      lines: lines,
      discount: discount,
      free: free,
      reason: reason,
      nextOn: nextOn,
      paidNow: paidNow,
      method: method,
      cashBook: cashBook?.id,
    ),
  );

  Future<void> setSeen(VisitState v, {required bool seen}) => _write(() => repo.setSeen(v.visit, seen: seen));

  Future<void> setNext(VisitState v, DateTime? day) => _write(() => repo.setNext(v.visit, day));

  Future<void> deleteVisit(VisitState v) => _write(() => repo.deleteVisit(v.visit));

  Future<void> updatePerson(Person p) => _write(() => ledger.repo.updatePerson(p));

  /// Returns the receipt id.
  Future<String> receive({
    required String personId,
    required double amount,
    required DateTime at,
    PayMethod method = PayMethod.cash,
    String note = '',
    Account? cashBook,
  }) => _write(
    () => repo.receive(accountId: accountId, personId: personId, amount: amount, at: at, method: method, note: note, cashBook: cashBook?.id),
  );

  Future<void> deleteReceipt(String receiptId) => _write(() => repo.deleteReceipt(accountId, receiptId, cashBooks: _books));

  bool canTakeLine(String? entryId) {
    final line = entryId == null ? null : lines[entryId];
    return line != null && !line.$2 && cashBooks.any((a) => a.id == line.$3);
  }

  Future<ClinicCost> addCost({String? id, required String what, required double amount, required DateTime at, bool fromCash = true}) =>
      _write(() => repo.addCost(accountId: accountId, id: id, what: what, amount: amount, at: at, fromCash: fromCash));

  Future<void> deleteCost(ClinicCost c) => _write(() => repo.deleteCost(c));

  Future<ClinicPayout> payDoctor({required String doctorId, required double amount, required DateTime at, bool fromCash = true, String note = ''}) =>
      _write(() => repo.payDoctor(accountId: accountId, doctorId: doctorId, amount: amount, at: at, fromCash: fromCash, note: note));

  Future<void> deletePayout(ClinicPayout p) => _write(() => repo.deletePayout(p));

  Future<Account?> lastCashBook() async {
    final id = await repo.lastCashBook(accountId);
    return cashBooks.where((a) => a.id == id).firstOrNull;
  }

  Future<List<String>> costNames() => repo.costNames(accountId);

  Future<List<String>> reasons() => repo.reasons(accountId);
}
