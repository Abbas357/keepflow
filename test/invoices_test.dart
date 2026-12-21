import 'dart:convert';
import 'dart:io';

import 'package:keepflow/core/utils/formatters.dart';
import 'package:keepflow/data/db/app_database.dart';
import 'package:keepflow/data/models/models.dart';
import 'package:keepflow/data/repositories/invoice_repository.dart';
import 'package:keepflow/data/repositories/ledger_repository.dart';
import 'package:keepflow/services/cloud_sync.dart';
import 'package:keepflow/services/invoice_pdf.dart';
import 'package:keepflow/state/invoice_controller.dart';
import 'package:keepflow/state/ledger_controller.dart';
import 'package:keepflow/state/settings_controller.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

final _made = DateTime(2027, 1, 1);
var _n = 0;

final _ali = Person(id: 'p1', accountId: 'a1', name: 'Ali Raza', phone: '0300 1234567', createdAt: _made, updatedAt: _made);
final _sara = Person(id: 'p2', accountId: 'a1', name: 'Sara Ahmed', createdAt: _made, updatedAt: _made);

Invoice bill(
  String id, {
  String person = 'p1',
  int? number,
  String prefix = '',
  required DateTime on,
  DateTime? due,
  double discount = 0,
  DiscountKind kind = DiscountKind.amount,
  double tax = 0,
  DateTime? issuedAt,
  DateTime? cancelled,
}) => Invoice(
  id: id,
  accountId: 'a1',
  personId: person,
  prefix: prefix,
  number: number,
  issuedOn: on,
  dueOn: due ?? on,
  discount: discount,
  discountKind: kind,
  taxPercent: tax,
  issuedAt: number == null ? null : (issuedAt ?? on),
  cancelledAt: cancelled,
  createdBy: 'me',
  createdAt: on,
  updatedAt: on,
);

InvoiceLine line(String invoice, String what, double quantity, double price) => InvoiceLine(
  id: 'l${_n++}',
  accountId: 'a1',
  invoiceId: invoice,
  what: what,
  quantity: quantity,
  price: price,
  sortOrder: _n,
  createdAt: _made,
  updatedAt: _made,
);

InvoicePayment pay(String invoice, double amount, DateTime at, {String? receipt}) => InvoicePayment(
  id: 'x${_n++}',
  accountId: 'a1',
  invoiceId: invoice,
  receiptId: receipt ?? '0000000${_n++}-aaaa-4bbb-8ccc-dddddddddddd',
  amount: amount,
  occurredAt: at,
  createdBy: 'me',
  createdAt: at,
  updatedAt: at,
);

