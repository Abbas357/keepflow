import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'db_factory_io.dart' if (dart.library.js_interop) 'db_factory_web.dart';

/// The tables mirror `supabase/migrations` column for column, and a later version only ever adds tables and columns.
class AppDatabase {
  static const fileName = 'keepflow.db';
  static const version = 1;

  /// Parents first. Every table here is in migration 0001, so the cloud has them all.
  static const baseTables = ['accounts', 'account_members', 'categories'];

  /// Parents first. A table after [baseTables] comes with a migration that may not have been run yet.
  static const syncedTables = [...baseTables];

  static Future<Database> open() async {
    final (factory, path) = await openFactory(fileName);
    return openWith(factory, path);
  }

  static Future<Database> openWith(DatabaseFactory factory, String path) {
    return factory.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: version,
        onConfigure: (db) => db.execute('PRAGMA foreign_keys = ON'),
        onCreate: (db, _) => _create(db),
      ),
    );
  }

  static Future<void> _create(Database db) async {
    final batch = db.batch();
    // sort_order is this device's own order of the tiles on Home; it never goes to the cloud.
    batch.execute('''
      CREATE TABLE accounts (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        owner_id TEXT NOT NULL,
        icon TEXT,
        color TEXT,
        role TEXT NOT NULL DEFAULT 'owner',
        is_shared INTEGER NOT NULL DEFAULT 0,
        sort_order INTEGER NOT NULL DEFAULT 0,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        trashed_at TEXT,
        deleted_at TEXT
      )''');
    batch.execute('''
      CREATE TABLE account_members (
        id TEXT PRIMARY KEY,
        account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
        user_id TEXT NOT NULL,
        display_name TEXT NOT NULL DEFAULT '',
        email TEXT NOT NULL DEFAULT '',
        role TEXT NOT NULL,
        status TEXT NOT NULL DEFAULT 'active',
        joined_at TEXT NOT NULL,
        UNIQUE (account_id, user_id)
      )''');
    // No foreign key on parent_id: a sub-category can arrive from the cloud before its parent does.
    batch.execute('''
      CREATE TABLE categories (
        id TEXT PRIMARY KEY,
        account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
        parent_id TEXT,
        name TEXT NOT NULL,
        icon TEXT,
        color TEXT,
        position REAL NOT NULL DEFAULT 0,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        trashed_at TEXT,
        deleted_at TEXT
      )''');
    batch.execute('CREATE INDEX idx_categories_parent ON categories(account_id, parent_id)');
    batch.execute('''
      CREATE TABLE sync_outbox (
        seq INTEGER PRIMARY KEY AUTOINCREMENT,
        tbl TEXT NOT NULL,
        row_id TEXT NOT NULL,
        op TEXT NOT NULL,
        UNIQUE (tbl, row_id)
      )''');
    batch.execute('''
      CREATE TABLE sync_meta (
        key TEXT PRIMARY KEY,
        value TEXT
      )''');
    for (final t in syncedTables) {
      // Reordering the tiles on Home changes only sort_order, which stays on this device.
      _outboxTriggers(batch, t, updateOf: t == 'accounts' ? _accountColumnsSynced : null);
    }
    await batch.commit(noResult: true);
  }

  static const _accountColumnsSynced =
      'name, owner_id, icon, color, is_shared, created_at, updated_at, trashed_at, deleted_at';

  static void _outboxTriggers(Batch batch, String table, {String? updateOf}) {
    const local = "NOT EXISTS (SELECT 1 FROM sync_meta WHERE key = 'applying')";
    for (final (event, row, op) in [
      ('INSERT', 'NEW', 'upsert'),
      (updateOf == null ? 'UPDATE' : 'UPDATE OF $updateOf', 'NEW', 'upsert'),
      ('DELETE', 'OLD', 'delete'),
    ]) {
      batch.execute('''
        CREATE TRIGGER sync_${table}_${event.split(' ').first.toLowerCase()} AFTER $event ON $table
        WHEN $local
        BEGIN
          INSERT OR REPLACE INTO sync_outbox (tbl, row_id, op) VALUES ('$table', $row.id, '$op');
        END''');
    }
  }
}
