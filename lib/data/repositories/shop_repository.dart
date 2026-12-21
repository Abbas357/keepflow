import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../models/models.dart';
import 'ledger_repository.dart';

typedef StockEvent = ({DateTime at, String label, double quantity, StockMove? move});

typedef ShopCredit = ({
  List<ShopSale> sales,
  List<ShopPurchase> purchases,
  List<ShopPayment> payments,
  List<(StockMove, String)> returnCredits,
});

/// Money that changes hands also writes a cash book line through [ledger] in the same transaction, so reports see every sale.
class ShopRepository {
  final LedgerRepository ledger;

  ShopRepository(this.ledger);

  Database get db => ledger.db;
  String get _me => ledger.actor.id;
  static String _id() => LedgerRepository.newId();

  static Map<String, Object?> _new(Map<String, Object?> row) {
    final now = isoNow();
    return {...row, 'created_at': now, 'updated_at': now};
  }

  static Map<String, Object?> get _gone {
    final now = isoNow();
    return {'deleted_at': now, 'updated_at': now};
  }

  static int _int(List<Map<String, Object?>> rows) => rows.isEmpty ? 0 : (rows.first.values.first as num? ?? 0).toInt();

  Future<ShopDetails> details(String accountId) async {
    final rows = await db.query('shop_settings', where: 'id = ? AND deleted_at IS NULL', whereArgs: [accountId]);
    return rows.isEmpty ? ShopDetails(accountId: accountId) : ShopDetails.fromRow(rows.first);
  }

  Future<void> saveDetails(ShopDetails d) async {
    final row = {
      'account_id': d.accountId,
      'address': d.address.trim(),
      'phone': d.phone.trim(),
      'footer': d.footer.trim(),
      'updated_at': isoNow(),
      'deleted_at': null,
    };
    final n = await db.update('shop_settings', row, where: 'id = ?', whereArgs: [d.accountId]);
    if (n == 0) await db.insert('shop_settings', _new({'id': d.accountId, ...row}));
  }

  Future<List<ShopCategory>> categories(String accountId) async => [
    for (final r in await db.query(
      'shop_categories',
      where: 'account_id = ? AND deleted_at IS NULL',
      whereArgs: [accountId],
      orderBy: 'sort_order, name COLLATE NOCASE',
    ))
      ShopCategory.fromRow(r),
  ];

  Future<ShopCategory> addCategory(String accountId, String name, int color) async {
    final count = _int(await db.rawQuery('SELECT COUNT(*) FROM shop_categories WHERE account_id = ?', [accountId]));
    final c = ShopCategory(id: _id(), accountId: accountId, name: name.trim(), color: color, sortOrder: count);
    await db.insert('shop_categories', _new(c.toRow()));
    return c;
  }

  Future<void> updateCategory(ShopCategory c) =>
      db.update('shop_categories', {...c.toRow(), 'updated_at': isoNow()}, where: 'id = ?', whereArgs: [c.id]);

  /// Its products stay, with no category.
  Future<void> deleteCategory(ShopCategory c) async {
    await db.transaction((txn) async {
      await txn.update('shop_categories', _gone, where: 'id = ?', whereArgs: [c.id]);
      await txn.update(
        'shop_products',
        {'category_id': null, 'updated_at': isoNow()},
        where: 'category_id = ? AND deleted_at IS NULL',
        whereArgs: [c.id],
      );
    });
  }

  Future<List<ShopProduct>> products(String accountId) async => [
    for (final r in await db.query(
      'shop_products',
      where: 'account_id = ? AND deleted_at IS NULL',
      whereArgs: [accountId],
      orderBy: 'name COLLATE NOCASE',
    ))
      ShopProduct.fromRow(r),
  ];

  Future<ShopProduct> addProduct(ShopProduct draft, {double opening = 0, DateTime? expiry}) async {
    final p = ShopProduct.fromRow({...draft.toRow(), 'id': _id()});
    await db.transaction((txn) async {
      await txn.insert('shop_products', _new(p.toRow()));
      if (opening != 0) {
        await _move(txn, p, StockKind.opening, opening, cost: p.cost, expiry: expiry);
      }
    });
    return p;
  }

