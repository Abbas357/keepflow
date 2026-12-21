import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:uuid/uuid.dart';

import '../../core/utils/days.dart';
import '../models/models.dart';
import 'ledger_repository.dart';

/// Refused: an invoice with money on it, or cancelled, keeps its lines and amounts.
class InvoiceLocked implements Exception {
  final String message;
  const InvoiceLocked(this.message);

  @override
  String toString() => message;
}

typedef InvoiceLineDraft = ({String what, double quantity, double price});
typedef NewPerson = ({String name, String phone, String email});

/// Nothing here writes to `entries`, except the Cash In line a payment is asked to write.
class InvoiceRepository {
  final LedgerRepository ledger;

  InvoiceRepository(this.ledger);

  Database get db => ledger.db;

  /// The same on every device, so two editing one invoice offline write the same rows, not two sets of lines.
  static String lineId(String invoiceId, int index) => const Uuid().v5(Namespace.url.value, 'cashflow:invoice:$invoiceId:line:$index');

  /// As the cloud keeps them: money in cents, quantities to a thousandth, so a total reads the same on every device.
  static double cents(double v) => (v * 100).roundToDouble() / 100;

  static double thousandths(double v) => (v * 1000).roundToDouble() / 1000;

  static Map<String, Object?> get _gone {
    final now = isoNow();
    return {'deleted_at': now, 'updated_at': now};
  }

  Future<List<Map<String, Object?>>> _rows(String table, String accountId, [String orderBy = 'created_at']) =>
      db.query(table, where: 'deleted_at IS NULL AND account_id = ?', whereArgs: [accountId], orderBy: orderBy);

  Future<InvoiceSettings> settings(String accountId) async {
    final rows = await db.query('invoice_settings', where: 'id = ? AND deleted_at IS NULL', whereArgs: [accountId]);
    return rows.isEmpty ? InvoiceSettings(accountId: accountId) : InvoiceSettings.fromRow(rows.first);
  }

  Future<void> saveSettings(InvoiceSettings s) => db.transaction((txn) async {
    final row = {...s.toRow(DateTime.now()), 'deleted_at': null};
    final changed = await txn.update('invoice_settings', row, where: 'id = ?', whereArgs: [s.id]);
    if (changed == 0) await txn.insert('invoice_settings', row);
  });

  Future<List<InvoiceItem>> items(String accountId) async => [
    for (final r in await _rows('invoice_items', accountId, 'name COLLATE NOCASE')) InvoiceItem.fromRow(r),
  ];

  Future<InvoiceItem> saveItem({required String accountId, String? id, required String name, required double price}) async {
    final now = DateTime.now();
    final item = InvoiceItem(
      id: id ?? LedgerRepository.newId(),
      accountId: accountId,
      name: name.trim(),
      price: cents(price),
      createdAt: now,
      updatedAt: now,
    );
    if (id == null) {
      await db.insert('invoice_items', item.toRow());
    } else {
      await db.update(
        'invoice_items',
        {'name': item.name, 'price': item.price, 'updated_at': toIso(now)},
        where: 'id = ? AND account_id = ?',
        whereArgs: [id, accountId],
      );
    }
    return item;
  }

  Future<void> deleteItem(InvoiceItem i) =>
      db.update('invoice_items', _gone, where: 'id = ? AND account_id = ?', whereArgs: [i.id, i.accountId]);

  Future<List<Invoice>> invoices(String accountId) async => [
    for (final r in await _rows('invoices', accountId, 'issued_on, created_at')) Invoice.fromRow(r),
  ];

  Future<List<InvoiceLine>> lines(String accountId) async => [
    for (final r in await _rows('invoice_lines', accountId, 'invoice_id, sort_order')) InvoiceLine.fromRow(r),
  ];

  Future<List<InvoicePayment>> payments(String accountId) async => [
    for (final r in await _rows('invoice_payments', accountId, 'occurred_at, created_at')) InvoicePayment.fromRow(r),
  ];

