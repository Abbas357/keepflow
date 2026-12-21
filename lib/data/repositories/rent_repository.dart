import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../models/models.dart';
import 'ledger_repository.dart';

/// Nothing here writes to `entries`.
class RentRepository {
  final LedgerRepository ledger;

  RentRepository(this.ledger);

  Database get db => ledger.db;

  static const _fromAdvance = 'From the advance';

  static const _liveAccount = 'account_id IN (SELECT id FROM accounts WHERE deleted_at IS NULL)';

  static Map<String, Object?> get _gone {
    final now = isoNow();
    return {'deleted_at': now, 'updated_at': now};
  }

  Future<List<Map<String, Object?>>> _rows(String table, String? accountId, String orderBy) => db.query(
    table,
    where: 'deleted_at IS NULL AND ${accountId == null ? _liveAccount : 'account_id = ?'}',
    whereArgs: accountId == null ? null : [accountId],
    orderBy: orderBy,
  );

  Future<List<RentUnit>> units({String? accountId}) async => [
    for (final r in await _rows('rent_units', accountId, 'sort_order, name COLLATE NOCASE')) RentUnit.fromRow(r),
  ];

  Future<List<Tenancy>> tenancies({String? accountId}) async => [
    for (final r in await _rows('rent_tenancies', accountId, 'start_on, created_at')) Tenancy.fromRow(r),
  ];

  Future<List<RentChange>> changes({String? accountId}) async => [
    for (final r in await _rows('rent_changes', accountId, 'from_month, created_at')) RentChange.fromRow(r),
  ];

  /// Oldest first: the order they pay off months in.
  Future<List<RentPayment>> payments({String? accountId}) async => [
    for (final r in await _rows('rent_payments', accountId, 'occurred_at, created_at, id')) RentPayment.fromRow(r),
  ];

  Future<List<RentCost>> costs({String? accountId}) async => [
    for (final r in await _rows('rent_costs', accountId, 'occurred_at DESC, created_at DESC')) RentCost.fromRow(r),
  ];

  Future<RentUnit> addUnit({required String accountId, required String name, String address = ''}) =>
      db.transaction((txn) => _addUnit(txn, accountId, name, address));

  Future<RentUnit> _addUnit(Transaction txn, String accountId, String name, String address) async {
    final top = await txn.rawQuery(
      'SELECT MAX(sort_order) AS n FROM rent_units WHERE account_id = ? AND deleted_at IS NULL',
      [accountId],
    );
    final now = DateTime.now();
    final unit = RentUnit(
      id: LedgerRepository.newId(),
      accountId: accountId,
      name: name.trim(),
      address: address.trim(),
      sortOrder: ((top.first['n'] as num?)?.toInt() ?? -1) + 1,
      createdAt: now,
      updatedAt: now,
    );
    await txn.insert('rent_units', unit.toRow());
    return unit;
  }

  Future<void> updateUnit(RentUnit unit) =>
      db.update('rent_units', {...unit.toRow(), 'updated_at': isoNow()}, where: 'id = ?', whereArgs: [unit.id]);

  Future<void> deleteUnit(RentUnit unit) => db.transaction((txn) async {
    await txn.update('rent_units', _gone, where: 'id = ?', whereArgs: [unit.id]);
    await txn.update('rent_costs', _gone, where: 'unit_id = ? AND deleted_at IS NULL', whereArgs: [unit.id]);
    for (final r in await txn.query(
      'rent_tenancies',
      where: 'unit_id = ? AND deleted_at IS NULL',
      whereArgs: [unit.id],
    )) {
      await _deleteTenancy(txn, Tenancy.fromRow(r));
    }
  });

  Future<Tenancy> addTenancy({
    required String accountId,
    String? unitId,
    ({String name, String address})? newUnit,
    String? personId,
    ({String name, String phone})? newPerson,
    required double rent,
    required int dueDay,
    double advance = 0,
    required DateTime startOn,
    String note = '',
  }) {
    assert((unitId == null) != (newUnit == null) && (personId == null) != (newPerson == null));
    return db.transaction((txn) async {
      final unit = unitId ?? (await _addUnit(txn, accountId, newUnit!.name, newUnit.address)).id;
      final now = DateTime.now();
      var person = personId;
      if (person == null) {
        final p = Person(
          id: LedgerRepository.newId(),
          accountId: accountId,
          name: newPerson!.name.trim(),
          phone: newPerson.phone.trim(),
          createdAt: now,
          updatedAt: now,
        );
        await txn.insert('people', p.toRow());
        person = p.id;
      }
      final tenancy = Tenancy(
        id: LedgerRepository.newId(),
        accountId: accountId,
        unitId: unit,
        personId: person,
        rent: rent,
        dueDay: dueDay,
        advance: advance,
        startOn: DateTime(startOn.year, startOn.month, startOn.day),
        note: note.trim(),
        createdAt: now,
        updatedAt: now,
      );
      await txn.insert('rent_tenancies', tenancy.toRow());
      return tenancy;
    });
  }

  Future<void> updateTenancy(Tenancy t) =>
      db.update('rent_tenancies', {...t.toRow(), 'updated_at': isoNow()}, where: 'id = ?', whereArgs: [t.id]);