  Future<void> updateProduct(ShopProduct p) =>
      db.update('shop_products', {...p.toRow(), 'updated_at': isoNow()}, where: 'id = ?', whereArgs: [p.id]);

  /// Old sales keep its name, price and cost.
  Future<void> deleteProduct(ShopProduct p) => db.update('shop_products', _gone, where: 'id = ?', whereArgs: [p.id]);

  /// Moves (returns only while their sale stands) less the lines of sales not undone.
  Future<Map<String, double>> stock(String accountId) async {
    final rows = await db.rawQuery(
      '''SELECT product_id, SUM(q) AS q FROM (
           SELECT m.product_id, m.quantity AS q FROM shop_stock_moves m
             LEFT JOIN shop_sales s ON s.id = m.sale_id
             WHERE m.account_id = ? AND m.deleted_at IS NULL AND s.deleted_at IS NULL
           UNION ALL
           SELECT l.product_id, -l.quantity AS q FROM shop_sale_lines l
             JOIN shop_sales s ON s.id = l.sale_id
             WHERE l.account_id = ? AND l.deleted_at IS NULL AND s.deleted_at IS NULL AND l.product_id IS NOT NULL
         ) GROUP BY product_id''',
      [accountId, accountId],
    );
    return {for (final r in rows) r['product_id'] as String: (r['q'] as num? ?? 0).toDouble()};
  }

  Future<List<StockMove>> lots(String accountId) async => [
    for (final r in await db.query(
      'shop_stock_moves',
      where: "account_id = ? AND deleted_at IS NULL AND kind IN ('opening', 'restock') AND quantity > 0",
      whereArgs: [accountId],
      orderBy: 'occurred_at DESC, created_at DESC',
    ))
      StockMove.fromRow(r),
  ];

  Future<StockMove> _move(
    DatabaseExecutor ex,
    ShopProduct p,
    StockKind kind,
    double quantity, {
    double cost = 0,
    String? purchaseId,
    String reason = '',
    DateTime? expiry,
    DateTime? at,
  }) async {
    final m = StockMove(
      id: _id(),
      accountId: p.accountId,
      productId: p.id,
      kind: kind,
      quantity: quantity,
      cost: cost,
      purchaseId: purchaseId,
      reason: reason,
      expiryOn: expiry,
      occurredAt: at ?? DateTime.now(),
      createdBy: _me,
    );
    await ex.insert('shop_stock_moves', _new(m.toRow()));
    return m;
  }

  Future<void> correct(ShopProduct p, {required double change, required String reason}) =>
      _move(db, p, StockKind.correction, change, cost: p.cost, reason: reason);

  Future<List<StockEvent>> history(ShopProduct p, {int limit = 200}) async {
    final moves = await db.rawQuery(
      '''SELECT m.*, s.number AS sale_number FROM shop_stock_moves m
         LEFT JOIN shop_sales s ON s.id = m.sale_id
         WHERE m.product_id = ? AND m.deleted_at IS NULL AND s.deleted_at IS NULL
         ORDER BY m.occurred_at DESC LIMIT ?''',
      [p.id, limit],
    );
    final sold = await db.rawQuery(
      '''SELECT l.quantity, s.number, s.occurred_at FROM shop_sale_lines l
         JOIN shop_sales s ON s.id = l.sale_id
         WHERE l.product_id = ? AND l.deleted_at IS NULL AND s.deleted_at IS NULL
         ORDER BY s.occurred_at DESC LIMIT ?''',
      [p.id, limit],
    );
    final events = <StockEvent>[
      for (final r in moves)
        () {
          final m = StockMove.fromRow(r);
          final label = switch (m.kind) {
            StockKind.returned => 'Returned from sale ${r['sale_number']}',
            StockKind.correction => m.reason.isEmpty ? 'Corrected' : 'Corrected: ${m.reason}',
            _ => m.kind.label,
          };
          return (at: m.occurredAt, label: label, quantity: m.quantity, move: m);
        }(),
      for (final r in sold)
        (
          at: fromIso(r['occurred_at'] as String),
          label: 'Sold, sale ${r['number']}',
          quantity: -(r['quantity'] as num).toDouble(),
          move: null,
        ),
    ]..sort((a, b) => b.at.compareTo(a.at));
    return events.take(limit).toList();
  }

