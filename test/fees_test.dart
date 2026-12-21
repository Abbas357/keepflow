import 'dart:convert';
import 'dart:io';

import 'package:keepflow/core/utils/formatters.dart';
import 'package:keepflow/data/db/app_database.dart';
import 'package:keepflow/data/models/models.dart';
import 'package:keepflow/data/repositories/ledger_repository.dart';
import 'package:keepflow/services/cloud_sync.dart';
import 'package:keepflow/services/receipt_pdf.dart';
import 'package:keepflow/state/fee_controller.dart';
import 'package:keepflow/state/ledger_controller.dart';
import 'package:keepflow/state/settings_controller.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

final _made = DateTime(2026, 1, 1);
var _n = 0;

FeeGroup feeGroup(String id, {double fee = 3000, int dueDay = 10}) =>
    FeeGroup(id: id, accountId: 'a1', name: 'Class $id', fee: fee, dueDay: dueDay, createdAt: _made, updatedAt: _made);

FeeMember member(String id, {String group = 'g5', double? fee, required DateTime joined, DateTime? left}) => FeeMember(
  id: id,
  accountId: 'a1',
  personId: 'p$id',
  groupId: group,
  fee: fee,
  joinedOn: joined,
  leftOn: left,
  createdAt: _made,
  updatedAt: _made,
);

Person person(String id, String name, [String phone = '']) =>
    Person(id: 'p$id', accountId: 'a1', name: name, phone: phone, createdAt: _made, updatedAt: _made);

FeeChange change({String? member, String? group, double? amount, required DateTime from}) => FeeChange(
  id: 'c${_n++}',
  accountId: 'a1',
  memberId: member,
  groupId: group,
  amount: amount,
  fromMonth: from,
  createdAt: _made.add(Duration(minutes: _n)),
  updatedAt: _made,
);

FeeCharge charge(String memberId, String what, double amount, DateTime on) => FeeCharge(
  id: 'ch${_n++}',
  accountId: 'a1',
  memberId: memberId,
  what: what,
  amount: amount,
  dueOn: on,
  createdBy: 'me',
  createdAt: _made,
  updatedAt: _made,
);

FeePayment paid(String memberId, double amount, DateTime at, {String? chargeId, String? receipt}) {
  final id = '0000000${_n++}-aaaa-4bbb-8ccc-dddddddddddd';
  return FeePayment(
    id: id,
    accountId: 'a1',
    memberId: memberId,
    chargeId: chargeId,
    receiptId: receipt ?? id,
    amount: amount,
    occurredAt: at,
    createdBy: 'me',
    createdAt: at,
    updatedAt: at,
  );
}

FeeBook book({
  List<FeeGroup>? groups,
  required List<FeeMember> members,
  List<Person> people = const [],
  List<FeeChange> changes = const [],
  List<FeeCharge> charges = const [],
  List<FeePayment> payments = const [],
  required DateTime now,
}) => FeeBook.of(
  groups: groups ?? [feeGroup('g5'), feeGroup('g6', fee: 4000)],
  members: members,
  people: people,
  changes: changes,
  charges: charges,
  payments: payments,
  now: now,
);

List<(DateTime, double, double)> months(MemberState s) => [for (final m in s.dues.months) (m.month, m.amount, m.paid)];

