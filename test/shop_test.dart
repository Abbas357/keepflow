import 'dart:convert';
import 'dart:io';

import 'package:keepflow/data/db/app_database.dart';
import 'package:keepflow/data/models/models.dart';
import 'package:keepflow/data/repositories/ledger_repository.dart';
import 'package:keepflow/data/repositories/shop_repository.dart';
import 'package:keepflow/services/cloud_sync.dart';
import 'package:keepflow/state/ledger_controller.dart';
import 'package:keepflow/state/settings_controller.dart';
import 'package:keepflow/state/shop_controller.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// The cloud's REST API: without migration 0011 until [migrated]. Rows put in [rows] come down on the next download.
class _FakeCloud {
  final Database db;
  bool migrated = false;
  final uploads = <String, List<Map<String, dynamic>>>{};
  final rows = <String, List<Map<String, Object?>>>{};

  _FakeCloud(HttpServer server, this.db) {
    server.listen(_answer);
  }

  Future<void> _answer(HttpRequest req) async {
    final body = await utf8.decoder.bind(req).join();
    final table = req.uri.pathSegments.last;
    final res = req.response..headers.contentType = ContentType.json;
    if (req.uri.pathSegments.contains('rpc') || req.uri.pathSegments.contains('functions')) {
      res.write('[]');
    } else if (table.startsWith('shop_') && !migrated) {
      res.statusCode = 404;
      res.write(jsonEncode({'code': 'PGRST205', 'message': "Could not find the table 'public.$table'"}));
    } else if (req.method == 'POST') {
      final sent = jsonDecode(body);
      (uploads[table] ??= []).addAll(sent is List ? sent.cast() : [sent as Map<String, dynamic>]);
      res.statusCode = 201;
    } else if (table == 'account_members') {
      res.write(jsonEncode([
        for (final m in await db.query('account_members')) {...m, 'updated_at': m['joined_at']},
      ]));
    } else {
      res.write(jsonEncode(rows[table] ?? const []));
    }
    await res.close();
  }
}

class _Cloud extends CloudSync {
  _Cloud(super.ledger, super.settings);

  @override
  bool get available => true;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;
  sqfliteFfiInit();