  /// What was [paid] is one Cash In line; the rest is owed by [customerId].
  Future<ShopSale> sell({
    required String accountId,
    required List<SaleLine> lines,
    double discount = 0,
    required double paid,
    double received = 0,
    PayMethod method = PayMethod.cash,
    String? customerId,
    DateTime? dueOn,
    String note = '',
    DateTime? at,
  }) {
    final when = at ?? DateTime.now();
    final subtotal = lines.fold(0.0, (s, l) => s + l.total);
    final cut = discount.clamp(0.0, subtotal);
    final total = subtotal - cut;
    final pay = paid.clamp(0.0, total);
    return db.transaction((txn) async {
      final number =
          _int(await txn.rawQuery('SELECT MAX(number) FROM shop_sales WHERE account_id = ?', [accountId])) + 1;
      final id = _id();
      final entry = pay < 0.005
          ? null
          : await ledger.addEntry(
              accountId: accountId,
              type: EntryType.cashIn,
              amount: pay,
              note: method == PayMethod.cash ? 'Sale $number' : 'Sale $number (${method.label})',
              occurredAt: when,
              txn: txn,
            );
      final saved = [
        for (final l in lines)
          SaleLine(
            id: _id(),
            saleId: id,
            productId: l.productId,
            categoryId: l.categoryId,
            name: l.name,
            unit: l.unit,
            quantity: l.quantity,
            price: l.price,
            cost: l.cost,
          ),
      ];
      final sale = ShopSale(
        id: id,
        accountId: accountId,
        number: number,
        customerId: customerId,
        subtotal: subtotal,
        discount: cut,
        total: total,
        paid: pay,
        received: received,
        method: method,
        dueOn: total - pay >= 0.005 ? dueOn : null,
        note: note,
        entryId: entry?.id,
        occurredAt: when,
        createdBy: _me,
        lines: saved,
      );
      await txn.insert('shop_sales', _new(sale.toRow()));
      for (final l in saved) {
        await txn.insert('shop_sale_lines', _new(l.toRow(accountId)));
      }
      return sale;
    });
  }

  /// Its stock comes back, and its cash book lines (the sale and any refund) go.
  Future<void> undoSale(ShopSale sale) async {
    await db.transaction((txn) async {
      final returns = await txn.query(
        'shop_stock_moves',
        columns: ['entry_id'],
        where: 'sale_id = ? AND deleted_at IS NULL',
        whereArgs: [sale.id],
      );
      final gone = _gone;
      await txn.update('shop_sales', gone, where: 'id = ?', whereArgs: [sale.id]);
      for (final t in ['shop_sale_lines', 'shop_stock_moves']) {
        await txn.update(t, gone, where: 'sale_id = ? AND deleted_at IS NULL', whereArgs: [sale.id]);
      }
      await _dropEntries(txn, {sale.entryId, for (final r in returns) r['entry_id'] as String?});
    });
  }

  Future<void> _dropEntries(Transaction txn, Set<String?> ids) async {
    for (final id in ids.nonNulls) {
      final rows = await txn.query('entries', where: 'id = ? AND deleted_at IS NULL', whereArgs: [id]);
      if (rows.isNotEmpty) await ledger.deleteEntry(Entry.fromRow(rows.first), txn: txn);
    }
  }

  /// The sale's discount is spread over every line.
  static double unitRefund(ShopSale sale, SaleLine line) =>
      sale.subtotal <= 0 ? 0 : line.price * sale.total / sale.subtotal;

  static double creditLeft(ShopSale sale) {
    if (sale.customerId == null) return 0;
    final left = sale.owed - sale.returns.fold(0.0, (s, m) => s + m.credited);
    return left < 0.005 ? 0 : left;
  }

