import 'dart:async';

import 'package:flutter/foundation.dart';

import '../data/models/models.dart';
import '../data/repositories/rent_repository.dart';
import 'ledger_controller.dart';
import 'rent.dart';

export 'rent.dart';

class RentController extends ChangeNotifier {
  final LedgerController ledger;
  final RentRepository repo;
  final String accountId;

  RentController(this.ledger) : repo = RentRepository(ledger.repo), accountId = ledger.current!.id {
    ledger.addListener(_onLedger);
  }

  bool loading = true;
  bool _writing = false;
  int _seen = -1;

  RentBook book = RentBook.empty;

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
    book = RentBook.of(
      units: await repo.units(accountId: accountId),
      tenancies: await repo.tenancies(accountId: accountId),
      people: people,
      changes: await repo.changes(accountId: accountId),
      payments: await repo.payments(accountId: accountId),
      costs: await repo.costs(accountId: accountId),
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

  UnitState? unit(String id) => book.unit(id);

  TenancyState? tenancy(String id) => book.tenancy(id);

  Future<RentUnit> addUnit(String name, String address) =>
      _write(() => repo.addUnit(accountId: accountId, name: name, address: address));

  Future<void> updateUnit(RentUnit unit) => _write(() => repo.updateUnit(unit));

  Future<void> deleteUnit(RentUnit unit) => _write(() => repo.deleteUnit(unit));

  Future<Tenancy> addTenancy({
    String? unitId,
    ({String name, String address})? newUnit,
    String? personId,
    ({String name, String phone})? newPerson,
    required double rent,
    required int dueDay,
    double advance = 0,
    required DateTime startOn,
    String note = '',
  }) => _write(
    () => repo.addTenancy(
      accountId: accountId,
      unitId: unitId,
      newUnit: newUnit,
      personId: personId,
      newPerson: newPerson,
      rent: rent,
      dueDay: dueDay,
      advance: advance,
      startOn: startOn,
      note: note,
    ),
  );

  Future<void> updateTenancy(Tenancy t) => _write(() => repo.updateTenancy(t));

  Future<void> updatePerson(Person p) => _write(() => ledger.repo.updatePerson(p));

  Future<void> deleteTenancy(Tenancy t) => _write(() => repo.deleteTenancy(t));

  Future<void> leave(Tenancy t, {required DateTime endOn, required String advanceBack, double keptForRent = 0}) =>
      _write(() => repo.leave(t, endOn: endOn, advanceBack: advanceBack, keptForRent: keptForRent));

  Future<void> stay(Tenancy t) => _write(() => repo.stay(t));

  Future<RentChange> changeRent(Tenancy t, {required double amount, required DateTime fromMonth}) =>
      _write(() => repo.changeRent(t, amount: amount, fromMonth: fromMonth));

  Future<void> deleteChange(RentChange c) => _write(() => repo.deleteChange(c));

  Future<RentPayment> collect(Tenancy t, {required double amount, required DateTime at, String note = ''}) =>
      _write(() => repo.collect(t, amount: amount, at: at, note: note));

  Future<void> deletePayment(RentPayment p) => _write(() => repo.deletePayment(p));

  Future<RentCost> addCost(RentUnit unit, {required String what, required double amount, required DateTime at}) =>
      _write(() => repo.addCost(unit, what: what, amount: amount, at: at));

  Future<void> deleteCost(RentCost c) => _write(() => repo.deleteCost(c));

  Future<List<String>> noteSuggestions() => repo.noteSuggestions(accountId);

  Future<List<String>> costSuggestions() => repo.costSuggestions(accountId);
}