  late Directory dir;
  late LedgerRepository repo;
  late LedgerController ledger;
  late ShopController shop;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('cash_flow_shop');
    SharedPreferences.setMockInitialValues({});
    final settings = SettingsController(await SharedPreferences.getInstance());
    final db = await AppDatabase.openWith(databaseFactoryFfi, '${dir.path}/cash_flow.db');
    repo = LedgerRepository(db, Actor(settings.userId, 'Ali'));
    ledger = LedgerController(repo, settings);
    await ledger.load();
    await ledger.selectAccount(await ledger.createAccount('Corner Shop', type: AccountType.shop));
    shop = ShopController(ledger);
    await shop.load();
  });

  tearDown(() async {
    shop.dispose();
    await repo.db.close();
    await dir.delete(recursive: true);
  });

  Future<ShopProduct> product(
    String name, {
    String barcode = '',
    double price = 100,
    double cost = 0,
    double min = 0,
    double stock = 0,
  }) => shop.addProduct(
    ShopProduct(
      id: '',
      accountId: shop.accountId,
      name: name,
      barcode: barcode,
      price: price,
      cost: cost,
      minStock: min,
    ),
    opening: stock,
  );

  Future<List<Entry>> cashBook() => repo.entries(accountId: shop.accountId);

  test('ticket totals: same product merges, discounts in money or percent, wholesale, quick sale', () {
    const milk = ShopProduct(id: 'm', accountId: 'a', name: 'Milk', price: 120, cost: 100, wholesale: 110);
    const bread = ShopProduct(id: 'b', accountId: 'a', name: 'Bread', price: 80, unit: ShopUnit.pack);
    var t = Ticket.empty.add(milk).add(milk).add(bread, quantity: 3);
    expect(t.lines, hasLength(2));
    expect(t.lines.first.quantity, 2);
    expect(t.subtotal, 480);
    expect(t.itemCount, 5);

    t = t.withDiscount(10, percent: true);
    expect(t.discountAmount, 48);
    expect(t.total, 432);
    t = t.withDiscount(1000);
    expect(t.total, 0, reason: 'a discount never takes the total below zero');
    t = t.withDiscount(30);
    expect(t.total, 450);

    t = t.setQuantity(t.lines.last.key, 0);
    expect(t.lines.single.name, 'Milk');
    expect(t.total, 210);
    t = t.withWholesale(true, (id) => id == 'm' ? milk : null);
    expect(t.subtotal, 220);
    t = t.addQuick(null, 75);
    expect(t.subtotal, 295);
    expect(quantityFor(200, 160), 1.25, reason: 'Rs 200 of sugar at Rs 160 a kg');

    final back = Ticket.decode(t.encode());
    expect(back.total, t.total);
    expect(back.wholesale, isTrue);
    expect(back.lines.map((l) => l.quantity), [2, 1]);
  });

  test('stock levels: at or under the minimum is low, zero or less is out', () {
    expect(StockLevel.of(4, 3), StockLevel.ok);
    expect(StockLevel.of(3, 3), StockLevel.low);
    expect(StockLevel.of(1, 3), StockLevel.low);
    expect(StockLevel.of(0, 3), StockLevel.out);
    expect(StockLevel.of(-2, 0), StockLevel.out);
    expect(StockLevel.of(5, 0), StockLevel.ok);
  });

  test('scanning: a known code twice is one line of 2, an unknown one is offered, instant sale sells', () async {
    final milk = await product('Milk', barcode: '8964000000011', price: 120, stock: 10);
    expect((await shop.scan('8964000000011')).product?.id, milk.id);
    await shop.scan('8964000000011');
    expect(shop.ticket.lines.single.quantity, 2);
    expect(shop.ticket.total, 240);

    final unknown = await shop.scan('5000000000001');
    expect(unknown.unknown, isTrue);
    expect(unknown.code, '5000000000001');
    expect(shop.ticket.lines, hasLength(1));

    shop.clearTicket();
    shop.setInstantSale(true);
    final instant = await shop.scan('8964000000011');
    expect(instant.sale?.total, 120);
    expect(shop.ticket.isEmpty, isTrue);
    expect(shop.stockOf(milk.id), 9);
  });

  test('charging lowers stock and adds one Cash In line; undo puts both back', () async {
    final milk = await product('Milk', price: 120, cost: 100, min: 3, stock: 10);
    final eggs = await product('Eggs', price: 30, cost: 20, stock: 24);
    shop.addToTicket(milk, quantity: 2);
    shop.addToTicket(eggs, quantity: 12);
    shop.setDiscount(20);
    final sale = await shop.charge(received: 1000);

    expect(sale.total, 580);
    expect(sale.change, 420);
    expect(shop.stockOf(milk.id), 8);
    expect(shop.stockOf(eggs.id), 12);
    final lines = await cashBook();
    expect(lines.single.type, EntryType.cashIn);
    expect(lines.single.amount, 580);
    expect(lines.single.note, 'Sale 1');
    expect(shop.todayStats.profit, 580 - 200 - 240);
    expect(shop.ticket.isEmpty, isTrue);

    await shop.undoSale(sale);
    expect(shop.stockOf(milk.id), 10);
    expect(shop.stockOf(eggs.id), 24);
    expect(await cashBook(), isEmpty);
    expect(shop.today, isEmpty);

    await shop.correctStock(milk, 3, 'Counted');
    expect(shop.stockOf(milk.id), 3);
    expect(shop.levelOf(milk), StockLevel.low);
    expect(shop.reorder.single.id, milk.id);
  });

  test('credit: the unpaid part is owed, a payment and a return bring it down', () async {
    final rice = await product('Rice', price: 500, cost: 400, stock: 20);
    final sara = await shop.addPerson(name: 'Sara', phone: '03001234567');
    shop.addToTicket(rice, quantity: 4);
    shop.setCustomer(sara.id);
    final sale = await shop.charge(paid: 500, dueOn: DateTime.now().add(const Duration(days: 7)));

    expect(sale.owed, 1500);
    expect((await cashBook()).single.amount, 500, reason: 'only what was paid goes in the cash book');
    expect(shop.credit.person(sara.id)!.balance, 1500);
    expect(shop.credit.toGet, 1500);

    await shop.pay(sara, EntryType.cashIn, 600, method: PayMethod.wallet);
    expect(shop.credit.person(sara.id)!.balance, 900);
    expect((await cashBook()).map((e) => e.amount), containsAll([500, 600]));

    final again = (await shop.repo.sale(sale.id))!;
    await shop.returnItems(again, {again.lines.single.id: 1}, ShopRepository.unitRefund(again, again.lines.single));
    expect(shop.credit.person(sara.id)!.balance, 400);
    expect(shop.stockOf(rice.id), 17);
    expect(await cashBook(), hasLength(2), reason: 'a return on credit takes it off what is owed, with no Cash Out');

    final rest = (await shop.repo.sale(sale.id))!;
    await shop.returnItems(rest, {rest.lines.single.id: 3}, 1500, maxCredit: shop.credit.person(sara.id)!.balance);
    expect(shop.credit.person(sara.id)!.balance, 0, reason: 'no more off credit than is still owed');
    final out = (await cashBook()).where((e) => e.type == EntryType.cashOut).single;
    expect(out.amount, 1100, reason: 'the rest of the refund is paid back in cash');
    expect(shop.stockOf(rice.id), 20);
  });

  test('a return on a cash sale gives money back as Cash Out; restock on credit owes the supplier', () async {
    final oil = await product('Oil', price: 600, cost: 500, stock: 5);
    shop.addToTicket(oil, quantity: 2);
    final sale = await shop.charge();
    final s = (await shop.repo.sale(sale.id))!;
    await shop.returnItems(s, {s.lines.single.id: 1}, 600);
    expect(shop.stockOf(oil.id), 4);
    final out = (await cashBook()).where((e) => e.type == EntryType.cashOut).single;
    expect(out.amount, 600);
    expect(out.note, 'Return on sale 1');
    expect(shop.todayStats.sales, 600);
    expect(shop.todayStats.profit, 100);

    final hamid = await shop.addPerson(name: 'Hamid Traders');
    final bought = await shop.purchase(
      items: [(product: oil, quantity: 10, cost: 480, expiry: DateTime.now().add(const Duration(days: 10)))],
      supplier: hamid,
      paid: 3000,
    );
    expect(shop.stockOf(oil.id), 14);
    expect(shop.product(oil.id)!.cost, 480);
    expect(shop.credit.person(hamid.id)!.balance, -1800);
    expect(shop.credit.toGive, 1800);
    expect((await cashBook()).where((e) => e.note == 'Stock from Hamid Traders').single.amount, 3000);
    expect(shop.expiring().single.quantity, 10, reason: 'the oldest stock sells first, so the new lot is what is left');

    await shop.undoPurchase(bought.id);
    expect(shop.stockOf(oil.id), 4);
    expect(shop.credit.toGive, 0);
  });

  test('the till expects its opening cash plus cash sales, and not card sales', () async {
    final tea = await product('Tea', price: 250, stock: 50);
    await shop.openTill(1000);
    shop.addToTicket(tea, quantity: 2);
    await shop.charge();
    shop.addToTicket(tea);
    await shop.charge(method: PayMethod.card);
    expect(await shop.expectedCash(), 1500);
    final closed = await shop.closeTill(1450);
    expect(closed.difference, -50);
    expect(shop.till, isNull);
  });

  test('a database from before the Shop upgrades with nothing changed, and old backups restore', () async {
    final home = (await repo.accounts()).firstWhere((a) => a.name == 'Personal');
    await repo.addEntry(accountId: home.id, type: EntryType.cashOut, amount: 120, note: 'Milk', occurredAt: DateTime.now());
    final before = await repo.dump();
    // Back to version 4: without this phase's tables, or any later.
    for (final t in [...AppDatabase.shopTables, ...AppDatabase.savingsTables, ...AppDatabase.committeeTables, ...AppDatabase.billsTables, ...AppDatabase.groupTables, ...AppDatabase.rentTables, ...AppDatabase.feeTables, ...AppDatabase.staffTables, ...AppDatabase.projectTables, ...AppDatabase.invoiceTables, ...AppDatabase.groceryTables, ...AppDatabase.bookingTables, ...AppDatabase.clinicTables]) {
      before.remove(t);
      await repo.db.execute('DROP TABLE $t');
    }
    await repo.db.delete('sync_outbox');
    await repo.db.setVersion(4);
    await repo.db.close();

    final db = await AppDatabase.openWith(databaseFactoryFfi, '${dir.path}/cash_flow.db');
    repo = LedgerRepository(db, repo.actor);
    expect(await db.getVersion(), AppDatabase.version);
    expect((await repo.entries(accountId: home.id)).single.note, 'Milk');
    expect(await db.query('shop_products'), isEmpty);
    expect(await db.query('sync_outbox'), isEmpty, reason: 'nothing new to upload for old data');

    await ShopRepository(repo).addProduct(ShopProduct(id: '', accountId: home.id, name: 'Tea', price: 250));
    expect([for (final r in await db.query('sync_outbox')) r['tbl']], ['shop_products']);
    await repo.restore(before);
    expect(await db.query('shop_products'), isEmpty);
    expect((await repo.entries(accountId: home.id)).single.amount, 120);
  });

  test('sync: shop rows wait for migration 0011; two devices selling offline both count', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final cloud = _FakeCloud(server, repo.db);
    await Supabase.initialize(
      url: 'http://127.0.0.1:${server.port}',
      publishableKey: 'test',
      authOptions: const FlutterAuthClientOptions(localStorage: EmptyLocalStorage(), detectSessionInUri: false),
    );
    await Supabase.instance.client.auth.recoverSession(jsonEncode({
      'access_token': 'test',
      'token_type': 'bearer',
      'user': {
        'id': '00000000-0000-4000-8000-000000000005',
        'aud': 'authenticated',
        'app_metadata': <String, Object>{},
        'user_metadata': <String, Object>{},
        'created_at': '2026-12-01T00:00:00Z',
      },
    }));

    final milk = await product('Milk', price: 120, stock: 10);
    final sync = _Cloud(ledger, ledger.settings);
    await sync.start();
    expect(sync.status, SyncState.synced);
    expect(sync.error, isNull);
    expect(cloud.uploads['shop_products'], isNull);

    // The other phone has the shop as it was, and sells 3 while offline.
    final other = await AppDatabase.openWith(databaseFactoryFfi, '${dir.path}/other.db');
    addTearDown(other.close);
    for (final t in ['accounts', 'shop_products', 'shop_stock_moves']) {
      for (final r in await repo.db.query(t, where: t == 'accounts' ? 'id = ?' : 'account_id = ?', whereArgs: [shop.accountId])) {
        await other.insert(t, r, conflictAlgorithm: ConflictAlgorithm.replace);
      }
    }
    final phone = ShopRepository(LedgerRepository(other, Actor('00000000-0000-4000-8000-000000000009', 'Sana')));
    final line = Ticket.empty.add(milk, quantity: 3).lines.single.toSaleLine();
    await phone.sell(accountId: shop.accountId, lines: [line], paid: 360);

    // This one sells 2 meanwhile.
    shop.addToTicket(milk, quantity: 2);
    await shop.charge();
    expect(shop.stockOf(milk.id), 8);

    for (final t in ['shop_sales', 'shop_sale_lines', 'entries']) {
      cloud.rows[t] = await other.query(t, where: 'account_id = ?', whereArgs: [shop.accountId]);
    }
    cloud.migrated = true;
    sync.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await sync.sync();
    expect(sync.status, SyncState.synced);
    expect(sync.error, isNull);
    expect(cloud.uploads['shop_sales']!.single['total'], 240);
    expect(cloud.uploads['shop_products']!.single['name'], 'Milk');
    expect(await repo.db.query('sync_outbox'), isEmpty);

    await shop.load();
    expect(shop.stockOf(milk.id), 5, reason: '10 less 2 sold here and 3 sold on the other phone');
    expect(shop.today, hasLength(2));
    expect((await cashBook()).fold(0.0, (s, e) => s + e.amount), 600);
    sync.dispose();
  });
}
