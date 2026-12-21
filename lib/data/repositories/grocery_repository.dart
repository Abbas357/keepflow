import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:uuid/uuid.dart';

import '../../core/utils/days.dart';
import '../models/models.dart';
import 'ledger_repository.dart';

typedef GroceryPlan = ({GroceryItem item, double quantity, double price});
typedef GroceryOneOff = ({String name, ShopUnit unit, GroceryCategory category});

/// Nothing here writes to `entries`, except the Cash Out line a trip is asked to write.
class GroceryRepository {
  final LedgerRepository ledger;

  GroceryRepository(this.ledger);

  Database get db => ledger.db;

  static String _monthCode(DateTime m) => '${m.year.toString().padLeft(4, '0')}-${m.month.toString().padLeft(2, '0')}';

  /// The same on every device (`grocery_month_id` in SQL gives the same).
  static String monthId(String accountId, DateTime month) => const Uuid().v5(Namespace.url.value, 'cashflow:grocery:$accountId:month:${_monthCode(month)}');

  /// An item's line in a month: the same on every device (`grocery_line_id` in SQL).
  static String lineId(String monthId, String itemId) => const Uuid().v5(Namespace.url.value, 'cashflow:grocery:$monthId:item:$itemId');

  static double cents(double v) => (v * 100).roundToDouble() / 100;

  static double thousandths(double v) => (v * 1000).roundToDouble() / 1000;

  static Map<String, Object?> get _gone {
    final now = isoNow();
    return {'deleted_at': now, 'updated_at': now};
  }

  Future<List<Map<String, Object?>>> _rows(String table, String accountId, [String orderBy = 'created_at']) =>
      db.query(table, where: 'deleted_at IS NULL AND account_id = ?', whereArgs: [accountId], orderBy: orderBy);

  Future<List<GroceryItem>> items(String accountId) async => [
    for (final r in await _rows('grocery_items', accountId, 'sort_order, name COLLATE NOCASE')) GroceryItem.fromRow(r),
  ];

  Future<List<GroceryMonth>> months(String accountId) async => [for (final r in await _rows('grocery_months', accountId, 'month')) GroceryMonth.fromRow(r)];

  /// A line removed on one device while bought on another still counts, as an extra.
  Future<List<GroceryLine>> lines(String accountId) async => [
    for (final r in await db.rawQuery(
      '''SELECT l.*, CASE WHEN l.deleted_at IS NULL THEN l.planned ELSE 0 END AS planned FROM grocery_lines l
         WHERE l.account_id = ? AND (l.deleted_at IS NULL
           OR EXISTS (SELECT 1 FROM grocery_purchases p WHERE p.line_id = l.id AND p.deleted_at IS NULL))
         ORDER BY l.created_at''',
      [accountId],
    ))
      GroceryLine.fromRow(r),
  ];

  Future<List<GroceryPurchase>> purchases(String accountId) async => [
    for (final r in await _rows('grocery_purchases', accountId, 'bought_on, created_at')) GroceryPurchase.fromRow(r),
  ];

  /// Upsert by id, bringing back a row deleted earlier; [keep] columns are not overwritten on an existing row.
  static Future<void> _put(DatabaseExecutor txn, String table, Map<String, Object?> row, {List<String> keep = const ['created_at']}) async {
    final full = {...row, 'deleted_at': null};
    final changed = await txn.update(table, {...full}..removeWhere((k, _) => keep.contains(k)), where: 'id = ?', whereArgs: [row['id']]);
    if (changed == 0) await txn.insert(table, full);
  }

  /// The starter list's ids come from the name, so setting up on two devices before a sync gives one list.
  static String starterId(String accountId, String name) =>
      const Uuid().v5(Namespace.url.value, 'cashflow:grocery:$accountId:starter:${name.trim().toLowerCase()}');