  /// The larger of where numbering starts and one past the highest number given, cancelled ones included.
  static Future<int> _nextNumber(DatabaseExecutor txn, String accountId) async {
    final top = await txn.rawQuery(
      'SELECT MAX(number) AS n FROM invoices WHERE account_id = ? AND deleted_at IS NULL',
      [accountId],
    );
    final start = await txn.query('invoice_settings', columns: ['start_number'], where: 'id = ? AND deleted_at IS NULL', whereArgs: [accountId]);
    final used = (top.first['n'] as num?)?.toInt() ?? 0;
    final from = start.isEmpty ? 1 : (start.first['start_number'] as num?)?.toInt() ?? 1;
    return used + 1 > from ? used + 1 : from;
  }

  static Future<String> _prefix(DatabaseExecutor txn, String accountId) async {
    final rows = await txn.query('invoice_settings', columns: ['prefix'], where: 'id = ? AND deleted_at IS NULL', whereArgs: [accountId]);
    return rows.isEmpty ? '' : (rows.first['prefix'] as String? ?? '').trim();
  }

  static Future<Invoice?> _invoice(DatabaseExecutor txn, String id) async {
    final rows = await txn.query('invoices', where: 'id = ? AND deleted_at IS NULL', whereArgs: [id]);
    return rows.isEmpty ? null : Invoice.fromRow(rows.first);
  }

  static Future<bool> _paidOn(DatabaseExecutor txn, String invoiceId) async =>
      (await txn.query('invoice_payments', columns: ['id'], where: 'invoice_id = ? AND deleted_at IS NULL', whereArgs: [invoiceId], limit: 1))
          .isNotEmpty;

  /// A new one, or [id] changed. With [issue] it gets the next number and stops being an estimate.
  Future<Invoice> save({
    required String accountId,
    String? id,
    String? personId,
    NewPerson? newPerson,
    required DateTime issuedOn,
    required DateTime dueOn,
    required List<InvoiceLineDraft> lines,
    double discount = 0,
    DiscountKind discountKind = DiscountKind.amount,
    double taxPercent = 0,
    String note = '',
    bool issue = false,
  }) => db.transaction((txn) async {
    final kept = [
      for (final l in lines)
        if (l.what.trim().isNotEmpty && thousandths(l.quantity) > 0)
          (what: l.what.trim(), quantity: thousandths(l.quantity), price: cents(l.price < 0 ? 0 : l.price)),
    ];
    if (kept.isEmpty) throw ArgumentError('An invoice needs at least one line with a quantity');
    final old = id == null ? null : await _invoice(txn, id);
    if (id != null && old == null) throw StateError('This invoice is no longer here');
    if (old != null && old.cancelled) throw const InvoiceLocked('A cancelled invoice cannot be changed.');
    if (old != null && await _paidOn(txn, old.id)) {
      throw const InvoiceLocked('Money has been received on this invoice, so it cannot be changed. Take the payment back first.');
    }
    final now = DateTime.now();
    var person = personId;
    if (newPerson != null && newPerson.name.trim().isNotEmpty) {
      final p = Person(
        id: LedgerRepository.newId(),
        accountId: accountId,
        name: newPerson.name.trim(),
        phone: newPerson.phone.trim(),
        email: newPerson.email.trim().toLowerCase(),
        createdAt: now,
        updatedAt: now,
      );
      await txn.insert('people', p.toRow());
      person = p.id;
    }
    if (person == null) throw ArgumentError('An invoice needs a customer');
    final issuing = issue && (old == null || old.estimate);
    final invoice = Invoice(
      id: old?.id ?? LedgerRepository.newId(),
      accountId: accountId,
      personId: person,
      prefix: issuing ? await _prefix(txn, accountId) : (old?.prefix ?? ''),
      number: issuing ? await _nextNumber(txn, accountId) : old?.number,
      issuedOn: dayOf(issuedOn),
      dueOn: dayOf(dueOn.isBefore(issuedOn) ? issuedOn : dueOn),
      discount: discountKind == DiscountKind.percent ? thousandths(discount.clamp(0, 100).toDouble()) : cents(discount < 0 ? 0 : discount),
      discountKind: discountKind,
      taxPercent: thousandths(taxPercent.clamp(0, 100).toDouble()),
      note: note.trim(),
      issuedAt: issuing ? now : old?.issuedAt,
      createdBy: old?.createdBy ?? ledger.actor.id,
      createdAt: old?.createdAt ?? now,
      updatedAt: now,
    );
    if (old == null) {
      await txn.insert('invoices', invoice.toRow());
    } else {
      await txn.update('invoices', invoice.toRow(), where: 'id = ?', whereArgs: [invoice.id]);
    }
    final ids = <String>[];
    for (final (i, l) in kept.indexed) {
      final row = {
        ...InvoiceLine(
          id: lineId(invoice.id, i),
          accountId: accountId,
          invoiceId: invoice.id,
          what: l.what,
          quantity: l.quantity,
          price: l.price,
          sortOrder: i,
          createdAt: now,
          updatedAt: now,
        ).toRow(),
        'deleted_at': null,
      };
      ids.add(row['id'] as String);
      final changed = await txn.update(
        'invoice_lines',
        {...row}..remove('created_at'),
        where: 'id = ?',
        whereArgs: [row['id']],
      );
      if (changed == 0) await txn.insert('invoice_lines', row);
    }
    await txn.update(
      'invoice_lines',
      _gone,
      where: 'invoice_id = ? AND deleted_at IS NULL AND id NOT IN (${List.filled(ids.length, '?').join(', ')})',
      whereArgs: [invoice.id, ...ids],
    );
    return invoice;
  });