/// The cloud's REST API: without migration 0020 until [migrated].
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
    } else if (table.startsWith('invoice') && !migrated) {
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

  final march = DateTime(2027, 3, 1), april = DateTime(2027, 4, 1), today = DateTime(2027, 4, 20);

  InvoiceBook book(List<Invoice> invoices, {List<InvoiceLine> lines = const [], List<InvoicePayment> payments = const [], int start = 1}) =>
      InvoiceBook.of(
        settings: InvoiceSettings(accountId: 'a1', startNumber: start),
        invoices: invoices,
        lines: lines,
        payments: payments,
        people: [_ali, _sara],
        now: today,
      );

  test('2 at 1,500 and 1 at 2,000, 10% off and 5% tax: 5,000, 500 off, 225 tax, 4,725; then part paid and paid', () {
    final i = bill('i1', number: 1, on: april, due: DateTime(2027, 4, 30), discount: 10, kind: DiscountKind.percent, tax: 5);
    final lines = [line('i1', 'Design', 2, 1500), line('i1', 'Printing', 1, 2000)];
    var b = book([i], lines: lines);
    final s = b.invoice('i1')!;
    expect((s.sums.subtotalAmount, s.sums.discountAmount, s.sums.taxAmount, s.total), (5000.0, 500.0, 225.0, 4725.0));
    expect(s.status, InvoiceStatus.unpaid);

    b = book([i], lines: lines, payments: [pay('i1', 2000, april)]);
    expect((b.invoice('i1')!.balance, b.invoice('i1')!.status), (2725.0, InvoiceStatus.partPaid));
    b = book([i], lines: lines, payments: [pay('i1', 2000, april), pay('i1', 2725, today)]);
    expect((b.invoice('i1')!.balance, b.invoice('i1')!.status), (0.0, InvoiceStatus.paid));

    final amount = InvoiceSums.of([(what: 'x', quantity: 1, price: 100)], discount: 150, taxPercent: 10);
    expect((amount.discountAmount, amount.total), (100.0, 0.0), reason: 'a discount never goes past the subtotal');
    final odd = InvoiceSums.of([(what: 'x', quantity: 3, price: 0.1)], discount: 33.333, kind: DiscountKind.percent, taxPercent: 17);
    expect(odd.total, 0.23, reason: '0.30, less 0.10, plus 0.034 tax rounded to 0.03: whole cents');
  });

  test('past its due date it is overdue by N days, and falls in the right age group', () {
    final b = book(
      [
        bill('a', number: 1, on: march, due: DateTime(2027, 4, 25)),
        bill('b', number: 2, on: march, due: DateTime(2027, 4, 10)),
        bill('c', number: 3, on: march, due: DateTime(2027, 3, 1)),
        bill('d', number: 4, on: march, due: DateTime(2026, 12, 1)),
        bill('e', number: 5, on: march, due: DateTime(2027, 4, 10)),
      ],
      lines: [for (final id in 'abcde'.split('')) line(id, 'Work', 1, 1000)],
      payments: [pay('e', 1000, april)],
    );
    expect(b.invoice('b')!.statusLabel, 'Overdue by 10 days');
    expect(b.invoice('a')!.status, InvoiceStatus.unpaid);
    expect(b.invoice('e')!.status, InvoiceStatus.paid, reason: 'paid in full is never overdue');
    final ages = b.byAge;
    expect([for (final i in ages[InvoiceAge.notDue]!) i.id], ['a']);
    expect([for (final i in ages[InvoiceAge.upTo30]!) i.id], ['b']);
    expect([for (final i in ages[InvoiceAge.upTo60]!) i.id], ['c'], reason: '50 days late');
    expect([for (final i in ages[InvoiceAge.more]!) i.id], ['d']);
    expect(ages[InvoiceAge.upTo90], isEmpty);
    expect((b.outstanding, b.overdue), (4000.0, 3000.0));
  });

  test('6,000 from a customer owing 4,725 and 3,000 pays the older first and leaves 1,725 on the newer', () {
    final b = book(
      [bill('old', number: 1, on: march), bill('new', number: 2, on: april), bill('hers', number: 3, person: 'p2', on: DateTime(2027, 2, 1))],
      lines: [line('old', 'Work', 1, 4725), line('new', 'Work', 1, 3000), line('hers', 'Work', 1, 900)],
    );
    final parts = b.allocate('p1', 6000);
    expect([for (final (i, a) in parts) (i.id, a)], [('old', 4725.0), ('new', 1275.0)]);
    expect(() => b.allocate('p1', 7726), throwsArgumentError, reason: 'never more than they owe');
    expect(b.customer('p1')!.owed, 7725);
  });

  test('an estimate has no number and is in no total; a cancelled invoice keeps its number and leaves every total', () {
    final b = book(
      [
        bill('est', on: april),
        bill('one', number: 7, on: april),
        bill('gone', number: 8, on: april, cancelled: april),
      ],
      lines: [line('est', 'Work', 1, 500), line('one', 'Work', 1, 1000), line('gone', 'Work', 1, 2000)],
      start: 5,
    );
    expect((b.invoice('est')!.number, b.invoice('est')!.status, b.invoice('est')!.counts), ('Estimate', InvoiceStatus.estimate, false));
    expect(b.invoice('gone')!.number, '8');
    expect((b.invoicedThisMonth, b.outstanding), (1000.0, 1000.0));
    expect(b.nextNumber, 9, reason: 'past the cancelled number too');
    expect(book([], start: 5).nextNumber, 5);
  });

  test('a number given twice offline: the one issued first keeps it, the other is marked', () {
    final b = book([
      bill('later', number: 4, on: april, issuedAt: DateTime(2027, 4, 1, 12)),
      bill('first', number: 4, on: april, issuedAt: DateTime(2027, 4, 1, 9)),
      bill('other', number: 4, prefix: 'B-', on: april),
    ]);
    expect((b.invoice('first')!.clash, b.invoice('later')!.clash, b.invoice('other')!.clash), (false, true, false));
  });

  test('the sales of a month: invoiced and tax by the invoice date, received by the day the money came', () {
    final b = book(
      [bill('m', number: 1, on: march, tax: 10), bill('a', number: 2, on: april)],
      lines: [line('m', 'Work', 1, 1000), line('a', 'Work', 1, 500)],
      payments: [pay('m', 600, april)],
    );
    final m = b.monthSales(march), a = b.monthSales(april);
    expect((m.invoiced, m.received, m.owed, m.tax), (1100.0, 0.0, 500.0, 100.0));
    expect((a.invoiced, a.received, a.owed, a.tax), (500.0, 600.0, 500.0, 0.0));
    expect(b.taxUsed, true);
  });

  test('the invoice and the statement, on paper and as text', () async {
    final i = bill('i1', number: 12, prefix: 'INV-', on: april, due: DateTime(2027, 4, 30), discount: 10, kind: DiscountKind.percent, tax: 5);
    final b = book(
      [i, bill('i2', number: 13, prefix: 'INV-', on: today)],
      lines: [line('i1', 'Design', 2, 1500), line('i1', 'Printing', 1, 2000), line('i2', 'Cards', 1, 3000)],
      payments: [pay('i1', 2000, DateTime(2027, 4, 5))],
    );
    final settings = InvoiceSettings(accountId: 'a1', name: 'Abbas Design Studio', address: '12 Mall Road', footer: 'Bank: Meezan 0101');
    final paper = invoicePaper(b.invoice('i1')!, settings, business: 'Abbas Design Studio');
    expect((paper.number, paper.customer, paper.discountLabel, paper.taxLabel, paper.paid, paper.balance), ('INV-12', 'Ali Raza', 'Discount 10%', 'Tax 5%', 2000.0, 2725.0));
    final text = invoiceText(b.invoice('i1')!, settings, 'Studio bills');
    expect(text, contains('Total: ${Fmt.money(4725)}'));
    expect(text, contains('Balance due: ${Fmt.money(2725)}'));
    final statement = customerStatement(b.customer('p1')!, issuer: 'Abbas Design Studio', date: today);
    expect([for (final r in statement.rows) (r.$2, r.$5)], [('Invoice INV-12', 4725.0), ('Paid on INV-12', 2725.0), ('Invoice INV-13', 5725.0)]);
    expect(statement.owed, 5725);
    final receipt = invoiceReceipt(b.receipts.single, b.customer('p1'), issuer: 'Abbas Design Studio');
    expect((receipt.about, receipt.amount, receipt.outstanding), ('Invoice INV-12', 2000.0, 5725.0));

    final pdf = await InvoicePdf.invoice(paper);
    final sheet = await InvoicePdf.statement(statement);
    expect(String.fromCharCodes(pdf.take(4)), '%PDF');
    expect(String.fromCharCodes(sheet.take(4)), '%PDF');
    const out = String.fromEnvironment('SHOTS');
    if (out.isNotEmpty) {
      await File('$out/invoice.pdf').writeAsBytes(pdf);
      await File('$out/invoice_statement.pdf').writeAsBytes(sheet);
    }
  });

  group('on the device', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    HttpOverrides.global = null;
    sqfliteFfiInit();

    final now = DateTime.now();
    final day = DateTime(now.year, now.month, now.day);
    late Directory dir;
    late LedgerRepository repo;
    late LedgerController ledger;
    late InvoiceController invoices;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('cash_flow_invoices');
      SharedPreferences.setMockInitialValues({});
      final settings = SettingsController(await SharedPreferences.getInstance());
      final db = await AppDatabase.openWith(databaseFactoryFfi, '${dir.path}/cash_flow.db');
      repo = LedgerRepository(db, Actor(settings.userId, 'Ali'));
      ledger = LedgerController(repo, settings);
      await ledger.load();
      await ledger.selectAccount(await ledger.createAccount('Studio bills', type: AccountType.invoices));
      invoices = InvoiceController(ledger);
      await invoices.load();
    });

    tearDown(() async {
      invoices.dispose();
      await repo.db.close();
      await dir.delete(recursive: true);
    });

    Future<Invoice> make({bool issue = true, String? personId, double price = 1000}) => invoices.save(
      personId: personId,
      newPerson: personId == null ? (name: 'Ali Raza', phone: '0300 1234567', email: '') : null,
      issuedOn: day,
      dueOn: day.add(const Duration(days: 7)),
      lines: [(what: 'Logo design', quantity: 1, price: price)],
      issue: issue,
    );

    test('numbers, estimates, cancelling and changing; payments with a Cash In line taken back with them', () async {
      await invoices.saveSettings(InvoiceSettings(accountId: invoices.accountId, prefix: 'INV-', startNumber: 100));
      final est = await make(issue: false);
      expect(est.number, isNull);
      final first = await make(personId: est.personId);
      expect(first.numberText, 'INV-100');
      final issued = await invoices.issue(est);
      expect(issued.numberText, 'INV-101');
      await invoices.cancel(first);
      final third = await make(personId: est.personId, price: 3000);
      expect(third.number, 102, reason: 'a cancelled number is never given again');
      expect(invoices.book.outstanding, 4000);

      final cash = await ledger.createAccount('Cash');
      await invoices.receive(personId: est.personId, amount: 2500, at: day, method: PayMethod.bank, cashBook: cash);
      expect(invoices.book.invoice(issued.id)!.status, InvoiceStatus.paid, reason: 'the older one first');
      expect(invoices.book.invoice(third.id)!.balance, 1500);
      final receipt = invoices.book.receipts.single;
      expect((receipt.amount, receipt.rows.length, receipt.method), (2500.0, 2, PayMethod.bank));
      final line = (await repo.entries(accountId: cash.id)).single;
      expect((line.type, line.amount, line.note), (EntryType.cashIn, 2500.0, 'Invoices INV-101, INV-102: Ali Raza'));

      await expectLater(invoices.save(
        id: third.id,
        personId: third.personId,
        issuedOn: day,
        dueOn: day,
        lines: [(what: 'Logo design', quantity: 2, price: 3000)],
      ), throwsA(isA<InvoiceLocked>()), reason: 'money is on it');
      await expectLater(invoices.cancel(third), throwsA(isA<InvoiceLocked>()));

      await invoices.deleteReceipt(receipt.id);
      expect(invoices.book.receipts, isEmpty);
      expect(await repo.entries(accountId: cash.id), isEmpty, reason: 'the Cash In line goes with it');
      await invoices.save(
        id: third.id,
        personId: third.personId,
        issuedOn: day,
        dueOn: day,
        lines: [(what: 'Logo design', quantity: 2, price: 3000), (what: 'Cards', quantity: 1, price: 500)],
      );
      expect(invoices.book.invoice(third.id)!.total, 6500);
      expect(invoices.book.invoice(third.id)!.lines.length, 2, reason: 'the old lines are gone');
      expect(invoices.book.invoice(third.id)!.invoice.number, 102, reason: 'changing keeps the number');
    });

    test('lines keep their ids when changed, so two devices editing offline never double them; amounts are rounded as the cloud keeps them', () async {
      expect(InvoiceRepository.lineId('11111111-0000-4000-8000-000000000000', 2), 'e5f7e405-d18b-5c6e-b1ea-4879b65a8208',
          reason: 'the same id public.invoice_line_id gives in migration 0020');
      final i = await make(issue: false, price: 1000 / 3);
      expect(invoices.book.invoice(i.id)!.lines.single.price, 333.33);
      expect(invoices.book.invoice(i.id)!.lines.single.id, InvoiceRepository.lineId(i.id, 0));
      Future<void> edit(List<InvoiceLineDraft> lines) =>
          invoices.save(id: i.id, personId: i.personId, issuedOn: day, dueOn: day, lines: lines);
      await edit([(what: 'Logo design', quantity: 1, price: 1500), (what: 'Cards', quantity: 2, price: 500)]);
      // The other device's edit of the same invoice, as the sync brings it: the same two ids, not two more lines.
      await edit([(what: 'Logo design', quantity: 1, price: 1800), (what: 'Cards', quantity: 2, price: 500)]);
      final live = await repo.db.query('invoice_lines', where: 'invoice_id = ? AND deleted_at IS NULL', whereArgs: [i.id]);
      expect(live.length, 2);
      expect(invoices.book.invoice(i.id)!.total, 2800);
      await edit([(what: 'Logo design', quantity: 1, price: 1800)]);
      expect(invoices.book.invoice(i.id)!.lines.length, 1, reason: 'a line taken out is gone');
      await expectLater(edit([(what: 'Dust', quantity: 0.0001, price: 5)]), throwsArgumentError, reason: 'a quantity that rounds to nothing');
      expect((await invoices.usedLines())['Logo design'], 1800, reason: 'the price it had last');
    });

    test('paid more than its total, after a change on another device, is shown', () async {
      final i = await make(price: 1000);
      await invoices.receive(personId: i.personId, invoiceId: i.id, amount: 1000, at: day);
      // As another device's offline edit would arrive: the line price lowered after the payment.
      await repo.db.update('invoice_lines', {'price': 800}, where: 'invoice_id = ?', whereArgs: [i.id]);
      await invoices.saveSettings(InvoiceSettings(accountId: invoices.accountId));
      final s = invoices.book.invoice(i.id)!;
      expect((s.overpaid, s.balance, s.status), (200.0, 0.0, InvoiceStatus.paid));
    });

    test('a number given twice on two devices: one tap gives the later one the next number', () async {
      final a = await make();
      // As another device would have written it while offline.
      final b = await make(personId: a.personId);
      await repo.db.update('invoices', {'number': a.number, 'issued_at': toIso(DateTime.now().add(const Duration(minutes: 1)))}, where: 'id = ?', whereArgs: [b.id]);
      await invoices.saveSettings(InvoiceSettings(accountId: invoices.accountId));
      expect(invoices.book.invoice(b.id)!.clash, true);
      final fixed = await invoices.renumber(invoices.book.invoice(b.id)!.invoice);
      expect(fixed.number, 2);
      expect(invoices.book.invoices.any((i) => i.clash), false);
    });

    test('an overdue invoice is a reminder until it is paid', () async {
      final i = await invoices.save(
        newPerson: (name: 'Ali Raza', phone: '', email: ''),
        issuedOn: day.subtract(const Duration(days: 20)),
        dueOn: day.subtract(const Duration(days: 5)),
        lines: [(what: 'Work', quantity: 1, price: 800)],
        issue: true,
      );
      await make(issue: false, personId: i.personId);
      final due = await invoicesDue(repo);
      expect(due.single.key, 'invoices:${i.id}');
      expect(due.single.say(-5), 'Overdue by 5 days: invoice 1 to Ali Raza, ${Fmt.money(800)}');
      await invoices.receive(personId: i.personId, invoiceId: i.id, amount: 800, at: day);
      expect(await invoicesDue(repo), isEmpty);
    });

    test('a database from before Invoices upgrades with nothing changed, and old backups restore', () async {
      final home = (await repo.accounts()).firstWhere((a) => a.name == 'Personal');
      await repo.addEntry(accountId: home.id, type: EntryType.cashOut, amount: 120, note: 'Milk', occurredAt: day);
      final before = await repo.dump();
      // Back to version 13: without this phase's tables.
      for (final t in [...AppDatabase.invoiceTables, ...AppDatabase.groceryTables, ...AppDatabase.bookingTables, ...AppDatabase.clinicTables]) {
        before.remove(t);
        await repo.db.execute('DROP TABLE $t');
      }
      await repo.db.delete('sync_outbox');
      await repo.db.setVersion(13);
      await repo.db.close();

      final db = await AppDatabase.openWith(databaseFactoryFfi, '${dir.path}/cash_flow.db');
      repo = LedgerRepository(db, repo.actor);
      expect(await db.getVersion(), AppDatabase.version);
      expect((await repo.entries(accountId: home.id)).single.note, 'Milk');
      for (final t in [...AppDatabase.invoiceTables, ...AppDatabase.groceryTables, ...AppDatabase.bookingTables, ...AppDatabase.clinicTables]) {
        expect(await db.query(t), isEmpty);
      }
      expect(await db.query('sync_outbox'), isEmpty, reason: 'nothing new to upload for old data');

      await InvoiceRepository(repo).saveSettings(InvoiceSettings(accountId: home.id, prefix: 'A-'));
      expect([for (final r in await db.query('sync_outbox')) r['tbl']], ['invoice_settings']);
      await repo.restore(before);
      expect(await db.query('invoice_settings'), isEmpty);
      expect((await repo.entries(accountId: home.id)).single.amount, 120);
    });

    test('sync: invoices wait for migration 0020, then the invoice, its lines and payments upload', () async {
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

      final i = await make(price: 4725);
      await invoices.receive(personId: i.personId, invoiceId: i.id, amount: 2000, at: day);
      final sync = _Cloud(ledger, ledger.settings);
      await sync.start();
      expect(sync.status, SyncState.synced);
      expect(sync.error, isNull);
      expect(cloud.uploads['invoices'], isNull);
      expect(cloud.uploads['people']!.single['name'], 'Ali Raza');

      cloud.migrated = true;
      sync.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await sync.sync();
      expect(sync.status, SyncState.synced);
      expect(sync.error, isNull);
      final up = cloud.uploads['invoices']!.single;
      expect((up['number'], up['issued_on'], up['created_by']), (1, dayCode(day), '00000000-0000-4000-8000-000000000010'));
      expect(cloud.uploads['invoice_lines']!.single['price'], 4725);
      expect(cloud.uploads['invoice_payments']!.single['amount'], 2000);
      expect(await repo.db.query('sync_outbox'), isEmpty);
      sync.dispose();
    });
  });
}