  /// New items go at the end of the list, in the order given.
  Future<List<GroceryItem>> addItems(
    String accountId,
    List<({String name, ShopUnit unit, double usual, GroceryCategory category, double price})> drafts, {
    String? alsoInMonth,
    bool starter = false,
  }) => db.transaction((txn) async {
    final top = await txn.rawQuery('SELECT MAX(sort_order) AS n FROM grocery_items WHERE account_id = ?', [accountId]);
    var order = ((top.first['n'] as num?)?.toInt() ?? -1) + 1;
    final now = DateTime.now();
    final out = <GroceryItem>[];
    for (final d in drafts) {
      if (d.name.trim().isEmpty) continue;
      final item = GroceryItem(
        id: starter ? starterId(accountId, d.name) : LedgerRepository.newId(),
        accountId: accountId,
        name: d.name.trim(),
        unit: d.unit,
        usual: thousandths(d.usual < 0 ? 0 : d.usual),
        category: d.category,
        sortOrder: order++,
        price: cents(d.price < 0 ? 0 : d.price),
        pricedAt: d.price > 0 ? now : null,
        createdAt: now,
        updatedAt: now,
      );
      await _put(txn, 'grocery_items', item.toRow());
      if (alsoInMonth != null && item.usual > 0) {
        await _putLine(txn, accountId, alsoInMonth, item: item, planned: item.usual, price: item.price);
      }
      out.add(item);
    }
    return out;
  });

  /// A changed price is dated now, so it counts as the latest until something is bought after it.
  /// A new unit reaches only the latest month's unbought line: what was bought keeps the unit it was bought in.
  Future<void> updateItem(
    GroceryItem old, {
    required String name,
    required ShopUnit unit,
    required double usual,
    required GroceryCategory category,
    required double price,
  }) => db.transaction((txn) async {
    final now = DateTime.now();
    final priced = cents(price < 0 ? 0 : price);
    if (unit != old.unit) {
      await txn.rawUpdate(
        '''UPDATE grocery_lines SET unit = ?, price = ?, updated_at = ?
           WHERE item_id = ? AND account_id = ? AND deleted_at IS NULL
             AND month_id = (SELECT id FROM grocery_months WHERE account_id = ? AND deleted_at IS NULL ORDER BY month DESC LIMIT 1)
             AND NOT EXISTS (SELECT 1 FROM grocery_purchases p WHERE p.line_id = grocery_lines.id AND p.deleted_at IS NULL)''',
        [unit.name, priced, toIso(now), old.id, old.accountId, old.accountId],
      );
    }
    await txn.update(
      'grocery_items',
      {
        'name': name.trim(),
        'unit': unit.name,
        'usual': thousandths(usual < 0 ? 0 : usual),
        'category': category.name,
        if (priced != old.price) ...{'price': priced, 'priced_at': toIso(now)},
        'updated_at': toIso(now),
      },
      where: 'id = ? AND account_id = ?',
      whereArgs: [old.id, old.accountId],
    );
  });

  /// Off the household list; its unbought line in [monthId] goes too. Lines with purchases keep their name.
  Future<void> deleteItem(GroceryItem item, {String? monthId}) => db.transaction((txn) async {
    await txn.update('grocery_items', _gone, where: 'id = ? AND account_id = ?', whereArgs: [item.id, item.accountId]);
    if (monthId == null) return;
    final id = lineId(monthId, item.id);
    if (!await _bought(txn, id)) {
      await txn.update('grocery_lines', _gone, where: 'id = ? AND deleted_at IS NULL', whereArgs: [id]);
    }
  });

  static Future<bool> _bought(DatabaseExecutor txn, String lineId) async =>
      (await txn.query('grocery_purchases', columns: ['id'], where: 'line_id = ? AND deleted_at IS NULL', whereArgs: [lineId], limit: 1)).isNotEmpty;

  static Future<String> _putLine(
    DatabaseExecutor txn,
    String accountId,
    String monthId, {
    GroceryItem? item,
    GroceryOneOff? oneOff,
    required double planned,
    required double price,
  }) async {
    final now = DateTime.now();
    final line = GroceryLine(
      id: item == null ? LedgerRepository.newId() : lineId(monthId, item.id),
      accountId: accountId,
      monthId: monthId,
      itemId: item?.id,
      name: item?.name ?? oneOff!.name.trim(),
      unit: item?.unit ?? oneOff!.unit,
      category: item?.category ?? oneOff!.category,
      planned: thousandths(planned < 0 ? 0 : planned),
      price: cents(price < 0 ? 0 : price),
      createdAt: now,
      updatedAt: now,
    );
    await _put(txn, 'grocery_lines', line.toRow());
    return line.id;
  }

