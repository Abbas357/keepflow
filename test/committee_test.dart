import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:keepflow/core/utils/formatters.dart';
import 'package:keepflow/data/db/app_database.dart';
import 'package:keepflow/data/models/models.dart';
import 'package:keepflow/data/repositories/ledger_repository.dart';
import 'package:keepflow/services/cloud_sync.dart';
import 'package:keepflow/services/reminders.dart';
import 'package:keepflow/state/committee_controller.dart';
import 'package:keepflow/state/ledger_controller.dart';
import 'package:keepflow/state/settings_controller.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// The cloud's REST API: without migration 0013 until [migrated].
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
    } else if (table.startsWith('committee') && !migrated) {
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
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;
  sqfliteFfiInit();

  final today = dayOf(DateTime.now());
  final made = DateTime(2027);

  Committee committee({
    double amount = 5000,
    CommitteeEvery every = CommitteeEvery.monthly,
    int days = 30,
    DateTime? start,
    CommitteeOrder order = CommitteeOrder.hand,
  }) => Committee(
    accountId: 'a',
    amount: amount,
    every: every,
    everyDays: days,
    startOn: start ?? today,
    orderBy: order,
    createdAt: made,
    updatedAt: made,
  );

  Person person(String name) => Person(id: name, accountId: 'a', name: name, createdAt: made, updatedAt: made);

  CommitteeShare share(String who, int n, {int? at}) => CommitteeShare(
    id: '$who$n',
    accountId: 'a',
    personId: who,
    position: at,
    sortOrder: n,
    createdAt: made,
    updatedAt: made,
  );

  CommitteePayment paid(CommitteeShare s, int round, double amount) => CommitteePayment(
    id: '${s.id}-$round-$amount',
    accountId: 'a',
    shareId: s.id,
    round: round,
    amount: amount,
    occurredAt: today,
    createdBy: 'me',
    createdAt: made,
    updatedAt: made,
  );

  CommitteePayout payout(CommitteeShare s, int round) => CommitteePayout(
    id: 'p$round',
    accountId: 'a',
    round: round,
    shareId: s.id,
    amount: 50000,
    occurredAt: today,
    createdBy: 'me',
    createdAt: made,
    updatedAt: made,
  );

  final names = ['Ali', 'Sara', 'Bilal', 'Hina', 'Usman', 'Ayesha', 'Kamran', 'Zara', 'Omar', 'Nida'];

  test('schedule: 10 shares of 5,000 monthly is a pot of 50,000 over 10 rounds, each with its day', () {
    final shares = [for (final (i, n) in names.indexed) share(n, i, at: i + 1)];
    final book = CommitteeBook.of(
      committee: committee(start: DateTime(2027, 1, 31)),
      people: [for (final n in names) person(n)],
      shares: shares,
    );
    expect(book.pot, 50000);
    expect(book.roundCount, 10);
    expect([for (final r in book.rounds) r.day].take(4), [
      DateTime(2027, 1, 31),
      DateTime(2027, 2, 28),
      DateTime(2027, 3, 31),
      DateTime(2027, 4, 30),
    ]);
    expect(book.rounds.last.day, DateTime(2027, 10, 31));
    expect(book.rounds.map((r) => r.taker!.personId), names);
    expect(book.current!.number, 1);

    final weekly = CommitteeBook.of(
      committee: committee(start: DateTime(2027, 3, 26), every: CommitteeEvery.weekly),
      people: [for (final n in names) person(n)],
      shares: shares,
    );
    expect(weekly.round(3).day, DateTime(2027, 4, 9));
    expect(
      collectionDay(committee(start: DateTime(2027, 3, 1), every: CommitteeEvery.days, days: 15), 3),
      DateTime(2027, 3, 31),
    );
  });

  test('shares and part payments: two shares owe 10,000 a round and take two rounds; late after the day', () {
    final a1 = share('Ali', 0, at: 1), s1 = share('Sara', 1, at: 2), a2 = share('Ali', 2, at: 3);
    CommitteeBook book(List<CommitteePayment> payments, {DateTime? now}) => CommitteeBook.of(
      committee: committee(start: today),
      people: [person('Ali'), person('Sara')],
      shares: [a1, s1, a2],
      payments: payments,
      now: now,
    );
    var b = book([]);
    final ali = b.member('Ali')!;
    expect(b.pot, 15000);
    expect(b.owes(ali), 10000);
    expect(b.takesIn(ali), [1, 3]);
    expect(b.split(ali, 1, 7000), [(a1, 5000.0), (a2, 2000.0)]);

    b = book([for (final (s, v) in b.split(ali, 1, 7000)) paid(s, 1, v)]);
    expect(b.stateIn(ali, 1), PayState.part);
    expect(b.missingIn(ali, 1), 3000);
    expect(b.split(ali, 1, 3000), [(a2, 3000.0)]);
    expect(b.lateIn(ali, 1), isFalse, reason: 'not late on the day');
    expect(b.round(1).missing, 8000);
    expect(b.roundsLeft(ali), 3);

    final later = book(b.payments, now: dayAfter(today, 1));
    expect(later.lateIn(later.member('Ali')!, 1), isTrue);
    expect(later.lateBy(later.member('Sara')!), 5000);
    expect(
      roundReminderText(later, later.round(1), -1),
      'Round 1 was due 1 day ago. Not paid yet: Ali, Sara (${Fmt.money(8000)}).',
    );
  });

  test('the draw: only shares that have not taken the pot, and each is picked about equally often', () {
    final shares = [for (final (i, n) in names.take(5).indexed) share(n, i)];
    final first = shares[2];
    final book = CommitteeBook.of(
      committee: committee(order: CommitteeOrder.drawEach),
      people: [for (final n in names) person(n)],
      shares: [for (final s in shares) s == first ? share(first.personId, 2, at: 1) : s],
      payouts: [payout(first, 1)],
    );
    expect(book.pool(2).map((s) => s.personId), ['Ali', 'Sara', 'Hina', 'Usman']);
    expect(book.canDraw(2), isTrue);

    final random = math.Random(7);
    final counts = <String, int>{};
    const draws = 40000;
    for (var i = 0; i < draws; i++) {
      final s = pickShare(book.pool(2), random);
      counts[s.id] = (counts[s.id] ?? 0) + 1;
    }
    expect(counts.length, 4);
    for (final n in counts.values) {
      expect(n, closeTo(draws / 4, draws / 4 * 0.05));
    }
  });

  test('finished once every round is paid out; arrears still show', () {
    final shares = [for (final (i, n) in names.take(3).indexed) share(n, i, at: i + 1)];
    final all = [
      for (final s in shares)
        for (var r = 1; r <= 3; r++) paid(s, r, 5000),
    ];
    CommitteeBook book(List<CommitteePayout> outs, List<CommitteePayment> payments) => CommitteeBook.of(
      committee: committee(start: dayAfter(today, -70)),
      people: [for (final n in names) person(n)],
      shares: shares,
      payments: payments,
      payouts: outs,
    );
    final two = book([payout(shares[0], 1), payout(shares[1], 2)], all);
    expect(two.finished, isFalse);
    expect(two.current!.number, 3);
    expect(two.round(1).complete, isTrue);
    final done = book([payout(shares[0], 1), payout(shares[1], 2), payout(shares[2], 3)], all.skip(1).toList());
    expect(done.finished, isTrue);
    expect(done.current, isNull);
    expect(done.round(1).complete, isFalse, reason: 'Ali still owes round 1');
    expect(done.lateBy(done.member('Ali')!), 5000);
    expect([for (final s in shares) done.tookPot(s)], [true, true, true]);
  });

  group('on the device', () {
    late Directory dir;
    late LedgerRepository repo;
    late LedgerController ledger;
    late CommitteeController c;

    Future<CommitteeController> open() async {
      final x = CommitteeController(ledger, random: math.Random(3));
      await x.load();
      return x;
    }

    Future<void> start(
      CommitteeOrder order, {
      List<String> who = const ['Ali', 'Sara', 'Bilal', 'Hina'],
      DateTime? from,
    }) => c.setUp(
      Committee(
        accountId: c.accountId,
        amount: 5000,
        startOn: from ?? today,
        orderBy: order,
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      ),
      [for (final n in who) (name: n, phone: '', email: '', shares: 1, person: null)],
    );

    Future<void> collectAll(int round) async {
      for (final m in c.book.members) {
        await c.collect(m, round, c.book.missingIn(m, round), DateTime.now());
      }
    }

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('cash_flow_committee');
      SharedPreferences.setMockInitialValues({});
      final settings = SettingsController(await SharedPreferences.getInstance());
      final db = await AppDatabase.openWith(databaseFactoryFfi, '${dir.path}/cash_flow.db');
      repo = LedgerRepository(db, Actor(settings.userId, 'Ali'));
      ledger = LedgerController(repo, settings);
      await ledger.load();
      await ledger.selectAccount(await ledger.createAccount('Family committee', type: AccountType.committee));
      c = await open();
    });

    tearDown(() async {
      c.dispose();
      await repo.db.close();
      await dir.delete(recursive: true);
    });

    test(
      'the draw is saved before the spin, stays after reopening, a redraw is recorded, the last share needs no spin',
      () async {
        await start(CommitteeOrder.drawEach);
        expect(c.book.round(1).taker, isNull);
        final first = await c.draw(1);
        expect(c.book.round(1).taker!.id, first.shareId);
        expect(c.book.round(1).draw!.createdBy, repo.actor.id);

        // Closing the app mid-spin: the next start shows the same winner.
        final again = await open();
        expect(again.book.round(1).taker!.id, first.shareId);
        again.dispose();

        await collectAll(1);
        await c.payOut(1, c.book.pot, DateTime.now());
        expect(c.book.pool(2).map((s) => s.id), isNot(contains(first.shareId)));
        expect(c.book.pool(2), hasLength(3));

        final second = await c.draw(2);
        final redrawn = await c.draw(2);
        expect(redrawn.redraw, isTrue);
        expect(c.book.round(2).redrawn, isTrue);
        expect(c.book.round(2).taker!.id, redrawn.shareId);
        expect([for (final d in c.book.draws) d.round], [1, 2, 2]);
        expect(second.redraw, isFalse);

        await c.draw(3);
        expect(c.book.canDraw(4), isFalse);
        expect(c.book.pool(4), hasLength(1));
        expect(c.book.round(4).taker, c.book.pool(4).single, reason: 'the last share takes the last round');
        final takers = {for (final r in c.book.rounds) r.taker!.id};
        expect(takers, hasLength(4));
        expect(await repo.entries(accountId: c.accountId), isEmpty, reason: 'a committee is not a cash book');
      },
    );

    test('removing a member after the draw keeps the other drawn rounds; a picked person keeps their edits', () async {
      await start(CommitteeOrder.drawAll);
      for (final r in [1, 2, 3]) {
        await c.draw(r);
      }
      final kept = {
        for (final r in [1, 3]) r: c.book.round(r).taker!.id,
      };
      await c.removeMember(c.book.memberOf(c.book.round(2).taker!)!);
      expect(c.book.roundCount, 3);
      for (final MapEntry(key: r, value: id) in kept.entries) {
        expect(c.book.round(r).taker!.id, id);
        expect(c.book.round(r).draw!.shareId, id, reason: 'the draw record still matches');
      }
      expect(c.book.round(2).taker, isNotNull, reason: 'the one share left takes the freed round');

      final picked = c.people.firstWhere(
        (p) => !c.book.members.any((m) => m.person.id == p.id),
        orElse: () => c.people.first,
      );
      await c.addMember((name: 'Ali Khan', phone: '0300 1112223', email: 'ALI@example.com', shares: 1, person: picked));
      final ali = c.people.firstWhere((p) => p.id == picked.id);
      expect((ali.name, ali.phone, ali.email), ('Ali Khan', '0300 1112223', 'ali@example.com'));
    });

    test('changing the order moves only rounds not paid out; a member with two shares appears twice', () async {
      await start(CommitteeOrder.hand);
      await c.addMember((name: 'Usman', phone: '0300 1234567', email: '', shares: 2, person: null));
      expect(
        [for (final r in c.book.rounds) c.book.memberOf(r.taker!)!.person.name],
        ['Ali', 'Sara', 'Bilal', 'Hina', 'Usman', 'Usman'],
      );
      await collectAll(1);
      await c.payOut(1, c.book.pot, DateTime.now());
      expect(c.book.pot, 30000);

      final rest = [for (final r in c.book.rounds.skip(1)) r.taker].reversed.toList();
      await c.setOrder({for (final (i, s) in rest.indexed) i + 2: s});
      expect(
        [for (final r in c.book.rounds) c.book.memberOf(r.taker!)!.person.name],
        ['Ali', 'Usman', 'Usman', 'Hina', 'Bilal', 'Sara'],
      );

      // Swapping the first round in is refused by keeping it where it was.
      final open = {for (final r in c.book.rounds.skip(1)) r.number: r.taker};
      await c.setOrder({...open, 1: open[2], 2: c.book.round(1).taker});
      expect(c.book.memberOf(c.book.round(1).taker!)!.person.name, 'Ali');
      expect(c.book.memberOf(c.book.round(2).taker!)!.person.name, 'Usman');
      expect(c.book.round(1).paidOut, isTrue);
    });

    test('an unpaid member after the collection day is late, and I am reminded until all have paid', () async {
      await start(CommitteeOrder.hand, from: dayAfter(today, -3));
      final hina = c.book.member(c.book.members.last.id)!;
      for (final m in c.book.members.take(3)) {
        await c.collect(m, 1, 5000, DateTime.now());
      }
      await c.collect(hina, 1, 2000, DateTime.now());
      expect(c.book.lateIn(hina, 1), isTrue);
      expect(c.book.stateIn(hina, 1), PayState.part);

      var due = await committeeDue(repo);
      expect(due.map((d) => d.key), ['committee:${c.accountId}:1', 'committee:${c.accountId}:2']);
      expect(due.first.say(-3), 'Round 1 was due 3 days ago. Not paid yet: Hina (${Fmt.money(3000)}).');
      expect(Reminders.plan(due, DateTime.now()), isNotEmpty);

      await c.collect(c.book.member(hina.id)!, 1, 3000, DateTime.now());
      due = await committeeDue(repo);
      expect(due.map((d) => d.key), ['committee:${c.accountId}:2']);
    });

    test('a database from before the Committee upgrades with nothing changed, and old backups restore', () async {
      final home = (await repo.accounts()).firstWhere((a) => a.name == 'Personal');
      await repo.addEntry(accountId: home.id, type: EntryType.cashOut, amount: 120, note: 'Milk', occurredAt: today);
      final before = await repo.dump();
      // Back to version 6: without this phase's tables, or any later.
      for (final t in [...AppDatabase.committeeTables, ...AppDatabase.billsTables, ...AppDatabase.groupTables, ...AppDatabase.rentTables, ...AppDatabase.feeTables, ...AppDatabase.staffTables, ...AppDatabase.projectTables, ...AppDatabase.invoiceTables, ...AppDatabase.groceryTables, ...AppDatabase.bookingTables, ...AppDatabase.clinicTables]) {
        before.remove(t);
        await repo.db.execute('DROP TABLE $t');
      }
      await repo.db.delete('sync_outbox');
      await repo.db.setVersion(6);
      await repo.db.close();

      final db = await AppDatabase.openWith(databaseFactoryFfi, '${dir.path}/cash_flow.db');
      repo = LedgerRepository(db, repo.actor);
      expect(await db.getVersion(), AppDatabase.version);
      expect((await repo.entries(accountId: home.id)).single.note, 'Milk');
      expect(await db.query('committees'), isEmpty);
      expect(await db.query('sync_outbox'), isEmpty, reason: 'nothing new to upload for old data');

      await db.insert(
        'committees',
        Committee(accountId: home.id, amount: 5000, startOn: today, createdAt: made, updatedAt: made).toRow(),
      );
      expect([for (final r in await db.query('sync_outbox')) r['tbl']], ['committees']);
      await repo.restore(before);
      expect(await db.query('committees'), isEmpty);
      expect((await repo.entries(accountId: home.id)).single.amount, 120);
    });

    test('sync: the committee waits for migration 0013, then uploads', () async {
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
            'id': '00000000-0000-4000-8000-000000000007',
            'aud': 'authenticated',
            'app_metadata': <String, Object>{},
            'user_metadata': <String, Object>{},
            'created_at': '2026-12-01T00:00:00Z',
          },
        }),
      );

      await start(CommitteeOrder.drawEach);
      await c.draw(1);
      await c.collect(c.book.members.first, 1, 5000, DateTime.now());
      final sync = _Cloud(ledger, ledger.settings);
      await sync.start();
      expect(sync.status, SyncState.synced);
      expect(sync.error, isNull);
      expect(sync.pending, 0);
      expect(cloud.uploads['committees'], isNull);
      expect(cloud.uploads['people'], hasLength(4), reason: 'people go up without waiting');

      cloud.migrated = true;
      sync.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await sync.sync();
      expect(sync.status, SyncState.synced);
      expect(sync.error, isNull);
      final up = cloud.uploads['committees']!.single;
      expect((up['id'], up['start_on'], up['order_by']), (c.accountId, dayCode(today), 'draw_each'));
      expect(cloud.uploads['committee_shares'], hasLength(4));
      final draw = cloud.uploads['committee_draws']!.single;
      expect((draw['round'], draw['created_by']), (1, '00000000-0000-4000-8000-000000000007'));
      expect(cloud.uploads['committee_payments']!.single['amount'], 5000);
      expect(await repo.db.query('sync_outbox'), isEmpty);
      sync.dispose();
    });
  });
}