/// The cloud's REST API: without migration 0017 until [migrated].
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
    } else if (table.startsWith('fee_') && !migrated) {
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
  setUp(() => Fmt.currency = 'Rs');

  test('a member who joined mid-year owes nothing for the months before they joined', () {
    final b = book(members: [member('m1', joined: DateTime(2027, 6, 15))], now: DateTime(2027, 8, 10));
    final s = b.member('m1')!;
    expect(months(s), [
      (DateTime(2027, 6), 3000.0, 0.0),
      (DateTime(2027, 7), 3000.0, 0.0),
      (DateTime(2027, 8), 3000.0, 0.0),
    ]);
    expect(s.plan.amountIn(DateTime(2027, 5)), 0);
    expect(s.dues.months.first.dueOn, DateTime(2027, 6, 15), reason: 'joined after the 10th: due the day they joined');
    expect((s.dues.owed, s.dues.arrears, s.status), (9000, 6000, DueStatus.overdue));

    // A gym: due on the day each member joined.
    final gym = book(
      groups: [feeGroup('g5', dueDay: FeeGroup.joiningDay)],
      members: [member('m1', joined: DateTime(2027, 1, 31))],
      now: DateTime(2027, 2, 27),
    ).member('m1')!;
    expect([for (final m in gym.dues.months) m.dueOn], [DateTime(2027, 1, 31), DateTime(2027, 2, 28)]);
    expect(gym.status, DueStatus.overdue);
  });

  test('paying three months at once marks three months paid, the oldest first', () {
    final m = member('m1', joined: DateTime(2027, 1, 1));
    final now = DateTime(2027, 2, 5);
    final before = book(members: [m], now: now).member('m1')!;
    expect(before.monthsAmount(3), 9000, reason: 'January and February owed, March ahead');
    final split = feeSplit(before, before.monthsAmount(3), const {});
    expect(split.months, 9000);
    expect(split.charges, isEmpty);

    final s = book(members: [m], payments: [paid('m1', split.months, now)], now: now).member('m1')!;
    expect(months(s), [
      (DateTime(2027, 1), 3000.0, 3000.0),
      (DateTime(2027, 2), 3000.0, 3000.0),
      (DateTime(2027, 3), 3000.0, 3000.0),
    ]);
    expect((s.dues.paidUpTo, s.status, s.owing), (DateTime(2027, 3), DueStatus.paid, false));

    // A part payment: 4,500 covers January and half of February.
    final part = book(members: [m], payments: [paid('m1', 4500, now)], now: now).member('m1')!;
    expect((part.dues.owed, part.status), (1500, DueStatus.partPaid));
  });

  test('a member with a discount owes the lower fee from the chosen month only', () {
    final ali = member('m1', joined: DateTime(2027, 1, 1));
    final sara = member('m2', joined: DateTime(2027, 1, 1));
    final b = book(
      members: [ali, sara],
      changes: [
        change(member: 'm1', amount: 2500, from: DateTime(2027, 4)),
        // The group's fee rises from June, for everyone on it.
        change(group: 'g5', amount: 3500, from: DateTime(2027, 6)),
        // Ali back on the group's fee from August.
        change(member: 'm1', from: DateTime(2027, 8)),
      ],
      now: DateTime(2027, 9, 1),
    );
    double fee(MemberState s, int month) => s.plan.amountIn(DateTime(2027, month));
    final a = b.member('m1')!, s = b.member('m2')!;
    expect([for (var mo = 1; mo <= 9; mo++) fee(a, mo)], [3000, 3000, 3000, 2500, 2500, 2500, 2500, 3500, 3500]);
    expect([for (var mo = 1; mo <= 9; mo++) fee(s, mo)], [3000, 3000, 3000, 3000, 3000, 3500, 3500, 3500, 3500]);
    expect(a.dues.owed, 9000 + 2500 * 4 + 3500 * 2);

    // A fee of their own from the start: the group's rise does not touch it.
    final own = book(
      members: [member('m3', fee: 2000, joined: DateTime(2027, 1, 1))],
      changes: [change(group: 'g5', amount: 3500, from: DateTime(2027, 6))],
      now: DateTime(2027, 7, 1),
    ).member('m3')!;
    expect(own.dues.owed, 2000 * 7);

    // Moving to Class g6 from May: the months before keep Class g5's fee.
    final moved = book(
      members: [member('m4', joined: DateTime(2027, 1, 1))],
      changes: [change(member: 'm4', group: 'g6', from: DateTime(2027, 5))],
      now: DateTime(2027, 6, 1),
    ).member('m4')!;
    expect([for (final m in moved.dues.months) m.amount], [3000, 3000, 3000, 3000, 4000, 4000]);
    expect(moved.group?.id, 'g6');

    // A fee of their own goes with them.
    final kept = book(
      members: [member('m4', joined: DateTime(2027, 1, 1))],
      changes: [
        change(member: 'm4', amount: 2000, from: DateTime(2027, 2)),
        change(member: 'm4', group: 'g6', from: DateTime(2027, 5)),
      ],
      now: DateTime(2027, 6, 1),
    ).member('m4')!;
    expect([for (final m in kept.dues.months) m.amount], [3000, 2000, 2000, 2000, 2000, 2000]);
    expect(kept.onGroupFeeNow, false);
  });

  test('a member leaving keeps their history and stops owing from the month after', () {
    final m = member('m1', joined: DateTime(2027, 1, 1), left: DateTime(2027, 3, 12));
    final s = book(members: [m], payments: [paid('m1', 6000, DateTime(2027, 2, 1))], now: DateTime(2027, 6, 1)).member('m1')!;
    expect(months(s).map((x) => x.$1), [DateTime(2027, 1), DateTime(2027, 2), DateTime(2027, 3)]);
    expect((s.left, s.dues.owed, s.payments.length), (true, 3000, 1));
    final b = book(members: [m], payments: [paid('m1', 9000, DateTime(2027, 2, 1))], now: DateTime(2027, 6, 1));
    expect(b.list(show: FeeShow.all), isEmpty, reason: 'gone and settled');
    expect(b.list(show: FeeShow.left).single.status, DueStatus.settled);
  });

  test('a one-time charge is owed until paid and appears on the receipt', () async {
    final m = member('m1', joined: DateTime(2027, 3, 1));
    final admission = charge('m1', 'Admission', 5000, DateTime(2027, 3, 1));
    final exam = charge('m1', 'Exam fee', 1500, DateTime(2027, 4, 20));
    final now = DateTime(2027, 3, 5);
    final s = book(members: [m], people: [person('m1', 'Ali Raza', '0300 1234567')], charges: [admission, exam], now: now)
        .member('m1')!;
    expect((s.owed, s.chargesOwed, s.status), (8000, 5000, DueStatus.notPaid), reason: 'the exam fee is not owed yet');

    // Collected with the admission ticked: both are paid; the exam fee is not.
    final split = feeSplit(s, s.toCollect, {admission.id});
    expect(split.months, 3000);
    expect(split.charges, [(admission.id, 5000.0)]);
    // Short by 2,000: the admission, charged first, is paid in full.
    final short = feeSplit(s, 6000, {admission.id});
    expect(short.months, 1000);
    expect(short.charges, [(admission.id, 5000.0)]);

    final fee = paid('m1', split.months, now);
    final rows = [fee, paid('m1', 5000, now, chargeId: admission.id, receipt: fee.receiptId)];
    var after = book(members: [m], people: [person('m1', 'Ali Raza', '0300 1234567')], charges: [admission, exam], payments: rows, now: now);
    final a = after.member('m1')!;
    expect((a.owed, a.status, a.charge(admission.id)!.settled), (0, DueStatus.paid, true));
    final r = feeReceipt(a, fee.receiptId, issuer: 'City Academy')!;
    expect((r.payer, r.about, r.amount, r.outstanding, r.paidUpTo), ('Ali Raza', 'Class g5', 8000, 0, 'March 2027'));
    expect(r.lines, [('Fee for March 2027', 3000.0), ('Admission', 5000.0)]);
    expect(r.text, contains('Admission: Rs 5,000'));
    expect((await ReceiptPdf.build(r)).length, greaterThan(1000));

    // Only the fee paid: the charge stays owed and shows on the receipt.
    final only = paid('m1', 3000, now);
    after = book(members: [m], charges: [admission], payments: [only], now: now);
    final o = after.member('m1')!;
    expect((o.owed, o.status), (5000, DueStatus.partPaid));
    final r2 = feeReceipt(o, only.receiptId, issuer: 'City Academy')!;
    expect((r2.outstanding, r2.outstandingFor), (5000, 'Admission'));
  });

  test('the list by group and status, the totals, and reminding everyone who has not paid', () {
    final now = DateTime(2027, 3, 8);
    final members = [
      member('m1', joined: DateTime(2027, 1, 1)),
      member('m2', joined: DateTime(2027, 1, 1)),
      member('m3', joined: DateTime(2027, 1, 1)),
      member('m4', group: 'g6', joined: DateTime(2027, 3, 1)),
      member('m5', group: 'g6', joined: DateTime(2027, 1, 1)),
    ];
    final b = book(
      members: members,
      people: [
        person('m1', 'Ali Raza', '0300 1234567'),
        person('m2', 'Bilal Khan'),
        person('m3', 'Sara Ahmed'),
        person('m4', 'Hina Malik'),
        person('m5', 'Usman Tariq'),
      ],
      charges: [charge('m4', 'Admission', 2000, DateTime(2027, 3, 1))],
      payments: [
        paid('m1', 9000, DateTime(2027, 3, 2)),
        paid('m2', 7500, DateTime(2027, 3, 2)),
        paid('m3', 6000, DateTime(2027, 2, 2)),
        paid('m5', 8000, DateTime(2027, 2, 2)),
      ],
      now: now,
    );
    String names(List<MemberState> l) => [for (final m in l) m.name].join(', ');
    expect(names(b.list(groupId: 'g5', show: FeeShow.notPaid)), 'Sara Ahmed');
    expect(names(b.list(groupId: 'g5', show: FeeShow.partPaid)), 'Bilal Khan');
    expect(names(b.list(groupId: 'g5', show: FeeShow.paid)), 'Ali Raza');
    expect(names(b.list(groupId: 'g6', show: FeeShow.notPaid)), 'Hina Malik, Usman Tariq');
    expect(names(b.list(query: '1234')), 'Ali Raza');
    expect(parseMemberList('1. Ali Raza 0300 1234567\n\n2) Hina Malik, +92 321 7654321\n- Usman Tariq\n0300 5555555'), [
      (name: 'Ali Raza', phone: '0300 1234567'),
      (name: 'Hina Malik', phone: '+92 321 7654321'),
      (name: 'Usman Tariq', phone: ''),
    ]);

    final t = b.totals();
    expect((t.expected, t.collected, t.outstanding, t.arrears), (3000 * 3 + 4000 * 2 + 2000, 16500, 1500 + 3000 + 6000 + 4000, 0));

    final remind = b.toRemind('g6');
    expect([for (final m in remind) (m.name, m.owed)], [('Hina Malik', 6000), ('Usman Tariq', 4000)]);
    expect(
      feeAskText(remind.first, from: 'City Academy'),
      'Hello, this is City Academy. A reminder that Rs 6,000 for Hina Malik, the fee for March 2027 and Admission, '
      'is due on 10 March. Thank you.',
    );
    expect(feeAskText(b.member('m3')!), contains('Rs 3,000 for Sara Ahmed, the fee for March 2027'));
    final late = book(members: [members.first], people: [person('m1', 'Ali Raza')], now: DateTime(2027, 2, 14)).member('m1')!;
    expect(feeAskText(late), 'Hello. A reminder that Rs 6,000 is overdue for Ali Raza: the fee for January and February 2027. '
        'Please pay it at your earliest. Thank you.');
  });

  group('on the device', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    HttpOverrides.global = null;
    sqfliteFfiInit();

    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    late Directory dir;
    late LedgerRepository repo;
    late LedgerController ledger;
    late FeeController fees;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('cash_flow_fees');
      SharedPreferences.setMockInitialValues({});
      final settings = SettingsController(await SharedPreferences.getInstance());
      final db = await AppDatabase.openWith(databaseFactoryFfi, '${dir.path}/cash_flow.db');
      repo = LedgerRepository(db, Actor(settings.userId, 'Ali'));
      ledger = LedgerController(repo, settings);
      await ledger.load();
      await ledger.selectAccount(await ledger.createAccount('City Academy', type: AccountType.fees));
      fees = FeeController(ledger);
      await fees.load();
    });

    tearDown(() async {
      fees.dispose();
      await repo.db.close();
      await dir.delete(recursive: true);
    });

    test('a group with pasted members, a charge, a collection with its receipt, and the reminder', () async {
      final start = DateTime(today.year, today.month - 1);
      await fees.addMembers(
        newGroup: (name: 'Class 5', fee: 3000, dueDay: 1),
        people: [
          (personId: null, name: 'Ali Raza', phone: '0300 1234567'),
          (personId: null, name: 'Sara Ahmed', phone: ''),
        ],
        joinedOn: start,
      );
      final g = fees.book.groups.single;
      expect([for (final m in fees.book.members) (m.name, m.group?.name, m.owed)], [
        ('Ali Raza', 'Class 5', 6000),
        ('Sara Ahmed', 'Class 5', 6000),
      ]);
      final ali = fees.book.members.first;
      final admission = await fees.addCharge(ali.member, what: 'Admission', amount: 5000, dueOn: start);
      final s = fees.member(ali.id)!;
      final split = feeSplit(s, s.toCollect, {admission.id});
      final receipt = await fees.collect(s.member, months: split.months, charges: split.charges, at: today, note: 'Cash');
      final paid = fees.member(ali.id)!;
      expect((paid.owed, paid.payments.length), (0, 2));
      expect(paid.receipts, [receipt]);
      expect(feeReceipt(paid, receipt!, issuer: 'City Academy')!.amount, 11000);

      final due = await feesDue(repo);
      final next = DateTime(today.year, today.month + 1, 1);
      expect([for (final d in due) (d.due, d.nudge, d.say(0))], [
        (DateTime(today.year, today.month, 1), true, 'Sara Ahmed has not paid the ${DateFormat('MMMM').format(today)} fee, ${Fmt.money(3000)}'),
        (next, true, '2 members have not paid the ${DateFormat('MMMM').format(next)} fee, ${Fmt.money(6000)} in all'),
      ]);

      await fees.changeGroupFee(g, amount: 3500, fromMonth: next);
      expect(fees.member(ali.id)!.nextFee, (next, 3500.0));
      await fees.deleteReceipt(receipt);
      expect(fees.member(ali.id)!.owed, 11000, reason: 'the months and the charge are owed again');
      await fees.leave(s.member, today);
      expect(fees.member(ali.id)!.plan.covers(next), false);
    });

    test('a database from before Fee Collection upgrades with nothing changed, and old backups restore', () async {
      final home = (await repo.accounts()).firstWhere((a) => a.name == 'Personal');
      await repo.addEntry(accountId: home.id, type: EntryType.cashOut, amount: 120, note: 'Milk', occurredAt: today);
      final before = await repo.dump();
      // Back to version 10: without this phase's tables.
      for (final t in [...AppDatabase.feeTables, ...AppDatabase.staffTables, ...AppDatabase.projectTables, ...AppDatabase.invoiceTables, ...AppDatabase.groceryTables, ...AppDatabase.bookingTables, ...AppDatabase.clinicTables]) {
        before.remove(t);
        await repo.db.execute('DROP TABLE $t');
      }
      await repo.db.delete('sync_outbox');
      await repo.db.setVersion(10);
      await repo.db.close();

      final db = await AppDatabase.openWith(databaseFactoryFfi, '${dir.path}/cash_flow.db');
      repo = LedgerRepository(db, repo.actor);
      expect(await db.getVersion(), AppDatabase.version);
      expect((await repo.entries(accountId: home.id)).single.note, 'Milk');
      for (final t in AppDatabase.feeTables) {
        expect(await db.query(t), isEmpty);
      }
      expect(await db.query('sync_outbox'), isEmpty, reason: 'nothing new to upload for old data');

      await db.insert('fee_groups', {
        'id': LedgerRepository.newId(),
        'account_id': home.id,
        'name': 'Morning batch',
        'created_at': isoNow(),
        'updated_at': isoNow(),
      });
      expect([for (final r in await db.query('sync_outbox')) r['tbl']], ['fee_groups']);
      await repo.restore(before);
      expect(await db.query('fee_groups'), isEmpty);
      expect((await repo.entries(accountId: home.id)).single.amount, 120);
    });

    test('sync: fees wait for migration 0017, then groups, members and payments upload', () async {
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

      final m = (await fees.addMembers(
        newGroup: (name: 'Morning batch', fee: 2500, dueDay: 5),
        people: [(personId: null, name: 'Ali Raza', phone: '')],
        joinedOn: today,
      )).single;
      final exam = await fees.addCharge(m, what: 'Exam fee', amount: 800, dueOn: today);
      await fees.collect(m, months: 2500, charges: [(exam.id, 800)], at: today, note: 'Cash');
      final sync = _Cloud(ledger, ledger.settings);
      await sync.start();
      expect(sync.status, SyncState.synced);
      expect(sync.error, isNull);
      expect(cloud.uploads['fee_groups'], isNull);
      expect(cloud.uploads['people']!.single['name'], 'Ali Raza');

      cloud.migrated = true;
      sync.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await sync.sync();
      expect(sync.status, SyncState.synced);
      expect(sync.error, isNull);
      expect(cloud.uploads['fee_groups']!.single['name'], 'Morning batch');
      expect((cloud.uploads['fee_members']!.single['joined_on'], cloud.uploads['fee_members']!.single['fee']), (dayCode(today), null));
      expect(cloud.uploads['fee_charges']!.single['created_by'], '00000000-0000-4000-8000-000000000010');
      final rows = {for (final r in cloud.uploads['fee_payments']!) r['charge_id']: r};
      final fee = rows[null]!, forExam = rows[exam.id]!;
      expect((fee['amount'], forExam['amount']), (2500, 800));
      expect((fee['receipt_id'], forExam['receipt_id']), (fee['id'], fee['id']), reason: 'one receipt');
      expect(await repo.db.query('sync_outbox'), isEmpty);
      sync.dispose();
    });
  });
}