  /// A new month from [plan] (the usual quantities at the latest prices). Starting it again on another device writes the same rows.
  Future<GroceryMonth> startMonth(String accountId, DateTime month, {required double budget, required List<GroceryPlan> plan}) => db.transaction((txn) async {
    final now = DateTime.now();
    final m = GroceryMonth(
      id: monthId(accountId, month),
      accountId: accountId,
      month: DateTime(month.year, month.month),
      budget: cents(budget < 0 ? 0 : budget),
      createdAt: now,
      updatedAt: now,
    );
    await _put(txn, 'grocery_months', m.toRow());
    for (final p in plan) {
      if (p.quantity <= 0) continue;
      final id = lineId(m.id, p.item.id);
      final had = await txn.query('grocery_lines', columns: ['id'], where: 'id = ? AND deleted_at IS NULL', whereArgs: [id]);
      if (had.isEmpty) await _putLine(txn, accountId, m.id, item: p.item, planned: p.quantity, price: p.price);
    }
    return m;
  });

  Future<void> setBudget(GroceryMonth m, double budget) => db.update(
    'grocery_months',
    {'budget': cents(budget < 0 ? 0 : budget), 'updated_at': isoNow()},
    where: 'id = ? AND account_id = ?',
    whereArgs: [m.id, m.accountId],
  );

  /// Something for this month only: an item of the list, or a one-off. An item already on the month's list gets [quantity] added.
  Future<String> addToMonth(String accountId, String monthId, {GroceryItem? item, GroceryOneOff? oneOff, required double quantity, required double price}) =>
      db.transaction((txn) async {
        if (item != null) {
          final had = await txn.query('grocery_lines', where: 'id = ? AND deleted_at IS NULL', whereArgs: [lineId(monthId, item.id)]);
          if (had.isNotEmpty) {
            final old = GroceryLine.fromRow(had.first);
            await txn.update('grocery_lines', {'planned': thousandths(old.planned + quantity), 'updated_at': isoNow()}, where: 'id = ?', whereArgs: [old.id]);
            return old.id;
          }
        }
        return _putLine(txn, accountId, monthId, item: item, oneOff: oneOff, planned: quantity, price: price);
      });

  Future<void> setPlanned(GroceryLine line, double quantity) => db.update(
    'grocery_lines',
    {'planned': thousandths(quantity < 0 ? 0 : quantity), 'deleted_at': null, 'updated_at': isoNow()},
    where: 'id = ? AND account_id = ?',
    whereArgs: [line.id, line.accountId],
  );

  /// Off this month's list. Something already bought stays, as an extra.
  Future<void> removeLine(GroceryLine line) => db.transaction((txn) async {
    if (await _bought(txn, line.id)) {
      await txn.update('grocery_lines', {'planned': 0, 'updated_at': isoNow()}, where: 'id = ?', whereArgs: [line.id]);
    } else {
      await txn.update('grocery_lines', _gone, where: 'id = ? AND account_id = ?', whereArgs: [line.id, line.accountId]);
    }
  });

  /// One purchase on a line, or on a new extra line. With [cashBook] the trip is finished at once with one Cash Out line.
  Future<GroceryPurchase> buy({
    required String accountId,
    required String monthId,
    String? lineId,
    GroceryItem? item,
    GroceryOneOff? extra,
    required double quantity,
    required double price,
    required DateTime on,
    String shop = '',
    String? tripId,
    String? cashBook,
  }) => db.transaction((txn) async {
    final q = thousandths(quantity);
    if (q <= 0) throw ArgumentError('Bought nothing');
    var line = lineId;
    if (line == null && item != null) {
      final id = GroceryRepository.lineId(monthId, item.id);
      final had = await txn.query('grocery_lines', columns: ['id'], where: 'id = ? AND deleted_at IS NULL', whereArgs: [id]);
      line = had.isNotEmpty ? id : await _putLine(txn, accountId, monthId, item: item, planned: 0, price: price);
    }
    line ??= await _putLine(txn, accountId, monthId, oneOff: extra, planned: 0, price: price);
    // Prices fill in as you shop: a line planned with no price takes the first one paid.
    if (price > 0) {
      await txn.update('grocery_lines', {'price': cents(price), 'updated_at': isoNow()}, where: 'id = ? AND price <= 0', whereArgs: [line]);
    }
    final now = DateTime.now();
    final p = GroceryPurchase(
      id: LedgerRepository.newId(),
      accountId: accountId,
      lineId: line,
      tripId: tripId ?? LedgerRepository.newId(),
      quantity: q,
      price: cents(price < 0 ? 0 : price),
      boughtOn: dayOf(on),
      shop: shop.trim(),
      createdBy: ledger.actor.id,
      createdAt: now,
      updatedAt: now,
    );
    await txn.insert('grocery_purchases', p.toRow());
    if (cashBook != null) await _record(txn, p.tripId, cashBook);
    return p;
  });