  Future<Invoice> issue(Invoice estimate) => db.transaction((txn) async {
    final old = await _invoice(txn, estimate.id);
    if (old == null) throw StateError('This estimate is no longer here');
    if (old.issued) return old;
    final now = DateTime.now();
    final number = await _nextNumber(txn, old.accountId);
    final prefix = await _prefix(txn, old.accountId);
    await txn.update(
      'invoices',
      {'number': number, 'prefix': prefix, 'issued_at': toIso(now), 'updated_at': toIso(now)},
      where: 'id = ?',
      whereArgs: [old.id],
    );
    return (await _invoice(txn, old.id))!;
  });

  /// For a number given twice on two devices: this one takes the next free number.
  Future<Invoice> renumber(Invoice invoice) => db.transaction((txn) async {
    final old = await _invoice(txn, invoice.id);
    if (old == null || !old.issued) throw StateError('Only an issued invoice has a number');
    final number = await _nextNumber(txn, old.accountId);
    await txn.update(
      'invoices',
      {'number': number, 'prefix': await _prefix(txn, old.accountId), 'updated_at': isoNow()},
      where: 'id = ?',
      whereArgs: [old.id],
    );
    return (await _invoice(txn, old.id))!;
  });

  Future<void> cancel(Invoice invoice) => db.transaction((txn) async {
    final old = await _invoice(txn, invoice.id);
    if (old == null || old.cancelled) return;
    if (!old.issued) throw const InvoiceLocked('An estimate is deleted, not cancelled.');
    if (await _paidOn(txn, old.id)) {
      throw const InvoiceLocked('Money has been received on this invoice. Take the payment back before cancelling it.');
    }
    await txn.update('invoices', {'cancelled_at': isoNow(), 'updated_at': isoNow()}, where: 'id = ?', whereArgs: [old.id]);
  });

  /// Only an estimate goes altogether; an issued invoice is cancelled and keeps its number.
  Future<void> deleteEstimate(Invoice invoice) => db.transaction((txn) async {
    final old = await _invoice(txn, invoice.id);
    if (old == null) return;
    if (old.issued) throw const InvoiceLocked('An issued invoice keeps its number: cancel it instead.');
    await txn.update('invoices', _gone, where: 'id = ?', whereArgs: [old.id]);
    await txn.update('invoice_lines', _gone, where: 'invoice_id = ? AND deleted_at IS NULL', whereArgs: [old.id]);
  });

