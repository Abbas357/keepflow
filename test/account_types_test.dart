import 'dart:convert';
import 'dart:io';

import 'package:keepflow/data/db/app_database.dart';
import 'package:keepflow/data/models/models.dart';
import 'package:keepflow/data/repositories/ledger_repository.dart';
import 'package:keepflow/services/cloud_sync.dart';
import 'package:keepflow/state/ledger_controller.dart';
import 'package:keepflow/state/settings_controller.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

Future<void> _createVersion2(String path) async {
  final db = await databaseFactoryFfi.openDatabase(
    path,
    options: OpenDatabaseOptions(
      version: 2,
      onCreate: (db, _) async {
        await db.execute('''CREATE TABLE accounts (id TEXT PRIMARY KEY, name TEXT NOT NULL,
          description TEXT NOT NULL DEFAULT '', owner_id TEXT NOT NULL, role TEXT NOT NULL DEFAULT 'owner',
          is_shared INTEGER NOT NULL DEFAULT 0, sort_order INTEGER NOT NULL DEFAULT 0,
          created_at TEXT NOT NULL, updated_at TEXT NOT NULL, deleted_at TEXT)''');
        await db.execute('''CREATE TABLE entries (id TEXT PRIMARY KEY,
          account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
          type TEXT NOT NULL CHECK (type IN ('in', 'out')), amount REAL NOT NULL CHECK (amount >= 0),
          note TEXT NOT NULL DEFAULT '', occurred_at TEXT NOT NULL, attachment TEXT, transfer_id TEXT,
          created_by TEXT NOT NULL, updated_by TEXT NOT NULL, created_at TEXT NOT NULL,
          updated_at TEXT NOT NULL, deleted_at TEXT, version INTEGER NOT NULL DEFAULT 1)''');
        await db.execute('''CREATE TABLE entry_changes (id TEXT PRIMARY KEY, account_id TEXT NOT NULL,
          entry_id TEXT NOT NULL, action TEXT NOT NULL, old_data TEXT, new_data TEXT,
          changed_by TEXT NOT NULL, changed_by_name TEXT NOT NULL DEFAULT '', changed_at TEXT NOT NULL)''');
        await db.execute('''CREATE TABLE account_members (id TEXT PRIMARY KEY,
          account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE, user_id TEXT NOT NULL,
          display_name TEXT NOT NULL DEFAULT '', email TEXT NOT NULL DEFAULT '', phone TEXT NOT NULL DEFAULT '',
          role TEXT NOT NULL, status TEXT NOT NULL DEFAULT 'active', joined_at TEXT NOT NULL,
          UNIQUE (account_id, user_id))''');
        await db.execute('''CREATE TABLE sync_outbox (seq INTEGER PRIMARY KEY AUTOINCREMENT,
          tbl TEXT NOT NULL, row_id TEXT NOT NULL, op TEXT NOT NULL, UNIQUE (tbl, row_id))''');
        await db.execute('CREATE TABLE sync_meta (key TEXT PRIMARY KEY, value TEXT)');
        for (final t in ['accounts', 'account_members', 'entries', 'entry_changes']) {
          await db.execute('''CREATE TRIGGER sync_${t}_insert AFTER INSERT ON $t
            WHEN NOT EXISTS (SELECT 1 FROM sync_meta WHERE key = 'applying')
            BEGIN INSERT OR REPLACE INTO sync_outbox (tbl, row_id, op) VALUES ('$t', NEW.id, 'upsert'); END''');
        }
        final now = isoNow();
        for (final (id, name) in [('a-home', 'Home'), ('a-shop', 'Corner shop')]) {
          await db.insert('accounts', {'id': id, 'name': name, 'owner_id': 'user-1', 'created_at': now, 'updated_at': now});
        }
        await db.insert('entries', {
          'id': 'e-1',
          'account_id': 'a-home',
          'type': 'out',
          'amount': 250.0,
          'note': 'Milk',
          'occurred_at': now,
          'created_by': 'user-1',
          'updated_by': 'user-1',
          'created_at': now,
          'updated_at': now,
        });
        await db.delete('sync_outbox');
      },
    ),
  );
  await db.close();
}

/// The cloud's REST API as a project without migration 0009 answers it, until [migrated].
class _FakeCloud {
  final HttpServer server;
  final Database db;
  bool migrated = false;
  final uploads = <String, List<Map<String, dynamic>>>{};

  _FakeCloud(this.server, this.db) {
    server.listen(_answer);
  }

  Future<void> _answer(HttpRequest req) async {
    final body = await utf8.decoder.bind(req).join();
    final segments = req.uri.pathSegments;
    final table = segments.last;
    final res = req.response..headers.contentType = ContentType.json;
    if (segments.contains('rpc')) {
      res.write('[]');
    } else if (table == 'account_types' && !migrated) {
      res.statusCode = 404;
      res.write(jsonEncode({
        'code': 'PGRST205',
        'details': null,
        'hint': null,
        'message': "Could not find the table 'public.account_types' in the schema cache",
      }));
    } else if (req.method == 'POST') {
      final rows = jsonDecode(body);
      (uploads[table] ??= []).addAll(rows is List ? rows.cast() : [rows as Map<String, dynamic>]);
      res.statusCode = 201;
    } else if (table == 'account_members') {
      res.write(jsonEncode([
        for (final m in await db.query('account_members')) {...m, 'updated_at': m['joined_at']},
      ]));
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
  // The test binding answers every request with 400; this suite talks to its own fake of the cloud.
  HttpOverrides.global = null;
  sqfliteFfiInit();

  late Directory dir;
  late LedgerRepository repo;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('cash_flow_types');
  });

