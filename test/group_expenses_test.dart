import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:keepflow/core/utils/formatters.dart';
import 'package:keepflow/data/db/app_database.dart';
import 'package:keepflow/data/models/models.dart';
import 'package:keepflow/data/repositories/ledger_repository.dart';
import 'package:keepflow/services/cloud_sync.dart';
import 'package:keepflow/state/group_controller.dart';
import 'package:keepflow/state/ledger_controller.dart';
import 'package:keepflow/state/settings_controller.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

final _made = DateTime(2026, 6, 1);

Person person(String id) => Person(id: id, accountId: 'g', name: id, createdAt: _made, updatedAt: _made);

GroupMember member(String id, {String? user}) =>
    GroupMember(accountId: 'g', personId: id, userId: user, createdAt: _made, updatedAt: _made);

List<SplitInput> each(Map<String, double> values) => [
  for (final MapEntry(key: id, value: v) in values.entries) (personId: id, value: v),
];

typedef Saved = ({GroupExpense expense, List<GroupPart> payers, List<GroupPart> shares});

var _n = 0;

Saved spend(double amount, Map<String, double> paid, SplitResult split, {String? rev}) {
  final id = 'e${_n++}';
  final r = rev ?? 'r$id';
  GroupPart part(String who, int cents) => GroupPart(
    id: '$id$who${_n++}',
    accountId: 'g',
    expenseId: id,
    rev: r,
    personId: who,
    amount: cents / 100,
    createdAt: _made,
    updatedAt: _made,
  );
  expect(split.ok, isTrue, reason: split.error);
  return (
    expense: GroupExpense(
      id: id,
      accountId: 'g',
      what: 'Thing $id',
      amount: amount,
      rev: 'r$id',
      occurredAt: _made.add(Duration(minutes: _n)),
      createdBy: 'me',
      createdAt: _made,
      updatedAt: _made,
    ),
    payers: [for (final MapEntry(key: who, value: v) in paid.entries) part(who, toCents(v))],
    shares: [for (final MapEntry(key: who, value: c) in split.parts.entries) part(who, c)],
  );
}

GroupSettlement paying(String from, String to, double amount) => GroupSettlement(
  id: 's${_n++}',
  accountId: 'g',
  fromId: from,
  toId: to,
  amount: amount,
  occurredAt: _made.add(Duration(minutes: _n)),
  createdBy: 'me',
  createdAt: _made,
  updatedAt: _made,
);

GroupBook bookOf(List<String> names, List<Saved> spent, {List<GroupSettlement> settled = const [], String? me}) =>
    GroupBook.of(
      members: [for (final n in names) member(n, user: n == me ? 'user-$n' : null)],
      people: [for (final n in names) person(n)],
      expenses: [for (final s in spent) s.expense],
      payers: [for (final s in spent) ...s.payers],
      shares: [for (final s in spent) ...s.shares],
      settlements: settled,
      me: me == null ? null : 'user-$me',
    );

Map<String, int> balancesOf(GroupBook b) => {for (final p in b.people) p.id: b.balanceOf(p.id).cents};

Map<String, int> after(Map<String, int> balances, List<SettleStep> steps) {
  final out = Map.of(balances);
  for (final s in steps) {
    out[s.from] = out[s.from]! + s.cents;
    out[s.to] = out[s.to]! - s.cents;
  }
  return out;
}

/// The cloud's REST API: without migration 0015 until [migrated].
class _FakeCloud {
  final Database db;
  bool migrated = false;
  final uploads = <String, List<Map<String, dynamic>>>{};

  _FakeCloud(HttpServer server, this.db) {
    server.listen(_answer);
  }

