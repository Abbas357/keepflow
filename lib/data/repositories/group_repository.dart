import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../models/models.dart';
import 'ledger_repository.dart';

/// Nothing here writes to `entries`.
class GroupRepository {
  final LedgerRepository ledger;

  GroupRepository(this.ledger);

  Database get db => ledger.db;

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

  Future<List<GroupMember>> members({String? accountId}) async => [
    for (final r in await _rows('group_members', accountId, 'sort_order, created_at')) GroupMember.fromRow(r),
  ];

  Future<List<GroupExpense>> expenses({String? accountId}) async => [
    for (final r in await _rows('group_expenses', accountId, 'occurred_at DESC, created_at DESC'))
      GroupExpense.fromRow(r),
  ];

  Future<List<GroupPart>> payers({String? accountId}) async => [
    for (final r in await _rows('group_expense_payers', accountId, 'created_at, id')) GroupPart.fromRow(r),
  ];

  Future<List<GroupPart>> shares({String? accountId}) async => [
    for (final r in await _rows('group_expense_shares', accountId, 'created_at, id')) GroupPart.fromRow(r),
  ];

  Future<List<GroupSettlement>> settlements({String? accountId}) async => [
    for (final r in await _rows('group_settlements', accountId, 'occurred_at DESC, created_at DESC'))
      GroupSettlement.fromRow(r),
  ];

  Future<void> addPeople(String accountId, List<({Person person, bool isNew, String? userId})> people) =>
      db.transaction((txn) async {
        final top = await txn.rawQuery(
          'SELECT MAX(sort_order) AS n FROM group_members WHERE account_id = ? AND deleted_at IS NULL',
          [accountId],
        );
        var sort = (top.first['n'] as num?)?.toInt() ?? -1;
        final now = DateTime.now();
        for (final p in people) {
          if (p.isNew) await txn.insert('people', p.person.toRow());
          if (p.userId != null) {
            await txn.update(
              'group_members',
              {'user_id': null, 'updated_at': isoNow()},
              where: 'account_id = ? AND user_id = ?',
              whereArgs: [accountId, p.userId],
            );
          }
          final m = GroupMember(
            accountId: accountId,
            personId: p.person.id,
            userId: p.userId,
            sortOrder: ++sort,
            createdAt: now,
            updatedAt: now,
          );
          final row = {...m.toRow(), 'deleted_at': null};
          final changed = await txn.update('group_members', row, where: 'id = ?', whereArgs: [m.id]);
          if (changed == 0) await txn.insert('group_members', row);
        }
      });

  Future<void> setLeft(GroupMember m, DateTime? on) => db.update(
    'group_members',
    {'left_on': on == null ? null : dayCode(on), 'updated_at': isoNow()},
    where: 'id = ?',
    whereArgs: [m.id],
  );

  Future<void> link(String accountId, String personId, String userId) => db.transaction((txn) async {
    final now = isoNow();
    await txn.update(
      'group_members',
      {'user_id': null, 'updated_at': now},
      where: 'account_id = ? AND user_id = ? AND id != ?',
      whereArgs: [accountId, userId, personId],
    );
    await txn.update('group_members', {'user_id': userId, 'updated_at': now}, where: 'id = ?', whereArgs: [personId]);
  });

  /// Only for someone with no expenses or payments.
  Future<void> remove(GroupMember m) => db.transaction((txn) async {
    await txn.update('group_members', _gone, where: 'id = ?', whereArgs: [m.id]);
    await txn.update('people', _gone, where: 'id = ?', whereArgs: [m.personId]);
  });

  /// An edit writes the parts under a new rev and marks every older set deleted.
  Future<GroupExpense> saveExpense(
    GroupExpense e, {
    required Map<String, int> payers,
    required List<({String personId, int cents, double? weight})> shares,
  }) => db.transaction((txn) async {
    final now = DateTime.now();
    final saved = GroupExpense(
      id: e.id.isEmpty ? LedgerRepository.newId() : e.id,
      accountId: e.accountId,
      what: e.what,
      amount: e.amount,
      split: e.split,
      rev: LedgerRepository.newId(),
      note: e.note,
      photo: e.photo,
      occurredAt: e.occurredAt,
      createdBy: e.id.isEmpty ? ledger.actor.id : e.createdBy,
      createdAt: e.id.isEmpty ? now : e.createdAt,
      updatedAt: now,
    );
    final row = {...saved.toRow(), 'deleted_at': null};
    final changed = e.id.isEmpty
        ? 0
        : await txn.update('group_expenses', row, where: 'id = ?', whereArgs: [saved.id]);
    if (changed == 0) await txn.insert('group_expenses', row);
    for (final t in ['group_expense_payers', 'group_expense_shares']) {
      await txn.update(
        t,
        _gone,
        where: 'expense_id = ? AND rev != ? AND deleted_at IS NULL',
        whereArgs: [saved.id, saved.rev],
      );
    }
    GroupPart part(String personId, int cents, double? weight) => GroupPart(
      id: LedgerRepository.newId(),
      accountId: saved.accountId,
      expenseId: saved.id,
      rev: saved.rev,
      personId: personId,
      amount: cents / 100,
      weight: weight,
      createdAt: now,
      updatedAt: now,
    );
    for (final MapEntry(key: personId, value: cents) in payers.entries) {
      await txn.insert('group_expense_payers', part(personId, cents, null).toRow());
    }
    for (final s in shares) {
      await txn.insert('group_expense_shares', part(s.personId, s.cents, s.weight).toRow(share: true));
    }
    return saved;
  });

  Future<void> deleteExpense(GroupExpense e) => db.transaction((txn) async {
    await txn.update('group_expenses', _gone, where: 'id = ?', whereArgs: [e.id]);
    for (final t in ['group_expense_payers', 'group_expense_shares']) {
      await txn.update(t, _gone, where: 'expense_id = ? AND deleted_at IS NULL', whereArgs: [e.id]);
    }
  });

  Future<GroupSettlement> settle(GroupSettlement s) async {
    final now = DateTime.now();
    final saved = GroupSettlement(
      id: s.id.isEmpty ? LedgerRepository.newId() : s.id,
      accountId: s.accountId,
      fromId: s.fromId,
      toId: s.toId,
      amount: s.amount,
      note: s.note,
      occurredAt: s.occurredAt,
      createdBy: s.id.isEmpty ? ledger.actor.id : s.createdBy,
      createdAt: s.id.isEmpty ? now : s.createdAt,
      updatedAt: now,
    );
    if (s.id.isEmpty) {
      await db.insert('group_settlements', saved.toRow());
    } else {
      await db.update('group_settlements', saved.toRow(), where: 'id = ?', whereArgs: [saved.id]);
    }
    return saved;
  }

  Future<void> deleteSettlement(GroupSettlement s) =>
      db.update('group_settlements', _gone, where: 'id = ?', whereArgs: [s.id]);
}