  /// The refund first comes off what the customer owes on this sale, up to [maxCredit]; the rest is a Cash Out line.
  Future<void> returnItems(
    ShopSale sale,
    Map<String, double> quantities, {
    required double refund,
    double maxCredit = double.infinity,
  }) async {
    final lines = [
      for (final l in sale.lines)
        if (l.productId != null && (quantities[l.id] ?? 0) > 0) (l, quantities[l.id]!),
    ];
    if (lines.isEmpty) return;
    final worth = lines.fold(0.0, (s, x) => s + unitRefund(sale, x.$1) * x.$2);
    final when = DateTime.now();
    final total = refund < 0 ? 0.0 : refund;
    var credit = creditLeft(sale);
    if (maxCredit < credit) credit = maxCredit < 0 ? 0 : maxCredit;
    if (total < credit) credit = total;
    final cash = total - credit;
    await db.transaction((txn) async {
      final entry = cash < 0.005
          ? null
          : await ledger.addEntry(
              accountId: sale.accountId,
              type: EntryType.cashOut,
              amount: cash,
              note: 'Return on sale ${sale.number}',
              occurredAt: when,
              txn: txn,
            );
      for (final (line, qty) in lines) {
        final share = worth <= 0 ? total / lines.length : total * unitRefund(sale, line) * qty / worth;
        final m = StockMove(
          id: _id(),
          accountId: sale.accountId,
          productId: line.productId!,
          kind: StockKind.returned,
          quantity: qty,
          cost: line.cost,
          saleId: sale.id,
          lineId: line.id,
          refund: share,
          credited: total <= 0 ? 0 : credit * share / total,
          entryId: entry?.id,
          occurredAt: when,
          createdBy: _me,
        );
        await txn.insert('shop_stock_moves', _new(m.toRow()));
      }
    });
  }

  /// [from] is included and [to] is not.
  Future<List<ShopSale>> sales(String accountId, {DateTime? from, DateTime? to, String? customerId}) =>
      _sales('s.account_id = ?', [accountId], from: from, to: to, customerId: customerId);

  Future<List<ShopSale>> _sales(
    String match,
    List<Object?> matchArgs, {
    DateTime? from,
    DateTime? to,
    String? customerId,
  }) async {
    final where = StringBuffer('$match AND s.deleted_at IS NULL');
    final args = <Object?>[...matchArgs];
    if (from != null) {
      where.write(' AND s.occurred_at >= ?');
      args.add(toIso(from));
    }
    if (to != null) {
      where.write(' AND s.occurred_at < ?');
      args.add(toIso(to));
    }
    if (customerId != null) {
      where.write(' AND s.customer_id = ?');
      args.add(customerId);
    }
    final rows = await db.rawQuery('SELECT s.* FROM shop_sales s WHERE $where ORDER BY s.occurred_at DESC', args);
    final lines = <String, List<SaleLine>>{};
    for (final r in await db.rawQuery(
      'SELECT l.* FROM shop_sale_lines l JOIN shop_sales s ON s.id = l.sale_id WHERE $where AND l.deleted_at IS NULL '
      'ORDER BY l.created_at',
      args,
    )) {
      (lines[r['sale_id'] as String] ??= []).add(SaleLine.fromRow(r));
    }
    final returns = <String, List<StockMove>>{};
    for (final r in await db.rawQuery(
      'SELECT m.* FROM shop_stock_moves m JOIN shop_sales s ON s.id = m.sale_id WHERE $where AND m.deleted_at IS NULL '
      'ORDER BY m.occurred_at',
      args,
    )) {
      (returns[r['sale_id'] as String] ??= []).add(StockMove.fromRow(r));
    }
    return [
      for (final r in rows)
        () {
          final s = ShopSale.fromRow(r);
          return s.withDetail(lines[s.id] ?? const [], returns[s.id] ?? const []);
        }(),
    ];
  }

  Future<ShopSale?> sale(String id) async => (await _sales('s.id = ?', [id])).firstOrNull;

  Future<Set<String>> soldSince(String accountId, DateTime since) async => {
    for (final r in await db.rawQuery(
      '''SELECT DISTINCT l.product_id FROM shop_sale_lines l JOIN shop_sales s ON s.id = l.sale_id
         WHERE l.account_id = ? AND l.deleted_at IS NULL AND s.deleted_at IS NULL
           AND l.product_id IS NOT NULL AND s.occurred_at >= ?''',
      [accountId, toIso(since)],
    ))
      r['product_id'] as String,
  };