  /// Also removes the tenant when no other tenancy names them.
  Future<void> deleteTenancy(Tenancy t) => db.transaction((txn) => _deleteTenancy(txn, t));

  Future<void> _deleteTenancy(Transaction txn, Tenancy t) async {
    await txn.update('rent_tenancies', _gone, where: 'id = ?', whereArgs: [t.id]);
    for (final table in ['rent_changes', 'rent_payments']) {
      await txn.update(table, _gone, where: 'tenancy_id = ? AND deleted_at IS NULL', whereArgs: [t.id]);
    }
    final others = await txn.query(
      'rent_tenancies',
      columns: ['id'],
      where: 'person_id = ? AND deleted_at IS NULL',
      whereArgs: [t.personId],
      limit: 1,
    );
    if (others.isEmpty) await txn.update('people', _gone, where: 'id = ?', whereArgs: [t.personId]);
  }

  /// With [keptForRent] the advance kept also pays that much of the rent owed.
  Future<void> leave(Tenancy t, {required DateTime endOn, required String advanceBack, double keptForRent = 0}) =>
      db.transaction((txn) async {
        final left = t.copyWith(endOn: DateTime(endOn.year, endOn.month, endOn.day), advanceBack: advanceBack);
        await txn.update('rent_tenancies', {...left.toRow(), 'updated_at': isoNow()}, where: 'id = ?', whereArgs: [t.id]);
        if (keptForRent >= 0.005) {
          await txn.insert('rent_payments', _payment(t, keptForRent, endOn, _fromAdvance).toRow());
        }
      });

  /// The advance is held again, so the rent [leave] paid from it is taken back.
  Future<void> stay(Tenancy t) => db.transaction((txn) async {
    final back = t.copyWith(stay: true, advanceBack: '');
    await txn.update('rent_tenancies', {...back.toRow(), 'updated_at': isoNow()}, where: 'id = ?', whereArgs: [t.id]);
    await txn.update(
      'rent_payments',
      _gone,
      where: 'tenancy_id = ? AND note = ? AND deleted_at IS NULL',
      whereArgs: [t.id, _fromAdvance],
    );
  });

  /// A change already made from the same month is replaced.
  Future<RentChange> changeRent(Tenancy t, {required double amount, required DateTime fromMonth}) =>
      db.transaction((txn) async {
        final month = DateTime(fromMonth.year, fromMonth.month);
        await txn.update(
          'rent_changes',
          _gone,
          where: 'tenancy_id = ? AND from_month = ? AND deleted_at IS NULL',
          whereArgs: [t.id, dayCode(month)],
        );
        final now = DateTime.now();
        final change = RentChange(
          id: LedgerRepository.newId(),
          accountId: t.accountId,
          tenancyId: t.id,
          amount: amount,
          fromMonth: month,
          createdAt: now,
          updatedAt: now,
        );
        await txn.insert('rent_changes', change.toRow());
        return change;
      });

  Future<void> deleteChange(RentChange c) => db.update('rent_changes', _gone, where: 'id = ?', whereArgs: [c.id]);

  Future<RentPayment> collect(Tenancy t, {required double amount, required DateTime at, String note = ''}) async {
    final payment = _payment(t, amount, at, note);
    await db.insert('rent_payments', payment.toRow());
    return payment;
  }

  RentPayment _payment(Tenancy t, double amount, DateTime at, String note) {
    final now = DateTime.now();
    return RentPayment(
      id: LedgerRepository.newId(),
      accountId: t.accountId,
      tenancyId: t.id,
      amount: amount,
      occurredAt: at,
      note: note.trim(),
      createdBy: ledger.actor.id,
      createdAt: now,
      updatedAt: now,
    );
  }

  Future<void> deletePayment(RentPayment p) => db.update('rent_payments', _gone, where: 'id = ?', whereArgs: [p.id]);

  Future<RentCost> addCost(RentUnit unit, {required String what, required double amount, required DateTime at}) async {
    final now = DateTime.now();
    final cost = RentCost(
      id: LedgerRepository.newId(),
      accountId: unit.accountId,
      unitId: unit.id,
      what: what.trim(),
      amount: amount,
      occurredAt: at,
      createdBy: ledger.actor.id,
      createdAt: now,
      updatedAt: now,
    );
    await db.insert('rent_costs', cost.toRow());
    return cost;
  }

  Future<void> deleteCost(RentCost c) => db.update('rent_costs', _gone, where: 'id = ?', whereArgs: [c.id]);

  Future<List<String>> noteSuggestions(String accountId) => _used('rent_payments', 'note', accountId);

  Future<List<String>> costSuggestions(String accountId) => _used('rent_costs', 'what', accountId);

  Future<List<String>> _used(String table, String column, String accountId) async => [
    for (final r in await db.rawQuery(
      '''SELECT $column AS v, COUNT(*) AS n FROM $table
         WHERE account_id = ? AND deleted_at IS NULL AND $column != ''
         GROUP BY $column ORDER BY n DESC, MAX(occurred_at) DESC LIMIT 2000''',
      [accountId],
    ))
      r['v'] as String,
  ];
}