  /// Writes the trip's one Cash Out line for everything bought on it that has none yet.
  Future<void> finishTrip(String tripId, String cashBook) => db.transaction((txn) => _record(txn, tripId, cashBook));

  Future<void> _record(Transaction txn, String tripId, String cashBook) async {
    final rows = [
      for (final r in await txn.query('grocery_purchases', where: 'trip_id = ? AND deleted_at IS NULL AND entry_id IS NULL', whereArgs: [tripId]))
        GroceryPurchase.fromRow(r),
    ];
    if (rows.isEmpty) return;
    final cents = rows.fold(0, (s, p) => s + p.cents);
    if (cents <= 0) return;
    final entry = await ledger.addEntry(
      accountId: cashBook,
      type: EntryType.cashOut,
      amount: cents / 100,
      note: await _tripNote(txn, rows),
      occurredAt: rows.map((p) => p.boughtOn).reduce((a, b) => a.isAfter(b) ? a : b).add(const Duration(hours: 12)),
      txn: txn,
    );
    await txn.update(
      'grocery_purchases',
      {'entry_id': entry.id, 'updated_at': isoNow()},
      where: 'id IN (${List.filled(rows.length, '?').join(', ')})',
      whereArgs: [for (final p in rows) p.id],
    );
  }

  static Future<String> _tripNote(DatabaseExecutor txn, List<GroceryPurchase> rows) async {
    final names = <String>[];
    for (final id in {for (final p in rows) p.lineId}) {
      final l = await txn.rawQuery(
        '''SELECT COALESCE(i.name, l.name) AS name FROM grocery_lines l LEFT JOIN grocery_items i ON i.id = l.item_id
           WHERE l.id = ?''',
        [id],
      );
      if (l.isNotEmpty) names.add(l.first['name'] as String);
    }
    final shop = rows.map((p) => p.shop).firstWhere((s) => s.isNotEmpty, orElse: () => '');
    final what = names.length <= 3 ? names.join(', ') : '${names.take(3).join(', ')} and ${names.length - 3} more';
    return 'Grocery${shop.isEmpty ? '' : ' at $shop'}: $what';
  }

  /// Takes the purchase back. A trip's Cash Out line, when in a cash book this person can change, is written again for what is left of the trip.
  Future<void> undo(GroceryPurchase purchase, {required Set<String> cashBooks}) => db.transaction((txn) async {
    final live = await txn.query('grocery_purchases', where: 'id = ? AND account_id = ? AND deleted_at IS NULL', whereArgs: [purchase.id, purchase.accountId]);
    if (live.isEmpty) return;
    final p = GroceryPurchase.fromRow(live.first);
    await txn.update('grocery_purchases', _gone, where: 'id = ?', whereArgs: [p.id]);
    final entryId = p.entryId;
    if (entryId == null) return;
    final line = await txn.query('entries', where: 'id = ? AND deleted_at IS NULL', whereArgs: [entryId]);
    if (line.isEmpty || !cashBooks.contains(line.first['account_id'])) return;
    final book = line.first['account_id'] as String;
    await ledger.deleteEntry(Entry.fromRow(line.first), txn: txn);
    await txn.update('grocery_purchases', {'entry_id': null, 'updated_at': isoNow()}, where: 'entry_id = ? AND deleted_at IS NULL', whereArgs: [entryId]);
    await _record(txn, p.tripId, book);
  });

  Future<String?> lastCashBook(String accountId) async {
    final last = await db.rawQuery(
      '''SELECT e.account_id FROM grocery_purchases p LEFT JOIN entries e ON e.id = p.entry_id
         WHERE p.account_id = ? AND p.deleted_at IS NULL ORDER BY p.created_at DESC LIMIT 1''',
      [accountId],
    );
    return last.isEmpty ? null : last.first['account_id'] as String?;
  }
}
