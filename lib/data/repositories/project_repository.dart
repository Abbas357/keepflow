import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:uuid/uuid.dart';

import '../models/models.dart';
import 'ledger_repository.dart';

class ProjectFinished implements Exception {
  const ProjectFinished();

  @override
  String toString() => 'This project is finished. Reopen it to add or change anything.';
}

typedef HeadingDraft = ({String? id, String name, double planned});

/// Nothing here writes to `entries`. While finished, every write but [reopen] is refused with [ProjectFinished].
class ProjectRepository {
  final LedgerRepository ledger;

  ProjectRepository(this.ledger);

  Database get db => ledger.db;

  static Map<String, Object?> get _gone {
    final now = isoNow();
    return {'deleted_at': now, 'updated_at': now};
  }

  /// The same on every device, so two setting the project up at once write the same rows.
  static String headingId(String accountId, String code) =>
      const Uuid().v5(Namespace.url.value, 'cashflow:project:$accountId:heading:$code');

  Future<List<Map<String, Object?>>> _rows(String table, String accountId, String orderBy) =>
      db.query(table, where: 'deleted_at IS NULL AND account_id = ?', whereArgs: [accountId], orderBy: orderBy);

  Future<Project?> project(String accountId) async {
    final rows = await _rows('projects', accountId, 'created_at');
    return rows.isEmpty ? null : Project.fromRow(rows.first);
  }

  Future<List<ProjectHeading>> headings(String accountId) async => [
    for (final r in await _rows('project_headings', accountId, 'sort_order, created_at')) ProjectHeading.fromRow(r),
  ];

  Future<List<ProjectPriceChange>> priceChanges(String accountId) async => [
    for (final r in await _rows('project_price_changes', accountId, 'occurred_at, created_at, id')) ProjectPriceChange.fromRow(r),
  ];

  Future<List<ProjectCost>> costs(String accountId) async => [
    for (final r in await _rows('project_costs', accountId, 'occurred_at, created_at, id')) ProjectCost.fromRow(r),
  ];

  Future<List<ProjectReceipt>> receipts(String accountId) async => [
    for (final r in await _rows('project_receipts', accountId, 'occurred_at, created_at, id')) ProjectReceipt.fromRow(r),
  ];

  Future<void> _open(DatabaseExecutor txn, String accountId) async {
    final rows = await txn.query(
      'projects',
      columns: ['finished_on'],
      where: 'id = ? AND deleted_at IS NULL',
      whereArgs: [accountId],
    );
    if (rows.isEmpty) throw StateError('Set up the project first');
    if (rows.first['finished_on'] != null) throw const ProjectFinished();
  }

  static Future<void> _put(DatabaseExecutor txn, String table, Map<String, Object?> row) async {
    final live = {...row, 'deleted_at': null};
    final changed = await txn.update(table, live, where: 'id = ?', whereArgs: [row['id']]);
    if (changed == 0) await txn.insert(table, live);
  }

  Future<Project> save({
    required String accountId,
    String? clientId,
    ({String name, String phone})? newClient,
    required double price,
    required DateTime startOn,
    DateTime? endOn,
    List<HeadingDraft> budget = const [],
    List<String> removed = const [],
  }) => db.transaction((txn) async {
    final rows = await txn.query('projects', where: 'id = ? AND deleted_at IS NULL', whereArgs: [accountId]);
    final old = rows.isEmpty ? null : Project.fromRow(rows.first);
    if (old?.finished ?? false) throw const ProjectFinished();
    final now = DateTime.now();
    var client = clientId;
    if (newClient != null && newClient.name.trim().isNotEmpty) {
      final p = Person(
        id: LedgerRepository.newId(),
        accountId: accountId,
        name: newClient.name.trim(),
        phone: newClient.phone.trim(),
        createdAt: now,
        updatedAt: now,
      );
      await txn.insert('people', p.toRow());
      client = p.id;
    }
    final project = Project(
      accountId: accountId,
      clientId: client,
      price: price,
      startOn: DateTime(startOn.year, startOn.month, startOn.day),
      endOn: endOn == null ? null : DateTime(endOn.year, endOn.month, endOn.day),
      createdAt: old?.createdAt ?? now,
      updatedAt: now,
    );
    await _put(txn, 'projects', project.toRow());

    final existing = {
      for (final r in await txn.query('project_headings', where: 'account_id = ?', whereArgs: [accountId]))
        r['id'] as String: ProjectHeading.fromRow(r),
    };
    for (final (i, h) in budget.indexed) {
      final id = h.id ?? LedgerRepository.newId();
      final heading = ProjectHeading(
        id: id,
        accountId: accountId,
        name: h.name.trim(),
        planned: h.planned,
        sortOrder: i,
        createdAt: existing[id]?.createdAt ?? now,
        updatedAt: now,
      );
      await _put(txn, 'project_headings', heading.toRow());
    }
    for (final id in removed) {
      await txn.update('project_headings', _gone, where: 'id = ? AND account_id = ?', whereArgs: [id, accountId]);
    }
    return project;
  });

