import 'dart:convert';
import 'dart:io';

import 'package:keepflow/core/utils/formatters.dart';
import 'package:keepflow/data/db/app_database.dart';
import 'package:keepflow/data/models/models.dart';
import 'package:keepflow/data/repositories/grocery_repository.dart';
import 'package:keepflow/data/repositories/ledger_repository.dart';
import 'package:keepflow/services/cloud_sync.dart';
import 'package:keepflow/state/grocery_controller.dart';
import 'package:keepflow/state/ledger_controller.dart';
import 'package:keepflow/state/settings_controller.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

var _n = 0;
final _made = DateTime(2027, 1, 1);

GroceryItem item(String id, String name, {double usual = 0, double price = 0, ShopUnit unit = ShopUnit.kg, DateTime? pricedAt}) => GroceryItem(
  id: id,
  accountId: 'a1',
  name: name,
  unit: unit,
  usual: usual,
  category: GroceryCategory.staples,
  price: price,
  pricedAt: pricedAt ?? (price > 0 ? _made : null),
  createdAt: _made,
  updatedAt: _made,
);

GroceryMonth month(DateTime m, {double budget = 0}) =>
    GroceryMonth(id: 'm${m.year}${m.month}', accountId: 'a1', month: m, budget: budget, createdAt: m, updatedAt: m);

GroceryLine line(GroceryMonth m, String id, {String? itemId, String name = '', double planned = 0, double price = 0}) => GroceryLine(
  id: id,
  accountId: 'a1',
  monthId: m.id,
  itemId: itemId,
  name: name,
  unit: ShopUnit.kg,
  planned: planned,
  price: price,
  createdAt: m.month,
  updatedAt: m.month,
);

GroceryPurchase buy(String lineId, double quantity, double price, DateTime on, {String shop = '', String? trip}) => GroceryPurchase(
  id: 'p${_n++}',
  accountId: 'a1',
  lineId: lineId,
  tripId: trip ?? 't${_n++}',
  quantity: quantity,
  price: price,
  boughtOn: on,
  shop: shop,
  createdBy: 'me',
  createdAt: on,
  updatedAt: on,
);

/// The cloud's REST API: without migration 0021 until [migrated]; [theirs] is what another device uploaded.
class _FakeCloud {
  final Database db;
  bool migrated = false;
  final uploads = <String, List<Map<String, dynamic>>>{};
  final theirs = <String, List<Map<String, dynamic>>>{};

  _FakeCloud(HttpServer server, this.db) {
    server.listen(_answer);
  }

