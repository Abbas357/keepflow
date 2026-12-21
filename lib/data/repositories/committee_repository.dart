import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:uuid/uuid.dart';

import '../models/models.dart';
import 'ledger_repository.dart';

/// Nothing here writes to `entries`.
class CommitteeRepository {
  final LedgerRepository ledger;

  CommitteeRepository(this.ledger);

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

  Future<List<Committee>> committees({String? accountId}) async => [
    for (final r in await _rows('committees', accountId, 'created_at')) Committee.fromRow(r),
  ];

  Future<List<CommitteeShare>> shares({String? accountId}) async => [
    for (final r in await _rows('committee_shares', accountId, 'sort_order, created_at, id')) CommitteeShare.fromRow(r),
  ];

  Future<List<CommitteeDraw>> draws({String? accountId}) async => [
    for (final r in await _rows('committee_draws', accountId, 'drawn_at, created_at')) CommitteeDraw.fromRow(r),
  ];

  Future<List<CommitteePayment>> payments({String? accountId}) async => [
    for (final r in await _rows('committee_payments', accountId, 'occurred_at, created_at'))
      CommitteePayment.fromRow(r),
  ];

  Future<List<CommitteePayout>> payouts({String? accountId}) async => [
    for (final r in await _rows('committee_payouts', accountId, 'round, updated_at')) CommitteePayout.fromRow(r),
  ];

  /// Its id is the account's, so a second device setting it up writes the same row.
  Future<void> saveCommittee(Committee c) => _saveCommittee(db, c);

  static Future<void> _saveCommittee(DatabaseExecutor ex, Committee c) async {
    final row = {...c.toRow(), 'updated_at': isoNow(), 'deleted_at': null};
    final changed = await ex.update('committees', row, where: 'id = ?', whereArgs: [c.id]);
    if (changed == 0) await ex.insert('committees', row);
  }

  Future<void> setUp(
    Committee committee, {
    required List<Person> add,
    required List<Person> change,
    required List<(String personId, int count)> shares,
    required bool place,
  }) => db.transaction((txn) async {
    await _saveCommittee(txn, committee);
    for (final p in add) {
      await txn.insert('people', p.toRow());
    }
    for (final p in change) {
      await txn.update('people', p.toRow()..['updated_at'] = isoNow(), where: 'id = ?', whereArgs: [p.id]);
    }
    for (final (personId, count) in shares) {
      await _addShares(txn, committee.accountId, personId, count, place: place);
    }
  });

  Future<List<CommitteeShare>> addShares(String accountId, String personId, int count, {required bool place}) =>
      db.transaction((txn) => _addShares(txn, accountId, personId, count, place: place));

  static Future<List<CommitteeShare>> _addShares(
    DatabaseExecutor txn,
    String accountId,
    String personId,
    int count, {
    required bool place,
  }) async {
    final existing = [
      for (final r in await txn.query(
        'committee_shares',
        where: 'account_id = ? AND deleted_at IS NULL',
        whereArgs: [accountId],
      ))
        CommitteeShare.fromRow(r),
    ];
    final taken = {for (final s in existing) ?s.position};
    var sort = existing.fold(-1, (m, s) => s.sortOrder > m ? s.sortOrder : m);
    var free = 1;
    final now = DateTime.now();
    final added = <CommitteeShare>[];
    for (var i = 0; i < count; i++) {
      int? position;
      if (place) {
        while (taken.contains(free)) {
          free++;
        }
        position = free;
        taken.add(free);
      }
      final s = CommitteeShare(
        id: LedgerRepository.newId(),
        accountId: accountId,
        personId: personId,
        position: position,
        sortOrder: ++sort,
        createdAt: now,
        updatedAt: now,
      );
      await txn.insert('committee_shares', s.toRow());
      added.add(s);
    }
    return added;
  }