  Future<ProjectHeading> addHeading(String accountId, String name) => db.transaction((txn) async {
    await _open(txn, accountId);
    final top = await txn.rawQuery(
      'SELECT MAX(sort_order) AS n FROM project_headings WHERE account_id = ? AND deleted_at IS NULL',
      [accountId],
    );
    final now = DateTime.now();
    final heading = ProjectHeading(
      id: LedgerRepository.newId(),
      accountId: accountId,
      name: name.trim(),
      sortOrder: ((top.first['n'] as num?)?.toInt() ?? -1) + 1,
      createdAt: now,
      updatedAt: now,
    );
    await txn.insert('project_headings', heading.toRow());
    return heading;
  });

  Future<void> finish(String accountId, DateTime on) => db.transaction((txn) async {
    await _open(txn, accountId);
    await txn.update(
      'projects',
      {'finished_on': dayCode(on), 'updated_at': isoNow()},
      where: 'id = ?',
      whereArgs: [accountId],
    );
  });

  Future<void> reopen(String accountId) =>
      db.update('projects', {'finished_on': null, 'updated_at': isoNow()}, where: 'id = ?', whereArgs: [accountId]);

  Future<void> _write(String accountId, String table, Map<String, Object?> row, {bool replace = false}) =>
      db.transaction((txn) async {
        await _open(txn, accountId);
        if (replace) {
          await txn.update(
            table,
            {...row, 'updated_at': isoNow()},
            where: 'id = ? AND account_id = ? AND deleted_at IS NULL',
            whereArgs: [row['id'], accountId],
          );
        } else {
          await txn.insert(table, row);
        }
      });

  Future<void> _delete(String accountId, String table, String id) => db.transaction((txn) async {
    await _open(txn, accountId);
    await txn.update(table, _gone, where: 'id = ? AND account_id = ? AND deleted_at IS NULL', whereArgs: [id, accountId]);
  });

  Future<ProjectCost> addCost({
    required String accountId,
    String? headingId,
    required double amount,
    required DateTime at,
    String note = '',
    String? photo,
  }) async {
    final now = DateTime.now();
    final cost = ProjectCost(
      id: LedgerRepository.newId(),
      accountId: accountId,
      headingId: headingId,
      amount: amount,
      occurredAt: at,
      note: note.trim(),
      photo: photo,
      createdBy: ledger.actor.id,
      createdAt: now,
      updatedAt: now,
    );
    await _write(accountId, 'project_costs', cost.toRow());
    return cost;
  }

  Future<void> updateCost(ProjectCost c) => _write(c.accountId, 'project_costs', c.toRow(), replace: true);

  Future<void> deleteCost(ProjectCost c) => _delete(c.accountId, 'project_costs', c.id);

  Future<ProjectReceipt> receive({required String accountId, required double amount, required DateTime at, String note = ''}) async {
    final now = DateTime.now();
    final r = ProjectReceipt(
      id: LedgerRepository.newId(),
      accountId: accountId,
      amount: amount,
      occurredAt: at,
      note: note.trim(),
      createdBy: ledger.actor.id,
      createdAt: now,
      updatedAt: now,
    );
    await _write(accountId, 'project_receipts', r.toRow());
    return r;
  }

  Future<void> updateReceipt(ProjectReceipt r) => _write(r.accountId, 'project_receipts', r.toRow(), replace: true);

  Future<void> deleteReceipt(ProjectReceipt r) => _delete(r.accountId, 'project_receipts', r.id);

  Future<ProjectPriceChange> changePrice({
    required String accountId,
    required double amount,
    required String reason,
    required DateTime at,
  }) async {
    _changeAmount(amount);
    final now = DateTime.now();
    final c = ProjectPriceChange(
      id: LedgerRepository.newId(),
      accountId: accountId,
      amount: amount,
      reason: reason.trim(),
      occurredAt: at,
      createdBy: ledger.actor.id,
      createdAt: now,
      updatedAt: now,
    );
    await _write(accountId, 'project_price_changes', c.toRow());
    return c;
  }

  /// A change of nothing is refused, here and by the cloud.
  static void _changeAmount(double amount) {
    if (amount.abs() < 0.005) throw ArgumentError.value(amount, 'amount', 'A price change must change the price');
  }

  Future<void> updatePriceChange(ProjectPriceChange c) {
    _changeAmount(c.amount);
    return _write(c.accountId, 'project_price_changes', c.toRow(), replace: true);
  }

  Future<void> deletePriceChange(ProjectPriceChange c) => _delete(c.accountId, 'project_price_changes', c.id);

  Future<List<String>> costNotes(String accountId) => _used('project_costs', 'note', accountId);

  Future<List<String>> receiptNotes(String accountId) => _used('project_receipts', 'note', accountId);

  Future<List<String>> reasons(String accountId) => _used('project_price_changes', 'reason', accountId);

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