  /// Each item becomes the product's cost. What was [paid] is a Cash Out line; the rest is owed to [supplier].
  Future<ShopPurchase> purchase({
    required String accountId,
    required List<({ShopProduct product, double quantity, double cost, DateTime? expiry})> items,
    Person? supplier,
    required double paid,
    PayMethod method = PayMethod.cash,
    String note = '',
    DateTime? at,
  }) {
    final when = at ?? DateTime.now();
    final total = items.fold(0.0, (s, i) => s + i.quantity * i.cost);
    final pay = paid.clamp(0.0, total);
    return db.transaction((txn) async {
      final entry = pay < 0.005
          ? null
          : await ledger.addEntry(
              accountId: accountId,
              type: EntryType.cashOut,
              amount: pay,
              note: supplier == null ? 'Stock bought' : 'Stock from ${supplier.name}',
              occurredAt: when,
              txn: txn,
            );
      final p = ShopPurchase(
        id: _id(),
        accountId: accountId,
        supplierId: supplier?.id,
        total: total,
        paid: pay,
        method: method,
        note: note,
        entryId: entry?.id,
        occurredAt: when,
        createdBy: _me,
      );
      await txn.insert('shop_purchases', _new(p.toRow()));
      for (final i in items) {
        await _move(
          txn,
          i.product,
          StockKind.restock,
          i.quantity,
          cost: i.cost,
          purchaseId: p.id,
          expiry: i.expiry,
          at: when,
        );
        if (i.cost > 0 && i.cost != i.product.cost) {
          await txn.update(
            'shop_products',
            {'cost': i.cost, 'updated_at': isoNow()},
            where: 'id = ?',
            whereArgs: [i.product.id],
          );
        }
      }
      return p;
    });
  }

  Future<List<ShopPurchase>> purchases(String accountId) async => [
    for (final r in await db.query(
      'shop_purchases',
      where: 'account_id = ? AND deleted_at IS NULL',
      whereArgs: [accountId],
      orderBy: 'occurred_at DESC',
    ))
      ShopPurchase.fromRow(r),
  ];

  Future<void> undoPurchase(String purchaseId) async {
    await db.transaction((txn) async {
      final rows = await txn.query('shop_purchases', where: 'id = ?', whereArgs: [purchaseId]);
      if (rows.isEmpty) return;
      final gone = _gone;
      await txn.update('shop_purchases', gone, where: 'id = ?', whereArgs: [purchaseId]);
      await txn.update(
        'shop_stock_moves',
        gone,
        where: 'purchase_id = ? AND deleted_at IS NULL',
        whereArgs: [purchaseId],
      );
      await _dropEntries(txn, {rows.first['entry_id'] as String?});
    });
  }

  Future<ShopPayment> pay({
    required Person person,
    required EntryType type,
    required double amount,
    PayMethod method = PayMethod.cash,
    String note = '',
    DateTime? at,
  }) {
    final when = at ?? DateTime.now();
    return db.transaction((txn) async {
      final entry = await ledger.addEntry(
        accountId: person.accountId,
        type: type,
        amount: amount,
        note: type.isIn ? 'Payment from ${person.name}' : 'Paid ${person.name}',
        occurredAt: when,
        txn: txn,
      );
      final p = ShopPayment(
        id: _id(),
        accountId: person.accountId,
        personId: person.id,
        type: type,
        method: method,
        amount: amount,
        note: note,
        entryId: entry.id,
        occurredAt: when,
        createdBy: _me,
      );
      await txn.insert('shop_payments', _new(p.toRow()));
      return p;
    });
  }

  Future<void> deletePayment(ShopPayment p) async {
    await db.transaction((txn) async {
      await txn.update('shop_payments', _gone, where: 'id = ?', whereArgs: [p.id]);
      await _dropEntries(txn, {p.entryId});
    });
  }