  /// One payment that may pay several invoices: one row each, one receipt id, and one Cash In line for all of it.
  Future<String> receive({
    required String accountId,
    required String customer,
    required List<(Invoice, double)> parts,
    required DateTime at,
    PayMethod method = PayMethod.cash,
    String note = '',
    String? cashBook,
  }) => db.transaction((txn) async {
    final paying = [for (final (i, a) in parts) if (cents(a) >= 0.01) (i, cents(a))];
    if (paying.isEmpty) throw ArgumentError('Nothing to receive');
    for (final (i, _) in paying) {
      final live = await _invoice(txn, i.id);
      if (live == null || live.cancelled || !live.issued) {
        throw InvoiceLocked('Invoice ${i.numberText} can no longer take a payment.');
      }
    }
    final now = DateTime.now();
    final receiptId = LedgerRepository.newId();
    final total = paying.fold(0, (s, p) => s + (p.$2 * 100).round()) / 100;
    final numbers = [for (final (i, _) in paying) i.numberText].join(', ');
    final entry = cashBook == null
        ? null
        : await ledger.addEntry(
            accountId: cashBook,
            type: EntryType.cashIn,
            amount: total,
            note: '${paying.length == 1 ? 'Invoice' : 'Invoices'} $numbers: ${customer.trim()}'
                '${note.trim().isEmpty ? '' : ', ${note.trim()}'}',
            occurredAt: at,
            txn: txn,
          );
    for (final (i, amount) in paying) {
      await txn.insert(
        'invoice_payments',
        InvoicePayment(
          id: LedgerRepository.newId(),
          accountId: accountId,
          invoiceId: i.id,
          receiptId: receiptId,
          amount: amount,
          occurredAt: at,
          method: method,
          note: note.trim(),
          entryId: entry?.id,
          createdBy: ledger.actor.id,
          createdAt: now,
          updatedAt: now,
        ).toRow(),
      );
    }
    return receiptId;
  });

  /// Takes back every row of the payment, and its Cash In line when it is in a cash book this person can change.
  Future<void> deleteReceipt(String accountId, String receiptId, {required Set<String> cashBooks}) =>
      db.transaction((txn) async {
        final rows = await txn.query(
          'invoice_payments',
          where: 'receipt_id = ? AND account_id = ? AND deleted_at IS NULL',
          whereArgs: [receiptId, accountId],
        );
        await txn.update('invoice_payments', _gone, where: 'receipt_id = ? AND account_id = ? AND deleted_at IS NULL', whereArgs: [receiptId, accountId]);
        final entryId = rows.map((r) => r['entry_id'] as String?).whereType<String>().firstOrNull;
        if (entryId == null) return;
        final line = await txn.query('entries', where: 'id = ? AND deleted_at IS NULL', whereArgs: [entryId]);
        if (line.isEmpty || !cashBooks.contains(line.first['account_id'])) return;
        await ledger.deleteEntry(Entry.fromRow(line.first), txn: txn);
      });

  Future<String?> lastCashBook(String accountId) async {
    final last = await db.rawQuery(
      '''SELECT e.account_id FROM invoice_payments p LEFT JOIN entries e ON e.id = p.entry_id
         WHERE p.account_id = ? AND p.deleted_at IS NULL ORDER BY p.created_at DESC LIMIT 1''',
      [accountId],
    );
    return last.isEmpty ? null : last.first['account_id'] as String?;
  }

  /// What was billed before, with the price it had last.
  Future<Map<String, double>> usedLines(String accountId) async {
    final out = <String, double>{};
    for (final r in await db.rawQuery(
      '''SELECT what, price FROM invoice_lines WHERE account_id = ? AND deleted_at IS NULL
         ORDER BY updated_at DESC LIMIT 5000''',
      [accountId],
    )) {
      out.putIfAbsent(r['what'] as String, () => (r['price'] as num).toDouble());
    }
    return out;
  }

  Future<List<String>> notes(String accountId) async => [
    for (final r in await db.rawQuery(
      '''SELECT note, COUNT(*) AS n FROM invoice_payments
         WHERE account_id = ? AND deleted_at IS NULL AND note != ''
         GROUP BY note ORDER BY n DESC, MAX(occurred_at) DESC LIMIT 500''',
      [accountId],
    ))
      r['note'] as String,
  ];
}
