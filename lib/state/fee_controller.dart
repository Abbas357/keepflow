import 'dart:async';

import 'package:flutter/foundation.dart';

import '../data/models/models.dart';
import '../data/repositories/fee_repository.dart';
import 'fees.dart';
import 'ledger_controller.dart';

export '../data/repositories/fee_repository.dart' show MemberPerson;
export 'fees.dart';

class FeeController extends ChangeNotifier {
  final LedgerController ledger;
  final FeeRepository repo;
  final String accountId;

  FeeController(this.ledger) : repo = FeeRepository(ledger.repo), accountId = ledger.current!.id {
    ledger.addListener(_onLedger);
  }

  bool loading = true;
  bool _writing = false;
  int _seen = -1;

  FeeBook book = FeeBook.empty;

  List<Person> people = const [];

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
    book = FeeBook.of(
      groups: await repo.groups(accountId: accountId),
      members: await repo.members(accountId: accountId),
      people: people,
      changes: await repo.changes(accountId: accountId),
      charges: await repo.charges(accountId: accountId),
      payments: await repo.payments(accountId: accountId),
    );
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

  MemberState? member(String id) => book.member(id);

  FeeGroup? group(String id) => book.group(id);

  List<Person> get free {
    final busy = {for (final m in book.members) if (!m.left) m.member.personId};
    return [for (final p in people) if (!busy.contains(p.id)) p];
  }

  Future<FeeGroup> addGroup(String name, double fee, int dueDay) =>
      _write(() => repo.addGroup(accountId: accountId, name: name, fee: fee, dueDay: dueDay));

  Future<void> updateGroup(FeeGroup g) => _write(() => repo.updateGroup(g));

  Future<void> deleteGroup(FeeGroup g) => _write(() => repo.deleteGroup(g));

  Future<FeeChange> changeGroupFee(FeeGroup g, {required double amount, required DateTime fromMonth}) =>
      _write(() => repo.changeGroupFee(g, amount: amount, fromMonth: fromMonth));

  Future<List<FeeMember>> addMembers({
    String? groupId,
    ({String name, double fee, int dueDay})? newGroup,
    required List<MemberPerson> people,
    double? fee,
    required DateTime joinedOn,
    String note = '',
  }) => _write(
    () => repo.addMembers(
      accountId: accountId,
      groupId: groupId,
      newGroup: newGroup,
      people: people,
      fee: fee,
      joinedOn: joinedOn,
      note: note,
    ),
  );

  Future<void> updateMember(FeeMember m) => _write(() => repo.updateMember(m));

  Future<void> updatePerson(Person p) => _write(() => ledger.repo.updatePerson(p));

  Future<void> deleteMember(FeeMember m) => _write(() => repo.deleteMember(m));

  Future<void> leave(FeeMember m, DateTime leftOn) => _write(() => repo.leave(m, leftOn));

  Future<void> stay(FeeMember m) => _write(() => repo.stay(m));

  Future<FeeChange> changeFee(FeeMember m, {required double? amount, required DateTime fromMonth}) =>
      _write(() => repo.changeFee(m, amount: amount, fromMonth: fromMonth));

  Future<FeeChange> move(FeeMember m, {required String groupId, required DateTime fromMonth}) =>
      _write(() => repo.move(m, groupId: groupId, fromMonth: fromMonth));

  Future<void> deleteChange(FeeChange c) => _write(() => repo.deleteChange(c));

  Future<FeeCharge> addCharge(FeeMember m, {required String what, required double amount, required DateTime dueOn}) =>
      _write(() => repo.addCharge(m, what: what, amount: amount, dueOn: dueOn));

  Future<List<FeeCharge>> addCharges(
    List<FeeMember> members, {
    required String what,
    required double amount,
    required DateTime dueOn,
  }) => _write(() => repo.addCharges(members, what: what, amount: amount, dueOn: dueOn));

  Future<void> deleteCharge(FeeCharge c) => _write(() => repo.deleteCharge(c));

  Future<String?> collect(
    FeeMember m, {
    required double months,
    List<(String, double)> charges = const [],
    required DateTime at,
    String note = '',
  }) => _write(() async {
    final rows = await repo.collect(m, months: months, charges: charges, at: at, note: note);
    return rows.firstOrNull?.receiptId;
  });

  Future<void> deleteReceipt(String receiptId) => _write(() => repo.deleteReceipt(receiptId));

  Future<List<String>> noteSuggestions() => repo.noteSuggestions(accountId);

  Future<List<String>> chargeSuggestions() => repo.chargeSuggestions(accountId);
}
