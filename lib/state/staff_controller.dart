import 'dart:async';

import 'package:flutter/foundation.dart';

import '../data/models/models.dart';
import '../data/repositories/staff_repository.dart';
import 'ledger_controller.dart';
import 'staff.dart';

export '../data/repositories/staff_repository.dart' show StaffPay;
export 'staff.dart';

class StaffController extends ChangeNotifier {
  final LedgerController ledger;
  final StaffRepository repo;
  final String accountId;

  StaffController(this.ledger) : repo = StaffRepository(ledger.repo), accountId = ledger.current!.id {
    ledger.addListener(_onLedger);
  }

  bool loading = true;
  bool _writing = false;
  int _seen = -1;

  StaffBook book = StaffBook.empty;

  List<Person> people = const [];

  List<Account> cashBooks = const [];

  Map<String, (String, bool, String)> lines = const {};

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
    await _reload();
    loading = false;
    notifyListeners();
  }

  Future<void> _reload() async {
    _seen = ledger.revision;
    people = await ledger.repo.people(accountId: accountId);
    final adjustments = await repo.adjustments(accountId: accountId);
    final payments = await repo.payments(accountId: accountId);
    book = StaffBook.of(
      settings: (await repo.settings(accountId: accountId)).firstOrNull ?? StaffSettings(accountId: accountId),
      members: await repo.members(accountId: accountId),
      people: people,
      changes: await repo.changes(accountId: accountId),
      adjustments: adjustments,
      payments: payments,
    );
    final accounts = ledger.accounts;
    cashBooks = [
      for (final a in accounts)
        if (a.isCashBook && a.canEdit) a,
    ];
    final names = {for (final a in accounts) a.id: a.name};
    lines = {
      for (final MapEntry(key: id, value: (account, gone)) in (await ledger.repo.entryAccounts([
        for (final a in adjustments) ?a.entryId,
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

  StaffState? member(String id) => book.member(id);

  Set<String> get _books => {for (final a in cashBooks) a.id};

  List<Person> get free {
    final busy = {for (final m in book.members) if (!m.left) m.member.personId};
    return [for (final p in people) if (!busy.contains(p.id)) p];
  }

  Future<void> setPayDay(int day) => _write(() => repo.setPayDay(accountId, day));

  Future<StaffMember> addMember({
    String? personId,
    required String name,
    String phone = '',
    String role = '',
    bool daily = false,
    required double salary,
    required DateTime joinedOn,
    DateTime? payFrom,
    String note = '',
  }) => _write(
    () => repo.addMember(
      accountId: accountId,
      personId: personId,
      name: name,
      phone: phone,
      role: role,
      daily: daily,
      salary: salary,
      joinedOn: joinedOn,
      payFrom: payFrom,
      note: note,
    ),
  );

  Future<void> updateMember(StaffMember m) => _write(() => repo.updateMember(m));

  Future<void> updatePerson(Person p) => _write(() => ledger.repo.updatePerson(p));

  Future<void> deleteMember(StaffMember m) => _write(() => repo.deleteMember(m));

  Future<void> leave(StaffMember m, DateTime leftOn) => _write(() => repo.leave(m, leftOn));

  Future<void> stay(StaffMember m) => _write(() => repo.stay(m));

  Future<StaffChange> changeSalary(StaffMember m, {required double salary, required DateTime fromMonth}) =>
      _write(() => repo.changeSalary(m, salary: salary, fromMonth: fromMonth));

  Future<void> deleteChange(StaffChange c) => _write(() => repo.deleteChange(c));

  Future<StaffAdjustment> addAdjustment(
    StaffState s, {
    required StaffKind kind,
    required DateTime month,
    double amount = 0,
    double days = 0,
    double? perMonth,
    String reason = '',
    required DateTime at,
    Account? cashBook,
  }) => _write(
    () => repo.addAdjustment(
      s.member,
      name: s.name,
      kind: kind,
      month: s.countsIn(month),
      amount: amount,
      days: days,
      perMonth: perMonth,
      reason: reason,
      at: at,
      cashBook: cashBook?.id,
    ),
  );

  Future<void> deleteAdjustment(StaffAdjustment a) => _write(() => repo.deleteAdjustment(a, cashBooks: _books));

  /// Each payment counts in the month given, or the employee's last month once they left.
  Future<List<StaffPayment>> pay(List<StaffPay> pays, {required DateTime at, String note = '', Account? cashBook}) =>
      _write(() {
        final kept = [
          for (final p in pays)
            (member: p.member, name: p.name, month: member(p.member.id)?.countsIn(p.month) ?? p.month, amount: p.amount),
        ];
        return repo.pay(kept, at: at, note: note, cashBook: cashBook?.id);
      });

  Future<void> deletePayment(StaffPayment p) => _write(() => repo.deletePayment(p, cashBooks: _books));

  bool canTakeLine(String? entryId) {
    final line = entryId == null ? null : lines[entryId];
    return line != null && !line.$2 && cashBooks.any((a) => a.id == line.$3);
  }

  Future<Account?> lastCashBook() async {
    final id = await repo.lastCashBook(accountId);
    return cashBooks.where((a) => a.id == id).firstOrNull;
  }

  Future<List<String>> reasonSuggestions(StaffKind kind) => repo.reasonSuggestions(accountId, kind);

  Future<List<String>> roleSuggestions() => repo.roleSuggestions(accountId);
}