  Future<ShopCredit> credit(String accountId) async {
    final sales = [
      for (final r in await db.query(
        'shop_sales',
        where: 'account_id = ? AND deleted_at IS NULL AND customer_id IS NOT NULL',
        whereArgs: [accountId],
        orderBy: 'occurred_at',
      ))
        ShopSale.fromRow(r),
    ];
    final purchases = [
      for (final r in await db.query(
        'shop_purchases',
        where: 'account_id = ? AND deleted_at IS NULL AND supplier_id IS NOT NULL',
        whereArgs: [accountId],
        orderBy: 'occurred_at',
      ))
        ShopPurchase.fromRow(r),
    ];
    final payments = [
      for (final r in await db.query(
        'shop_payments',
        where: 'account_id = ? AND deleted_at IS NULL',
        whereArgs: [accountId],
        orderBy: 'occurred_at',
      ))
        ShopPayment.fromRow(r),
    ];
    final returns = [
      for (final r in await db.rawQuery(
        '''SELECT m.*, s.customer_id FROM shop_stock_moves m JOIN shop_sales s ON s.id = m.sale_id
           WHERE m.account_id = ? AND m.deleted_at IS NULL AND s.deleted_at IS NULL
             AND m.credited > 0 AND s.customer_id IS NOT NULL
           ORDER BY m.occurred_at''',
        [accountId],
      ))
        (StockMove.fromRow(r), r['customer_id'] as String),
    ];
    return (sales: sales, purchases: purchases, payments: payments, returnCredits: returns);
  }

  Future<List<ShopShift>> shifts(String accountId, {int limit = 60}) async => [
    for (final r in await db.query(
      'shop_shifts',
      where: 'account_id = ? AND deleted_at IS NULL',
      whereArgs: [accountId],
      orderBy: 'opened_at DESC',
      limit: limit,
    ))
      ShopShift.fromRow(r),
  ];

  Future<ShopShift> openTill(String accountId, double opening) async {
    final s = ShopShift(id: _id(), accountId: accountId, openedAt: DateTime.now(), opening: opening, createdBy: _me);
    await db.insert('shop_shifts', _new(s.toRow()));
    return s;
  }

  /// What it opened with, plus every cash book line since, less those paid by card, bank or wallet.
  Future<double> expectedCash(ShopShift shift) async {
    final since = toIso(shift.openedAt);
    final rows = await db.rawQuery(
      '''SELECT type, amount FROM entries
         WHERE account_id = ? AND deleted_at IS NULL AND created_at >= ?
           AND id NOT IN (
             SELECT entry_id FROM shop_sales WHERE account_id = ? AND method != 'cash' AND entry_id IS NOT NULL
             UNION SELECT entry_id FROM shop_payments WHERE account_id = ? AND method != 'cash' AND entry_id IS NOT NULL
             UNION SELECT entry_id FROM shop_purchases WHERE account_id = ? AND method != 'cash' AND entry_id IS NOT NULL)''',
      [shift.accountId, since, shift.accountId, shift.accountId, shift.accountId],
    );
    return rows.fold<double>(
      shift.opening,
      (s, r) => s + (r['type'] == 'in' ? 1 : -1) * (r['amount'] as num).toDouble(),
    );
  }

  Future<ShopShift> closeTill(ShopShift shift, {required double counted, String note = ''}) async {
    final expected = await expectedCash(shift);
    final closed = ShopShift(
      id: shift.id,
      accountId: shift.accountId,
      openedAt: shift.openedAt,
      opening: shift.opening,
      closedAt: DateTime.now(),
      counted: counted,
      expected: expected,
      note: note,
      createdBy: shift.createdBy,
    );
    await db.update('shop_shifts', {...closed.toRow(), 'updated_at': isoNow()}, where: 'id = ?', whereArgs: [shift.id]);
    return closed;
  }

  Future<String?> madeBy(String entryId) async {
    final sale = await db.query('shop_sales', columns: ['number'], where: 'entry_id = ?', whereArgs: [entryId]);
    if (sale.isNotEmpty) return 'sale ${sale.first['number']}';
    final back = await db.rawQuery(
      'SELECT s.number FROM shop_stock_moves m JOIN shop_sales s ON s.id = m.sale_id WHERE m.entry_id = ? LIMIT 1',
      [entryId],
    );
    if (back.isNotEmpty) return 'a return on sale ${back.first['number']}';
    if ((await db.query('shop_payments', columns: ['id'], where: 'entry_id = ?', whereArgs: [entryId])).isNotEmpty) {
      return 'a payment';
    }
    if ((await db.query('shop_purchases', columns: ['id'], where: 'entry_id = ?', whereArgs: [entryId])).isNotEmpty) {
      return 'a purchase of stock';
    }
    return null;
  }
}