  Future<void> _answer(HttpRequest req) async {
    final body = await utf8.decoder.bind(req).join();
    final table = req.uri.pathSegments.last;
    final res = req.response..headers.contentType = ContentType.json;
    if (req.uri.pathSegments.contains('rpc') || req.uri.pathSegments.contains('functions')) {
      res.write('[]');
    } else if (table.startsWith('grocery') && !migrated) {
      res.statusCode = 404;
      res.write(jsonEncode({'code': 'PGRST205', 'message': "Could not find the table 'public.$table'"}));
    } else if (req.method == 'POST') {
      final sent = jsonDecode(body);
      (uploads[table] ??= []).addAll(sent is List ? sent.cast() : [sent as Map<String, dynamic>]);
      res.statusCode = 201;
    } else if (table == 'account_members') {
      res.write(jsonEncode([for (final m in await db.query('account_members')) {...m, 'updated_at': m['joined_at']}]));
    } else {
      res.write(jsonEncode(theirs.remove(table) ?? const []));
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
  setUp(() => Fmt.currency = 'Rs');

  final march = DateTime(2027, 3), april = DateTime(2027, 4), today = DateTime(2027, 4, 20);

  test('20 kg of flour at 120 is 2,400 planned; 10 kg bought at 130 is 1,300 spent, 10 kg to buy, the price up 8%', () {
    final m = month(april, budget: 30000);
    final flour = item('flour', 'Flour', usual: 20, price: 120);
    final b = GroceryBook.of(
      items: [flour],
      months: [m],
      lines: [line(m, 'l1', itemId: 'flour', planned: 20, price: 120)],
      purchases: [buy('l1', 10, 130, DateTime(2027, 4, 3))],
      now: today,
    );
    final l = b.current!.line('l1')!;
    expect((l.plannedCost, l.spent, l.left, l.done, l.partly), (2400.0, 1300.0, 10.0, false, true));
    expect(priceChangeText(l.change), 'up 8%');
    expect(priceChangeText(b.changeSinceLastMonth(flour).percent), 'up 8%', reason: 'nothing before this month: against the planned price');
    expect((b.current!.planned, b.current!.spent, b.current!.left, b.current!.doneCount, b.current!.itemCount), (2400.0, 1300.0, 28700.0, 0, 1));
    expect(b.latestPrice(flour), 130);
  });

  test('a budget of 30,000 with 31,500 bought is over by 1,500; an extra counts in spent and shows as extra', () {
    final m = month(april, budget: 30000);
    final b = GroceryBook.of(
      items: [item('rice', 'Rice')],
      months: [m],
      lines: [
        line(m, 'l1', itemId: 'rice', planned: 100, price: 300),
        line(m, 'x', name: 'Candles', price: 50),
      ],
      purchases: [buy('l1', 100, 300, april), buy('x', 30, 50, april)],
      now: today,
    );
    final s = b.current!;
    expect((s.spent, s.left, s.overBudget), (31500.0, -1500.0, true));
    expect((s.line('x')!.extra, s.line('x')!.onList), (true, false));
    expect([for (final l in s.extras) l.name], ['Candles']);
    expect([for (final l in s.bought) l.id], ['l1', 'x']);
    expect(s.planned, 30000, reason: 'an extra was never planned');
    expect((s.itemCount, s.doneCount), (1, 1));
  });

  test('bought in two trips: both show, and it is done at the planned quantity; two people ticking it offline are both kept, over the plan', () {
    final m = month(april);
    final lines = [line(m, 'l1', itemId: 'oil', planned: 5, price: 500)];
    GroceryLineState after(List<GroceryPurchase> p) =>
        GroceryBook.of(items: [item('oil', 'Oil', unit: ShopUnit.litre)], months: [m], lines: lines, purchases: p, now: today).current!.line('l1')!;
    final one = buy('l1', 2, 500, DateTime(2027, 4, 2)), two = buy('l1', 3, 520, DateTime(2027, 4, 9));
    expect((after([one]).left, after([one]).done), (3.0, false));
    final both = after([two, one]);
    expect((both.purchases.length, both.left, both.done, both.over, both.spent), (2, 0.0, true, false, 2560.0));
    expect(both.purchases.first.id, one.id, reason: 'oldest first');
    final twice = after([one, two, buy('l1', 3, 510, DateTime(2027, 4, 9))]);
    expect((twice.done, twice.over, twice.bought), (true, true, 8.0));
  });

  test('price changes since last month and three months ago, the price typed later, and the cheapest shop', () {
    final jan = month(DateTime(2027, 1)), feb = month(DateTime(2027, 2)), mar = month(march), apr = month(april);
    final sugar = item('sugar', 'Sugar', price: 140, pricedAt: DateTime(2026, 12, 20));
    final b = GroceryBook.of(
      items: [sugar],
      months: [jan, feb, mar, apr],
      lines: [for (final m in [jan, feb, mar, apr]) line(m, 'l${m.month.month}', itemId: 'sugar', planned: 3, price: 140)],
      purchases: [
        buy('l1', 3, 150, DateTime(2027, 1, 5), shop: 'Al Fatah'),
        buy('l3', 3, 160, DateTime(2027, 3, 4), shop: 'Imtiaz'),
        buy('l4', 1, 176, DateTime(2027, 4, 4)),
      ],
      now: today,
    );
    final last = b.changeSinceLastMonth(sugar), three = b.changeSince(sugar, 3);
    expect((last.now, last.then, priceChangeText(last.percent)), (176.0, 160.0, 'up 10%'));
    expect((three.then, priceChangeText(three.percent)), (150.0, 'up 17%'), reason: 'the price at the end of January');
    expect(b.cheapestShop('sugar'), (shop: 'Al Fatah', price: 150.0));
    expect([for (final p in b.history('sugar')) p.price], [150, 160, 176]);
    expect(b.priceAt('sugar', DateTime(2026, 12)), null);

    final typed = item('sugar', 'Sugar', price: 165, pricedAt: DateTime(2027, 4, 10));
    final later = GroceryBook.of(items: [typed], months: [apr], lines: [line(apr, 'l4', itemId: 'sugar', planned: 3, price: 140)], purchases: [buy('l4', 1, 176, DateTime(2027, 4, 4))], now: today);
    expect(later.latestPrice(typed), 165, reason: 'typed after the last purchase');
    expect(priceChangeText(changePercent(100, 99.7)), 'no change');
    expect(priceChangeText(changePercent(100, 95)), 'down 5%');
  });

  group('on the device', () {
    final now = DateTime.now();
    final day = DateTime(now.year, now.month, now.day);
    late Directory dir;
    late LedgerRepository repo;
    late LedgerController ledger;
    late GroceryController g;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('cash_flow_grocery');
      SharedPreferences.setMockInitialValues({});
      final settings = SettingsController(await SharedPreferences.getInstance());
      final db = await AppDatabase.openWith(databaseFactoryFfi, '${dir.path}/cash_flow.db');
      repo = LedgerRepository(db, Actor(settings.userId, 'Ali'));
      ledger = LedgerController(repo, settings);
      await ledger.load();
      await ledger.selectAccount(await ledger.createAccount('Ration', type: AccountType.grocery));
      g = GroceryController(ledger);
      await g.load();
    });

    tearDown(() async {
      g.dispose();
      await repo.db.close();
      await dir.delete(recursive: true);
    });

    Future<void> setUpList() async {
      await g.addItems([
        (name: 'Flour', unit: ShopUnit.kg, usual: 20, category: GroceryCategory.staples, price: 120),
        (name: 'Milk', unit: ShopUnit.litre, usual: 30, category: GroceryCategory.dairy, price: 0),
        (name: 'Saffron', unit: ShopUnit.pack, usual: 0, category: GroceryCategory.other, price: 900),
      ]);
    }

    test('a new month has the usual quantities and the latest prices and nothing ticked; starting it on two devices writes the same rows', () async {
      await setUpList();
      final last = DateTime(day.year, day.month - 1);
      await g.startMonth(last, budget: 30000);
      final flour = g.book.items.firstWhere((i) => i.name == 'Flour');
      await g.buy(line: g.book.current!.lineOf(flour.id), quantity: 20, price: 130, on: last);
      expect(g.book.current!.lineOf(flour.id)!.done, true);

      await g.startMonth(DateTime(day.year, day.month), budget: g.book.suggestedBudget());
      final m = g.book.current!;
      expect(m.start, DateTime(day.year, day.month));
      expect(m.budget, 30000, reason: "last month's budget");
      expect([for (final l in m.lines) (l.name, l.planned, l.plannedPrice)], [('Flour', 20.0, 130.0), ('Milk', 30.0, 0.0)]);
      expect(m.lines.every((l) => l.purchases.isEmpty), true, reason: "last month's ticks are never copied");
      expect(g.book.months.first.spent, 2600, reason: 'last month keeps its own');
      expect(m.id, GroceryRepository.monthId(ledger.current!.id, m.start));
      expect(m.lineOf(flour.id)!.id, GroceryRepository.lineId(m.id, flour.id));

      final rows = await repo.db.query('grocery_lines', where: 'month_id = ?', whereArgs: [m.id]);
      await g.startMonth(DateTime(day.year, day.month), budget: 30000);
      expect(await repo.db.query('grocery_lines', where: 'month_id = ?', whereArgs: [m.id]), hasLength(rows.length));
    });

    test('a trip writes one Cash Out line; taking one purchase back writes it again for the rest', () async {
      await setUpList();
      await g.startMonth(DateTime(day.year, day.month), budget: 30000);
      final cash = await ledger.createAccount('Home');
      await g.load();
      final book = g.cashBooks.firstWhere((a) => a.id == cash.id);
      final m = g.book.current!;
      final flour = m.lines.firstWhere((l) => l.name == 'Flour'), milk = m.lines.firstWhere((l) => l.name == 'Milk');
      final trip = GroceryController.newTrip();
      await g.buy(line: flour, quantity: 10, price: 130, on: day, shop: 'Imtiaz', tripId: trip);
      final p2 = await g.buy(line: milk, quantity: 10, price: 200, on: day, shop: 'Imtiaz', tripId: trip);
      final extra = await g.buy(extra: (name: 'Candles', unit: ShopUnit.piece, category: GroceryCategory.other), quantity: 4, price: 50, on: day, tripId: trip);
      await g.finishTrip(trip, book);

      Future<List<Entry>> lines() => repo.entries(accountId: cash.id);
      var out = await lines();
      expect([for (final e in out) (e.type, e.amount)], [(EntryType.cashOut, 3500.0)]);
      expect(out.single.note, 'Grocery at Imtiaz: Flour, Milk, Candles');
      expect(g.trip(trip).every((p) => p.entryId == out.single.id), true);
      expect((g.book.current!.spent, g.book.current!.line(extra.lineId)!.extra), (3500.0, true));

      await g.undo(p2);
      out = await lines();
      expect([for (final e in out) e.amount], [1500.0], reason: 'the trip without the milk');
      expect(g.book.current!.lineOf(milk.line.itemId!)!.bought, 0);

      await g.buy(line: g.book.current!.line(milk.id), quantity: 2, price: 210, on: day, cashBook: book);
      expect([for (final e in await lines()) e.amount]..sort(), [420.0, 1500.0], reason: 'a single purchase with the tick is a trip of its own');

      await g.removeLine(g.book.current!.line(flour.id)!);
      expect(g.book.current!.line(flour.id)!.extra, true, reason: 'taken off the list after buying: it stays, as an extra');
      await g.deleteItem(g.book.items.firstWhere((i) => i.name == 'Milk'));
      expect(g.book.current!.line(milk.id)!.name, 'Milk', reason: 'its purchase keeps its name');
    });

    test('the starter list gets the same ids on every device; a line removed here but bought elsewhere counts; a new unit keeps what was bought', () async {
      final starter = [for (final x in groceryStarter.take(3)) (name: x.name, unit: x.unit, usual: x.usual, category: x.category, price: 0.0)];
      await g.addItems(starter, toMonth: false, starter: true);
      await g.addItems(starter, toMonth: false, starter: true);
      expect([for (final i in g.book.items) i.name], ['Flour', 'Rice', 'Sugar'], reason: 'set up twice, one list');
      expect(g.book.items.first.id, GroceryRepository.starterId(ledger.current!.id, 'Flour'));

      final last = DateTime(day.year, day.month - 1);
      await g.startMonth(last, budget: 0);
      final rice = g.book.items.firstWhere((i) => i.name == 'Rice');
      final l = g.book.current!.lineOf(rice.id)!;
      await g.buy(line: l, quantity: 5, price: 300, on: last);
      expect(g.book.current!.lineOf(rice.id)!.plannedCost, 1500, reason: 'a line with no price takes the first one paid');
      await g.startMonth(DateTime(day.year, day.month), budget: 0);
      final sugar = g.book.current!.lineOf(g.book.items.firstWhere((i) => i.name == 'Sugar').id)!;
      await g.removeLine(sugar);
      // The other person bought it before the removal reached them.
      await repo.db.insert('grocery_purchases', {
        ...buy(sugar.id, 3, 160, day).toRow(),
        'id': LedgerRepository.newId(),
        'account_id': ledger.current!.id,
        'trip_id': LedgerRepository.newId(),
      });
      await g.load();
      final back = g.book.current!.line(sugar.id)!;
      expect((back.extra, back.spent, g.book.current!.spent), (true, 480.0, 480.0));

      await g.updateItem(rice, (name: 'Rice', unit: ShopUnit.pack, usual: 1, category: GroceryCategory.staples, price: 1400));
      final now = g.book.items.firstWhere((i) => i.name == 'Rice');
      expect(g.book.months.first.lineOf(rice.id)!.qty(5), '5 kg', reason: 'last month was bought in kg');
      expect(g.book.current!.lineOf(rice.id)!.qty(1), '1 pack');
      expect((g.book.latestPrice(now), g.book.priceAt(rice.id, last)), (1400.0, null), reason: 'no price per kg is compared with a price per pack');
    });

    test('a database from before Grocery upgrades with nothing changed, and old backups restore', () async {
      final home = (await repo.accounts()).firstWhere((a) => a.name == 'Personal');
      await repo.addEntry(accountId: home.id, type: EntryType.cashOut, amount: 120, note: 'Milk', occurredAt: day);
      final before = await repo.dump();
      // Back to version 14: without this phase's tables.
      for (final t in [...AppDatabase.groceryTables, ...AppDatabase.bookingTables, ...AppDatabase.clinicTables]) {
        before.remove(t);
        await repo.db.execute('DROP TABLE $t');
      }
      await repo.db.delete('sync_outbox');
      await repo.db.setVersion(14);
      await repo.db.close();

      final db = await AppDatabase.openWith(databaseFactoryFfi, '${dir.path}/cash_flow.db');
      repo = LedgerRepository(db, repo.actor);
      expect(await db.getVersion(), AppDatabase.version);
      expect((await repo.entries(accountId: home.id)).single.note, 'Milk');
      for (final t in [...AppDatabase.groceryTables, ...AppDatabase.bookingTables, ...AppDatabase.clinicTables]) {
        expect(await db.query(t), isEmpty);
      }
      expect(await db.query('sync_outbox'), isEmpty, reason: 'nothing new to upload for old data');

      await GroceryRepository(repo).addItems(home.id, [(name: 'Rice', unit: ShopUnit.kg, usual: 5, category: GroceryCategory.staples, price: 0)]);
      expect([for (final r in await db.query('sync_outbox')) r['tbl']], ['grocery_items']);
      await repo.restore(before);
      expect(await db.query('grocery_items'), isEmpty);
      expect((await repo.entries(accountId: home.id)).single.amount, 120);
    });

    test('sync: the list waits for migration 0021, then uploads; a tick from the other person comes down', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final cloud = _FakeCloud(server, repo.db);
      await Supabase.initialize(
        url: 'http://127.0.0.1:${server.port}',
        publishableKey: 'test',
        authOptions: const FlutterAuthClientOptions(localStorage: EmptyLocalStorage(), detectSessionInUri: false),
      );
      await Supabase.instance.client.auth.recoverSession(
        jsonEncode({
          'access_token': 'test',
          'token_type': 'bearer',
          'user': {
            'id': '00000000-0000-4000-8000-000000000010',
            'aud': 'authenticated',
            'app_metadata': <String, Object>{},
            'user_metadata': <String, Object>{},
            'created_at': '2026-12-01T00:00:00Z',
          },
        }),
      );

      await setUpList();
      await g.startMonth(DateTime(day.year, day.month), budget: 30000);
      final flour = g.book.current!.lines.firstWhere((l) => l.name == 'Flour');
      await g.buy(line: flour, quantity: 10, price: 130, on: day);
      final sync = _Cloud(ledger, ledger.settings);
      await sync.start();
      expect((sync.status, sync.error), (SyncState.synced, null));
      expect(cloud.uploads['grocery_purchases'], isNull);

      cloud.migrated = true;
      final stamp = DateTime.now().toUtc().toIso8601String();
      cloud.theirs['grocery_purchases'] = [
        {
          'id': '00000000-0000-4000-8000-0000000000aa',
          'account_id': ledger.current!.id,
          'line_id': flour.id,
          'trip_id': '00000000-0000-4000-8000-0000000000bb',
          'quantity': 12,
          'price': 125,
          'bought_on': dayCode(day),
          'shop': 'Corner shop',
          'entry_id': null,
          'created_by': '00000000-0000-4000-8000-000000000020',
          'created_at': stamp,
          'updated_at': stamp,
          'deleted_at': null,
        },
      ];
      sync.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await sync.sync();
      expect((sync.status, sync.error), (SyncState.synced, null));
      expect(cloud.uploads['grocery_months']!.single['budget'], 30000);
      expect(cloud.uploads['grocery_lines'], hasLength(2));
      final up = cloud.uploads['grocery_purchases']!.single;
      expect((up['quantity'], up['price'], up['created_by']), (10, 130, '00000000-0000-4000-8000-000000000010'));
      expect(await repo.db.query('sync_outbox'), isEmpty);

      await g.load();
      final both = g.book.current!.line(flour.id)!;
      expect((both.purchases.length, both.bought, both.over, both.spent), (2, 22.0, true, 2800.0), reason: 'both ticks stay');
      sync.dispose();
    });
  });
}
