import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../models/models.dart';
import 'ledger_repository.dart';

/// Nothing here writes to `entries`: savings are not a cash book.
class SavingsRepository {
  final LedgerRepository ledger;

  SavingsRepository(this.ledger);

  Database get db => ledger.db;

  static const _liveAccount = 'account_id IN (SELECT id FROM accounts WHERE deleted_at IS NULL)';

  static Map<String, Object?> get _gone {
    final now = isoNow();
    return {'deleted_at': now, 'updated_at': now};
  }

  Future<List<SavingsGoal>> goals({String? accountId}) async => [
    for (final r in await db.query(
      'savings_goals',
      where: 'deleted_at IS NULL AND ${accountId == null ? _liveAccount : 'account_id = ?'}',
      whereArgs: accountId == null ? null : [accountId],
      orderBy: 'sort_order, created_at',
    ))
      SavingsGoal.fromRow(r),
  ];

  Future<SavingsGoal> addGoal(SavingsGoal goal) async {
    final last = await db.rawQuery(
      'SELECT MAX(sort_order) AS n FROM savings_goals WHERE account_id = ? AND deleted_at IS NULL',
      [goal.accountId],
    );
    final now = DateTime.now();
    final saved = SavingsGoal(
      id: LedgerRepository.newId(),
      accountId: goal.accountId,
      name: goal.name.trim(),
      target: goal.target,
      targetOn: goal.targetOn,
      icon: goal.icon,
      color: goal.color,
      remind: goal.remind,
      remindDay: goal.remindDay,
      sortOrder: ((last.first['n'] as num?)?.toInt() ?? -1) + 1,
      createdAt: now,
      updatedAt: now,
    );
    await db.insert('savings_goals', saved.toRow());
    return saved;
  }

  Future<void> updateGoal(SavingsGoal goal) =>
      db.update('savings_goals', {...goal.toRow(), 'updated_at': isoNow()}, where: 'id = ?', whereArgs: [goal.id]);

  Future<void> deleteGoal(SavingsGoal goal) async {
    await db.transaction((txn) async {
      await txn.update('savings_goals', _gone, where: 'id = ?', whereArgs: [goal.id]);
      await txn.update('savings_entries', _gone, where: 'goal_id = ? AND deleted_at IS NULL', whereArgs: [goal.id]);
    });
  }

  Future<List<SavingsEntry>> entries({String? accountId}) async => [
    for (final r in await db.query(
      'savings_entries',
      where: 'deleted_at IS NULL AND ${accountId == null ? _liveAccount : 'account_id = ?'}',
      whereArgs: accountId == null ? null : [accountId],
      orderBy: 'occurred_at, created_at',
    ))
      SavingsEntry.fromRow(r),
  ];

  Future<SavingsEntry> addEntry({
    required SavingsGoal goal,
    required SavingsKind kind,
    required double amount,
    String note = '',
    required DateTime occurredAt,
  }) async {
    final now = DateTime.now();
    final entry = SavingsEntry(
      id: LedgerRepository.newId(),
      accountId: goal.accountId,
      goalId: goal.id,
      kind: kind,
      amount: amount,
      note: note.trim(),
      occurredAt: occurredAt,
      createdBy: ledger.actor.id,
      createdAt: now,
      updatedAt: now,
    );
    await db.insert('savings_entries', entry.toRow());
    return entry;
  }

  Future<void> updateEntry(SavingsEntry e) =>
      db.update('savings_entries', {...e.toRow(), 'updated_at': isoNow()}, where: 'id = ?', whereArgs: [e.id]);

  Future<void> deleteEntry(SavingsEntry e) =>
      db.update('savings_entries', _gone, where: 'id = ?', whereArgs: [e.id]);

  Future<List<String>> noteSuggestions(String accountId) async => [
    for (final r in await db.rawQuery(
      '''SELECT note, COUNT(*) AS n FROM savings_entries
         WHERE account_id = ? AND deleted_at IS NULL AND note != ''
         GROUP BY note ORDER BY n DESC, MAX(occurred_at) DESC LIMIT 2000''',
      [accountId],
    ))
      r['note'] as String,
  ];
}