  tearDown(() async {
    await repo.db.close();
    await dir.delete(recursive: true);
  });

  Future<LedgerRepository> open() async {
    final db = await AppDatabase.openWith(databaseFactoryFfi, '${dir.path}/cash_flow.db');
    return repo = LedgerRepository(db, const Actor('user-1', 'Ali'));
  }

  test('a database from before account types upgrades with every account an Expense Tracker', () async {
    await _createVersion2('${dir.path}/cash_flow.db');
    await open();

    final accounts = await repo.accounts();
    expect(accounts.map((a) => a.name), ['Corner shop', 'Home']);
    expect(accounts.every((a) => a.type == AccountType.expense && a.isCashBook), isTrue);
    expect((await repo.entries(accountId: 'a-home')).single.amount, 250);
    // Nothing written for existing accounts, so nothing new to upload.
    expect(await repo.db.query('account_types'), isEmpty);
    expect(await repo.db.query('sync_outbox'), isEmpty);
    expect(await repo.db.getVersion(), AppDatabase.version);

    final debt = await repo.createAccount('Loans', type: AccountType.debt);
    expect((await repo.accounts()).firstWhere((a) => a.id == debt.id).type, AccountType.debt);
    final queued = await repo.db.query('sync_outbox', where: 'tbl = ?', whereArgs: ['account_types']);
    expect(queued, hasLength(1));
  });

  test('an account of a type this version cannot open takes no cash entries', () async {
    await open();
    SharedPreferences.setMockInitialValues({});
    final settings = SettingsController(await SharedPreferences.getInstance());
    final ledger = LedgerController(repo, settings);
    await ledger.load();
    expect(ledger.canEdit, isTrue);

    final home = ledger.current!;
    for (final code in ['debt', 'loan']) {
      await repo.db.delete('account_types');
      await repo.db.insert('account_types', {
        'id': 't-$code',
        'account_id': home.id,
        'type': code,
        'created_at': isoNow(),
        'updated_at': isoNow(),
      });
      await ledger.changed();
      expect(ledger.current!.type, code == 'debt' ? AccountType.debt : null);
      expect(ledger.current!.isCashBook, isFalse);
      expect(ledger.canEdit, isFalse);
    }
  });

  test('backups restore, one from before account types too, and deleting an account deletes its type', () async {
    await open();
    final home = await repo.createAccount('Home');
    await repo.addEntry(accountId: home.id, type: EntryType.cashIn, amount: 900, occurredAt: DateTime(2026, 12, 1));
    // As a backup made before this phase: no account_types at all.
    final before = await repo.dump()
      ..remove('account_types');
    final shop = await repo.createAccount('Shop', type: AccountType.shop);
    final latest = await repo.dump();

    await repo.restore(before);
    expect((await repo.accounts()).map((a) => (a.name, a.type)), [('Home', AccountType.expense)]);
    expect((await repo.entries()).single.amount, 900);
    expect(await repo.db.query('account_types'), isEmpty);

    await repo.restore(latest);
    expect((await repo.accounts()).firstWhere((a) => a.id == shop.id).type, AccountType.shop);

    await repo.deleteAccount(shop.id);
    final row = (await repo.db.query('account_types', where: 'account_id = ?', whereArgs: [shop.id])).single;
    expect(row['deleted_at'], isNotNull);
    expect(row['type'], 'shop');
  });

  test('with migration 0009 not run, entries sync as before and types wait without an error', () async {
    await open();
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final cloud = _FakeCloud(server, repo.db);
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://127.0.0.1:${server.port}',
      publishableKey: 'test',
      authOptions: const FlutterAuthClientOptions(localStorage: EmptyLocalStorage(), detectSessionInUri: false),
    );
    await Supabase.instance.client.auth.recoverSession(jsonEncode({
      'access_token': 'test',
      'token_type': 'bearer',
      'user': {
        'id': '00000000-0000-4000-8000-000000000001',
        'aud': 'authenticated',
        'app_metadata': <String, Object>{},
        'user_metadata': <String, Object>{},
        'created_at': '2026-12-01T00:00:00Z',
      },
    }));

    final settings = SettingsController(await SharedPreferences.getInstance());
    repo.actor = Actor(settings.userId, 'Ali');
    final ledger = LedgerController(repo, settings);
    await ledger.load();
    final home = await ledger.createAccount('Home');
    await ledger.addEntry(type: EntryType.cashOut, amount: 120, note: 'Milk', at: DateTime(2026, 12, 18));
    await repo.db.insert('account_types', {
      'id': 't-1',
      'account_id': home.id,
      'type': 'debt',
      'created_at': isoNow(),
      'updated_at': isoNow(),
    });

    final sync = _Cloud(ledger, settings);
    await sync.start();

    expect(sync.status, SyncState.synced);
    expect(sync.error, isNull);
    expect(sync.rejected, 0);
    expect(sync.pending, 0);
    expect(cloud.uploads['entries']!.single['note'], 'Milk');
    expect(cloud.uploads['account_types'], isNull);
    final waiting = await repo.db.query('sync_outbox');
    expect([for (final r in waiting) r['tbl']], ['account_types']);

    // The migration is run; the next time the app comes back, the type goes up.
    cloud.migrated = true;
    sync.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await sync.sync();
    expect(cloud.uploads['account_types']!.single['type'], 'debt');
    expect(await repo.db.query('sync_outbox'), isEmpty);
    sync.dispose();
  });
}