  Future<void> _answer(HttpRequest req) async {
    final body = await utf8.decoder.bind(req).join();
    final table = req.uri.pathSegments.last;
    final res = req.response..headers.contentType = ContentType.json;
    if (req.uri.pathSegments.contains('rpc') || req.uri.pathSegments.contains('functions')) {
      res.write('[]');
    } else if (table.startsWith('group_') && !migrated) {
      res.statusCode = 404;
      res.write(jsonEncode({'code': 'PGRST205', 'message': "Could not find the table 'public.$table'"}));
    } else if (req.method == 'POST') {
      final sent = jsonDecode(body);
      (uploads[table] ??= []).addAll(sent is List ? sent.cast() : [sent as Map<String, dynamic>]);
      res.statusCode = 201;
    } else if (table == 'account_members') {
      res.write(
        jsonEncode([
          for (final m in await db.query('account_members')) {...m, 'updated_at': m['joined_at']},
        ]),
      );
    } else {
      res.write('[]');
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
  group('splits', () {
    test('three people, one pays 3,000 split equally: the other two each owe the payer 1,000', () {
      final split = splitExpense(GroupSplit.equal, 3000, each({'Ali': 1, 'Sara': 1, 'Hina': 1}));
      expect(split.parts, {'Ali': 100000, 'Sara': 100000, 'Hina': 100000});
      final book = bookOf(['Ali', 'Sara', 'Hina'], [spend(3000, {'Ali': 3000}, split)]);
      expect(balancesOf(book), {'Ali': 200000, 'Sara': -100000, 'Hina': -100000});
      expect(
        book.suggestions,
        unorderedEquals([(from: 'Sara', to: 'Ali', cents: 100000), (from: 'Hina', to: 'Ali', cents: 100000)]),
      );
      expect(book.spent, 300000);
    });

    test('an amount that does not divide evenly loses nothing to rounding, in every way of splitting', () {
      expect(splitExpense(GroupSplit.equal, 100, each({'a': 1, 'b': 1, 'c': 1})).parts, {'a': 3334, 'b': 3333, 'c': 3333});
      expect(splitExpense(GroupSplit.equal, 0.05, each({'a': 1, 'b': 1, 'c': 1})).parts, {'a': 2, 'b': 2, 'c': 1});
      expect(splitExpense(GroupSplit.shares, 100.01, each({'a': 2, 'b': 1})).parts, {'a': 6667, 'b': 3334});
      expect(
        splitExpense(GroupSplit.percent, 10, each({'a': 33.33, 'b': 33.33, 'c': 33.34})).parts,
        {'a': 333, 'b': 333, 'c': 334},
      );
      expect(splitExpense(GroupSplit.exact, 10.5, each({'a': 7.25, 'b': 3.25})).parts, {'a': 725, 'b': 325});

      // The parts always add up to the amount, whatever it is.
      final random = math.Random(9);
      for (var i = 0; i < 500; i++) {
        final total = (random.nextInt(10000000) + 1) / 100;
        final n = random.nextInt(7) + 1;
        final people = {for (var k = 0; k < n; k++) 'p$k': (random.nextInt(500) + 1) / 100};
        for (final how in [GroupSplit.equal, GroupSplit.shares]) {
          final parts = splitExpense(how, total, each(people)).parts.values;
          expect(parts.fold<int>(0, (a, c) => a + c), toCents(total), reason: '$how $total $people');
        }
        final cut = apportion(10000, [for (var k = 0; k < n; k++) random.nextInt(9) + 1]);
        final percents = {for (var k = 0; k < n; k++) 'p$k': cut[k] / 100};
        final parts = splitExpense(GroupSplit.percent, total, each(percents)).parts.values;
        expect(parts.fold<int>(0, (a, c) => a + c), toCents(total), reason: 'percent $total $percents');
      }
    });

    test('a split by percentage, shares or exact amounts that does not add up cannot be saved', () {
      final percent = splitExpense(GroupSplit.percent, 1000, each({'a': 50, 'b': 40}));
      expect((percent.ok, percent.error), (false, 'The percentages add up to 90%, not 100%'));
      expect(splitExpense(GroupSplit.percent, 1000, each({'a': 60, 'b': 50})).ok, isFalse);
      expect(splitExpense(GroupSplit.shares, 1000, each({'a': 0, 'b': 0})).ok, isFalse);
      expect(splitExpense(GroupSplit.shares, 1000, each({'a': -1, 'b': 2})).ok, isFalse);
      expect(splitExpense(GroupSplit.equal, 1000, each({'a': 0})).ok, isFalse);
      expect(splitExpense(GroupSplit.equal, 0, each({'a': 1})).ok, isFalse);
      expect(splitExpense(GroupSplit.exact, 1000, each({'a': 600, 'b': 300})).error, '${Fmt.money(100)} still to split');
      expect(
        splitExpense(GroupSplit.exact, 1000, each({'a': 600, 'b': 500})).error,
        '${Fmt.money(100)} more than the amount',
      );
      expect(splitExpense(GroupSplit.exact, 1000, each({'a': 600, 'b': 400})).ok, isTrue);

      // Who paid must add up to the amount too.
      ExpenseDraft draft(Map<String, double> paid) => ExpenseDraft(
        what: 'Hotel',
        amount: 9000,
        at: _made,
        split: GroupSplit.equal,
        payers: each(paid),
        inputs: each({'a': 1, 'b': 1}),
      );
      expect(draft({'a': 5000, 'b': 3000}).paid.error, '${Fmt.money(1000)} not paid by anyone yet');
      expect(draft({'a': 5000, 'b': 4000}).paid.parts, {'a': 500000, 'b': 400000});
    });
  });

  group('balances and settling up', () {
    test('balances add up to zero with several payers, every split and payments made', () {
      final names = ['a', 'b', 'c', 'd'];
      final book = bookOf(
        names,
        [
          spend(1000, {'a': 1000}, splitExpense(GroupSplit.equal, 1000, each({'a': 1, 'b': 1, 'c': 1}))),
          spend(
            2500,
            {'b': 1500, 'c': 1000},
            splitExpense(GroupSplit.percent, 2500, each({'a': 10, 'b': 20, 'c': 30, 'd': 40})),
          ),
          spend(700.5, {'d': 700.5}, splitExpense(GroupSplit.shares, 700.5, each({'a': 1, 'd': 2}))),
          spend(300, {'a': 300}, splitExpense(GroupSplit.exact, 300, each({'c': 100, 'd': 200}))),
        ],
        settled: [paying('d', 'a', 250)],
      );
      final b = balancesOf(book);
      expect(b.values.fold<int>(0, (a, c) => a + c), 0);
      expect(book.balanceOf('a').paid, 130000);
      expect(book.balanceOf('a').share, 33334 + 25000 + 23350);
      expect(b['a'], 130000 - 81684 - 25000);
      expect(book.spent, 450050);
      expect(after(b, book.suggestions).values.every((c) => c == 0), isTrue);
    });

    test('suggested payments settle everyone to zero and are never more than people minus one', () {
      final random = math.Random(4);
      for (var i = 0; i < 400; i++) {
        final n = random.nextInt(i < 300 ? 9 : 24) + 2;
        final balances = {for (var k = 0; k < n - 1; k++) 'p$k': (random.nextInt(21) - 10) * 500};
        balances['p${n - 1}'] = -balances.values.fold<int>(0, (a, c) => a + c);
        final steps = fewestPayments([for (final e in balances.entries) (id: e.key, cents: e.value)]);
        expect(after(balances, steps).values.every((c) => c == 0), isTrue, reason: '$balances');
        final open = balances.values.where((c) => c != 0).length;
        expect(steps.length, lessThanOrEqualTo(math.max(0, open - 1)), reason: '$balances');
        expect(steps.every((s) => s.cents > 0 && s.from != s.to), isTrue);
      }

      // Pairs that owe each other exactly settle on their own: 4 payments for 6 people, where paying the largest first would need 5.
      final steps = fewestPayments([
        (id: 'a', cents: 300),
        (id: 'b', cents: 300),
        (id: 'c', cents: 200),
        (id: 'd', cents: 200),
        (id: 'e', cents: -500),
        (id: 'f', cents: -500),
      ]);
      expect(steps, hasLength(4));
      expect(
        fewestPayments([(id: 'a', cents: 500), (id: 'b', cents: -200), (id: 'c', cents: 200), (id: 'd', cents: -500)]),
        unorderedEquals([(from: 'd', to: 'a', cents: 500), (from: 'b', to: 'c', cents: 200)]),
      );
      expect(fewestPayments([(id: 'a', cents: 0), (id: 'b', cents: 0)]), isEmpty);
    });

    test('recording the suggested payments leaves every balance at zero', () {
      final names = ['a', 'b', 'c', 'd', 'e'];
      final spent = [
        spend(5000, {'a': 5000}, splitExpense(GroupSplit.equal, 5000, each({for (final n in names) n: 1}))),
        spend(1234.56, {'b': 1000, 'c': 234.56}, splitExpense(GroupSplit.shares, 1234.56, each({'b': 1, 'd': 3, 'e': 2}))),
        spend(99.99, {'e': 99.99}, splitExpense(GroupSplit.equal, 99.99, each({'a': 1, 'c': 1, 'e': 1}))),
      ];
      final book = bookOf(names, spent);
      expect(book.suggestions, isNotEmpty);
      expect(book.suggestions.length, lessThanOrEqualTo(names.length - 1));
      final settled = bookOf(
        names,
        spent,
        settled: [for (final s in book.suggestions) paying(s.from, s.to, fromCents(s.cents))],
      );
      expect(balancesOf(settled).values.every((c) => c == 0), isTrue);
      expect(settled.suggestions, isEmpty);
      expect(settled.settled, isTrue);
    });

    test('an expense whose parts are still arriving counts nowhere; each sees the group from their side', () {
      final done = spend(600, {'a': 600}, splitExpense(GroupSplit.equal, 600, each({'a': 1, 'b': 1})));
      // Parts of an older version of an expense, kept by another device.
      final stale = spend(900, {'b': 900}, splitExpense(GroupSplit.equal, 900, each({'a': 1, 'b': 1})), rev: 'old');
      final book = bookOf(['a', 'b'], [done, stale], me: 'b');
      expect(book.spent, 60000);
      expect((book.lines.whereType<ExpenseLine>().where((l) => !l.complete)).single.expense.amount, 900);
      expect(balancesOf(book), {'a': 30000, 'b': -30000});
      expect((book.me!.id, book.me!.label, book.person('a')!.label), ('b', 'You', 'a'));
      expect(book.busy('a'), isTrue);
      expect(
        groupSummary('Dinner', book),
        'Dinner\nTotal spent: ${Fmt.money(600)} (1 expense)\n\nBalances\n'
        'a: paid ${Fmt.money(600)}, share ${Fmt.money(300)}, gets back ${Fmt.money(300)}\n'
        'b: paid ${Fmt.money(0)}, share ${Fmt.money(300)}, owes ${Fmt.money(300)}\n\n'
        'To settle up\nb pays a ${Fmt.money(300)}',
      );
      expect(settleReminder('Dinner', bookOf(['a', 'b'], [done], me: 'a'), book.suggestions.single),
          'Hi b, for Dinner you owe me ${Fmt.money(300)}. Thank you!');
    });
  });

  group('on the device', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    HttpOverrides.global = null;
    sqfliteFfiInit();

    final today = dayOf(DateTime.now());
    late Directory dir;
    late LedgerRepository repo;
    late LedgerController ledger;
    late GroupController c;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('cash_flow_group');
      SharedPreferences.setMockInitialValues({'profile_name': 'Abbas'});
      final settings = SettingsController(await SharedPreferences.getInstance());
      final db = await AppDatabase.openWith(databaseFactoryFfi, '${dir.path}/cash_flow.db');
      repo = LedgerRepository(db, Actor(settings.userId, 'Abbas'));
      ledger = LedgerController(repo, settings);
      await ledger.load();
      await ledger.selectAccount(await ledger.createAccount('Trip to Hunza', type: AccountType.group));
      c = GroupController(ledger);
      await c.load();
    });

    tearDown(() async {
      c.dispose();
      await repo.db.close();
      await dir.delete(recursive: true);
    });

    NewGroupPerson named(String name) => (name: name, phone: '', email: '', person: null);

    ExpenseDraft draft(double amount, Map<String, double> paid, Map<String, double> split, {GroupSplit? how}) =>
        ExpenseDraft(
          what: 'Hotel',
          amount: amount,
          at: today,
          split: how ?? GroupSplit.equal,
          payers: each(paid),
          inputs: each(split),
        );

    test('set up with me first; edit an expense, leave, settle up and nothing is lost', () async {
      await c.setUp([named('Sara'), named('Ali')]);
      final [me, sara, ali] = c.book.people;
      expect((me.name, me.isMe, sara.name, ali.name), ('Abbas', true, 'Sara', 'Ali'));
      expect(await repo.entries(accountId: c.accountId), isEmpty, reason: 'a group is no cash book');

      final hotel = await c.saveExpense(draft(3000, {me.id: 3000}, {me.id: 1, sara.id: 1, ali.id: 1}));
      expect(c.book.balanceOf(me.id).cents, 200000);

      // Edited: Sara paid half, split by shares. The old parts are gone.
      await c.saveExpense(
        draft(3000, {me.id: 1500, sara.id: 1500}, {me.id: 2, sara.id: 1}, how: GroupSplit.shares),
        old: hotel,
      );
      expect(c.book.balanceOf(me.id).cents, 150000 - 200000);
      expect(c.book.balanceOf(ali.id).cents, 0);
      expect(await repo.db.query('group_expense_shares', where: 'deleted_at IS NULL'), hasLength(2));
      expect((await repo.db.query('group_expense_shares', where: 'deleted_at IS NOT NULL')).length, 3);
      expect(
        () => c.saveExpense(draft(3000, {me.id: 3000}, {me.id: 50, sara.id: 40}, how: GroupSplit.percent)),
        throwsStateError,
      );

      // Ali has no expenses and can be removed; Sara can only leave.
      await c.remove(ali);
      expect(c.book.people.map((p) => p.name), ['Abbas', 'Sara']);
      expect(() => c.remove(c.book.person(sara.id)!), throwsStateError);
      await c.setLeft(c.book.person(sara.id)!, true);
      expect(c.book.active.map((p) => p.name), ['Abbas']);
      expect(c.book.balanceOf(sara.id).cents, 50000);

      final step = c.book.suggestions.single;
      expect((step.from, step.to, step.cents), (me.id, sara.id, 50000));
      await c.settle(from: step.from, to: step.to, amount: fromCents(step.cents), at: today);
      expect(c.book.settled, isTrue);
      expect(c.book.lines.first, isA<SettlementLine>());
    });

    test('someone the group is shared with picks which one they are', () async {
      await c.setUp([named('Sara')]);
      final sara = c.book.person(c.book.people.last.id)!;
      ledger.repo.actor = const Actor('sara-user', 'Sara');
      await c.load();
      expect(c.book.me, isNull);
      await c.linkMe(sara);
      expect(c.book.me!.id, sara.id);
      expect((await repo.db.query('group_members', where: 'user_id = ?', whereArgs: ['sara-user'])).length, 1);
    });

    test('a database from before Group Expenses upgrades with nothing changed, and old backups restore', () async {
      final home = (await repo.accounts()).firstWhere((a) => a.name == 'Personal');
      await repo.addEntry(accountId: home.id, type: EntryType.cashOut, amount: 120, note: 'Milk', occurredAt: today);
      final before = await repo.dump();
      // Back to version 8: without this phase's tables, or any later.
      for (final t in [...AppDatabase.groupTables, ...AppDatabase.rentTables, ...AppDatabase.feeTables, ...AppDatabase.staffTables, ...AppDatabase.projectTables, ...AppDatabase.invoiceTables, ...AppDatabase.groceryTables, ...AppDatabase.bookingTables, ...AppDatabase.clinicTables]) {
        before.remove(t);
        await repo.db.execute('DROP TABLE $t');
      }
      await repo.db.delete('sync_outbox');
      await repo.db.setVersion(8);
      await repo.db.close();

      final db = await AppDatabase.openWith(databaseFactoryFfi, '${dir.path}/cash_flow.db');
      repo = LedgerRepository(db, repo.actor);
      expect(await db.getVersion(), AppDatabase.version);
      expect((await repo.entries(accountId: home.id)).single.note, 'Milk');
      expect(await db.query('group_expenses'), isEmpty);
      expect(await db.query('sync_outbox'), isEmpty, reason: 'nothing new to upload for old data');

      await db.insert('group_members', member('x').toRow()..['account_id'] = home.id..['id'] = 'x');
      expect([for (final r in await db.query('sync_outbox')) r['tbl']], ['group_members']);
      await repo.restore(before);
      expect(await db.query('group_members'), isEmpty);
      expect((await repo.entries(accountId: home.id)).single.amount, 120);
    });

    test('sync: the group waits for migration 0015 while its people upload, then it uploads', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final cloud = _FakeCloud(server, repo.db);
      await Supabase.initialize(
        url: 'http://127.0.0.1:${server.port}',
        publishableKey: 'test',
        authOptions: const FlutterAuthClientOptions(localStorage: EmptyLocalStorage(), detectSessionInUri: false),
      );
      const user = '00000000-0000-4000-8000-000000000009';
      await Supabase.instance.client.auth.recoverSession(
        jsonEncode({
          'access_token': 'test',
          'token_type': 'bearer',
          'user': {
            'id': user,
            'aud': 'authenticated',
            'app_metadata': <String, Object>{},
            'user_metadata': <String, Object>{},
            'created_at': '2026-12-01T00:00:00Z',
          },
        }),
      );

      await c.setUp([named('Sara')]);
      final [me, sara] = c.book.people;
      await c.saveExpense(draft(1000, {sara.id: 1000}, {me.id: 1, sara.id: 1}));
      await c.settle(from: me.id, to: sara.id, amount: 500, at: today);
      final sync = _Cloud(ledger, ledger.settings);
      await sync.start();
      expect(sync.status, SyncState.synced);
      expect(sync.error, isNull);
      expect(sync.pending, 0);
      expect(cloud.uploads['group_expenses'], isNull);
      expect(cloud.uploads['people'], hasLength(2), reason: 'people go up without waiting');

      cloud.migrated = true;
      sync.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await sync.sync();
      expect(sync.status, SyncState.synced);
      expect(sync.error, isNull);
      final members = cloud.uploads['group_members']!;
      expect([for (final m in members) (m['id'], m['user_id'])], unorderedEquals([(me.id, user), (sara.id, null)]));
      final e = cloud.uploads['group_expenses']!.single;
      expect((e['amount'], e['split'], e['created_by']), (1000, 'equal', user));
      expect([for (final p in cloud.uploads['group_expense_payers']!) (p['person_id'], p['rev'])], [(sara.id, e['rev'])]);
      expect(cloud.uploads['group_expense_shares'], hasLength(2));
      expect(cloud.uploads['group_settlements']!.single['created_by'], user);
      expect(await repo.db.query('sync_outbox'), isEmpty);
      sync.dispose();
    });
  });
}