  /// Only done before any money is collected.
  Future<void> removeShare(CommitteeShare share, {required bool closeGap}) => db.transaction((txn) async {
    final now = await txn.query('committee_shares', columns: ['position'], where: 'id = ?', whereArgs: [share.id]);
    await txn.update('committee_shares', _gone, where: 'id = ?', whereArgs: [share.id]);
    final p = now.isEmpty ? null : (now.first['position'] as num?)?.toInt();
    if (closeGap && p != null) {
      await txn.rawUpdate(
        'UPDATE committee_shares SET position = position - 1, updated_at = ? '
        'WHERE account_id = ? AND deleted_at IS NULL AND position > ?',
        [isoNow(), share.accountId, p],
      );
    } else if (!closeGap) {
      await txn.rawUpdate(
        'UPDATE committee_shares SET position = NULL, updated_at = ? '
        'WHERE account_id = ? AND deleted_at IS NULL AND position > '
        '(SELECT COUNT(*) FROM committee_shares WHERE account_id = ? AND deleted_at IS NULL)',
        [isoNow(), share.accountId, share.accountId],
      );
    }
  });

  Future<void> setPositions(Map<String, int?> positions) => db.transaction((txn) async {
    final now = isoNow();
    for (final MapEntry(key: id, value: position) in positions.entries) {
      await txn.update('committee_shares', {'position': position, 'updated_at': now}, where: 'id = ?', whereArgs: [id]);
    }
  });

  /// The share that held the round takes the picked one's old place, so a redraw swaps the two.
  Future<CommitteeDraw> draw({
    required int round,
    required CommitteeShare picked,
    CommitteeShare? before,
    bool redraw = false,
  }) => db.transaction((txn) async {
    final now = DateTime.now();
    final stamp = toIso(now);
    final current = await txn.query('committee_shares', columns: ['position'], where: 'id = ?', whereArgs: [picked.id]);
    final old = current.isEmpty ? null : (current.first['position'] as num?)?.toInt();
    await txn.update(
      'committee_shares',
      {'position': null, 'updated_at': stamp},
      where: 'account_id = ? AND position = ? AND id != ? AND deleted_at IS NULL',
      whereArgs: [picked.accountId, round, picked.id],
    );
    if (before != null && before.id != picked.id) {
      await txn.update(
        'committee_shares',
        {'position': old, 'updated_at': stamp},
        where: 'id = ?',
        whereArgs: [before.id],
      );
    }
    await txn.update(
      'committee_shares',
      {'position': round, 'updated_at': stamp},
      where: 'id = ?',
      whereArgs: [picked.id],
    );
    final d = CommitteeDraw(
      id: LedgerRepository.newId(),
      accountId: picked.accountId,
      round: round,
      shareId: picked.id,
      redraw: redraw,
      drawnAt: now,
      createdBy: ledger.actor.id,
      createdAt: now,
      updatedAt: now,
    );
    await txn.insert('committee_draws', d.toRow());
    return d;
  });

  Future<List<CommitteePayment>> pay(
    List<(CommitteeShare, double)> parts, {
    required int round,
    required DateTime at,
  }) => db.transaction((txn) async {
    final now = DateTime.now();
    final saved = <CommitteePayment>[];
    for (final (share, amount) in parts) {
      final p = CommitteePayment(
        id: LedgerRepository.newId(),
        accountId: share.accountId,
        shareId: share.id,
        round: round,
        amount: amount,
        occurredAt: at,
        createdBy: ledger.actor.id,
        createdAt: now,
        updatedAt: now,
      );
      await txn.insert('committee_payments', p.toRow());
      saved.add(p);
    }
    return saved;
  });

  Future<void> deletePayment(CommitteePayment p) =>
      db.update('committee_payments', _gone, where: 'id = ?', whereArgs: [p.id]);

  /// The same on every device, so a round paid out on two at once is one row.
  static String payoutId(String accountId, int round) =>
      const Uuid().v5(Namespace.url.value, 'cashflow:committee:$accountId:payout:$round');

  Future<CommitteePayout> payOut({
    required int round,
    required CommitteeShare share,
    required double amount,
    required DateTime at,
  }) async {
    final now = DateTime.now();
    final p = CommitteePayout(
      id: payoutId(share.accountId, round),
      accountId: share.accountId,
      round: round,
      shareId: share.id,
      amount: amount,
      occurredAt: at,
      createdBy: ledger.actor.id,
      createdAt: now,
      updatedAt: now,
    );
    final row = {...p.toRow(), 'deleted_at': null};
    final changed = await db.update('committee_payouts', row, where: 'id = ?', whereArgs: [p.id]);
    if (changed == 0) await db.insert('committee_payouts', row);
    return p;
  }

  Future<void> undoPayout(CommitteePayout p) =>
      db.update('committee_payouts', _gone, where: 'id = ?', whereArgs: [p.id]);
}
