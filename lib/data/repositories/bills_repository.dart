import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../models/models.dart';
import 'ledger_repository.dart';

class BillsRepository {
  final LedgerRepository ledger;

  BillsRepository(this.ledger);

  Database get db => ledger.db;

  static const _liveAccount = 'account_id IN (SELECT id FROM accounts WHERE deleted_at IS NULL)';

  static Map<String, Object?> get _gone {
    final now = isoNow();
    return {'deleted_at': now, 'updated_at': now};
  }

  Future<List<Bill>> bills({String? accountId}) async => [
    for (final r in await db.query(
      'bills',
      where: 'deleted_at IS NULL AND ${accountId == null ? _liveAccount : 'account_id = ?'}',
      whereArgs: accountId == null ? null : [accountId],
      orderBy: 'name COLLATE NOCASE, created_at',
    ))
      Bill.fromRow(r),
  ];

  Future<List<BillPayment>> payments({String? accountId}) async => [
    for (final r in await db.query(
      'bill_payments',
      where: 'deleted_at IS NULL AND ${accountId == null ? _liveAccount : 'account_id = ?'}',
      whereArgs: accountId == null ? null : [accountId],
      orderBy: 'period, occurred_at, created_at',
    ))
      BillPayment.fromRow(r),
  ];

  Future<Bill> addBill(Bill bill) async {
    final now = DateTime.now();
    final saved = Bill(
      id: LedgerRepository.newId(),
      accountId: bill.accountId,
      name: bill.name.trim(),
      amount: bill.amount,
      varies: bill.varies,
      every: bill.every,
      everyN: bill.everyN,
      startsOn: bill.startsOn,
      dueDay: bill.dueDay,
      remindDays: bill.remindDays,
      category: bill.category,
      note: bill.note.trim(),
      createdAt: now,
      updatedAt: now,
    );
    await db.insert('bills', saved.toRow());
    return saved;
  }

  Future<void> updateBill(Bill bill) =>
      db.update('bills', {...bill.toRow(), 'updated_at': isoNow()}, where: 'id = ?', whereArgs: [bill.id]);

  /// Cash Out lines it wrote stay in their cash books: that money was spent.
  Future<void> deleteBill(Bill bill) async {
    await db.transaction((txn) async {
      await txn.update('bills', _gone, where: 'id = ?', whereArgs: [bill.id]);
      await txn.update('bill_payments', _gone, where: 'bill_id = ? AND deleted_at IS NULL', whereArgs: [bill.id]);
    });
  }

  Future<BillPayment> pay({
    required Bill bill,
    required DateTime period,
    required double amount,
    required DateTime at,
    String note = '',
    String? cashBook,
  }) {
    return db.transaction((txn) async {
      final entry = cashBook == null
          ? null
          : await ledger.addEntry(
              accountId: cashBook,
              type: EntryType.cashOut,
              amount: amount,
              note: note.trim().isEmpty ? bill.name : '${bill.name}: ${note.trim()}',
              occurredAt: at,
              txn: txn,
            );
      final payment = _payment(bill, BillPaymentKind.paid, period, amount, at, note, entry?.id);
      await txn.insert('bill_payments', payment.toRow());
      return payment;
    });
  }

  Future<BillPayment> skip({required Bill bill, required DateTime period, String note = ''}) async {
    final payment = _payment(bill, BillPaymentKind.skipped, period, 0, DateTime.now(), note, null);
    await db.insert('bill_payments', payment.toRow());
    return payment;
  }

  Future<void> restart(Bill bill, List<DateTime> skipped) async {
    await db.transaction((txn) async {
      await txn.update('bills', {...bill.toRow(), 'updated_at': isoNow()}, where: 'id = ?', whereArgs: [bill.id]);
      for (final d in skipped) {
        await txn.insert(
          'bill_payments',
          _payment(bill, BillPaymentKind.skipped, d, 0, DateTime.now(), 'Paused', null).toRow(),
        );
      }
    });
  }

  BillPayment _payment(
    Bill bill,
    BillPaymentKind kind,
    DateTime period,
    double amount,
    DateTime at,
    String note,
    String? entryId,
  ) {
    final now = DateTime.now();
    return BillPayment(
      id: LedgerRepository.newId(),
      accountId: bill.accountId,
      billId: bill.id,
      kind: kind,
      period: period,
      amount: amount,
      occurredAt: at,
      note: note.trim(),
      entryId: entryId,
      createdBy: ledger.actor.id,
      createdAt: now,
      updatedAt: now,
    );
  }

  /// The Cash Out line is taken back only when it is in one of [cashBooks], the ones this person can change.
  Future<void> undo(BillPayment payment, {required Set<String> cashBooks}) async {
    await db.transaction((txn) async {
      await txn.update('bill_payments', _gone, where: 'id = ?', whereArgs: [payment.id]);
      final id = payment.entryId;
      if (id == null) return;
      final rows = await txn.query('entries', where: 'id = ? AND deleted_at IS NULL', whereArgs: [id]);
      if (rows.isEmpty || !cashBooks.contains(rows.first['account_id'])) return;
      await ledger.deleteEntry(Entry.fromRow(rows.first), txn: txn);
    });
  }

  Future<String?> lastCashBook({required String accountId, required String billId}) async {
    final last = await db.rawQuery(
      '''SELECT e.account_id FROM bill_payments p LEFT JOIN entries e ON e.id = p.entry_id
         WHERE p.bill_id = ? AND p.kind = 'paid' AND p.deleted_at IS NULL
         ORDER BY p.created_at DESC LIMIT 1''',
      [billId],
    );
    if (last.isNotEmpty) return last.first['account_id'] as String?;
    final any = await db.rawQuery(
      '''SELECT e.account_id FROM bill_payments p JOIN entries e ON e.id = p.entry_id
         WHERE p.account_id = ? AND p.deleted_at IS NULL
         ORDER BY p.created_at DESC LIMIT 1''',
      [accountId],
    );
    return any.isEmpty ? null : any.first['account_id'] as String?;
  }

  Future<Map<String, (String, bool)>> entryAccounts(Iterable<String> entryIds) => ledger.entryAccounts(entryIds);

  Future<List<String>> noteSuggestions(String accountId) async => [
    for (final r in await db.rawQuery(
      '''SELECT note, COUNT(*) AS n FROM bill_payments
         WHERE account_id = ? AND deleted_at IS NULL AND note != ''
         GROUP BY note ORDER BY n DESC, MAX(occurred_at) DESC LIMIT 2000''',
      [accountId],
    ))
      r['note'] as String,
  ];
}
