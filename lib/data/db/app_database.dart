import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'db_factory_io.dart' if (dart.library.js_interop) 'db_factory_web.dart';

/// The tables mirror `supabase/migrations` column for column, and a later version only ever adds tables and columns.
class AppDatabase {
  static const fileName = 'keepflow.db';
  static const version = 4;

  /// Parents first. Every table here is in migration 0001, so the cloud has them all.
  static const baseTables = ['accounts', 'account_members', 'categories'];

  /// Parents first. A table after [baseTables] comes with a migration that may not have been run yet.
  static const syncedTables = [...baseTables, 'notes', 'note_blocks'];

  /// Columns added to a synced table after its first migration, with their defaults. A cloud that lacks one
  /// takes the rows that hold the default without it; the others wait in the outbox for its migration.
  static const laterColumns = {
    'notes': {'checked_mode': 'stay'},
  };

  static Future<Database> open() async {
    final (factory, path) = await openFactory(fileName);
    return openWith(factory, path);
  }

  /// [upTo] below [version] only for a test that starts from an older database.
  static Future<Database> openWith(DatabaseFactory factory, String path, {int upTo = version}) {
    return factory.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: upTo,
        onConfigure: (db) => db.execute('PRAGMA foreign_keys = ON'),
        onCreate: (db, v) => _upgrade(db, 0, v),
        onUpgrade: _upgrade,
      ),
    );
  }

  /// Each step only adds: rows written by an older version read exactly as before.
  static Future<void> _upgrade(Database db, int from, int to) async {
    final batch = db.batch();
    if (from < 1) _shell(batch);
    if (from < 2 && to >= 2) _notes(batch);
    if (from < 3 && to >= 3) _checklists(batch);
    if (from < 4 && to >= 4) _order(batch);
    await batch.commit(noResult: true);
  }

  static void _shell(Batch batch) {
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
    for (final t in baseTables) {
      // Reordering the tiles on Home changes only sort_order, which stays on this device.
      _outboxTriggers(batch, t, updateOf: t == 'accounts' ? _accountColumnsSynced : null);
    }
  }

  /// No foreign key on category_id or note_id: either may arrive from the cloud before what it points to.
  static void _notes(Batch batch) {
    batch.execute('''
      CREATE TABLE notes (
        id TEXT PRIMARY KEY,
        account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
        category_id TEXT,
        title TEXT NOT NULL DEFAULT '',
        color TEXT,
        pinned INTEGER NOT NULL DEFAULT 0,
        position REAL NOT NULL DEFAULT 0,
        edited_at TEXT NOT NULL,
        archived_at TEXT,
        trashed_at TEXT,
        created_by TEXT NOT NULL DEFAULT '',
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        deleted_at TEXT
      )''');
    batch.execute('''
      CREATE TABLE note_blocks (
        id TEXT PRIMARY KEY,
        account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
        note_id TEXT NOT NULL,
        kind TEXT NOT NULL DEFAULT 'text',
        text TEXT NOT NULL DEFAULT '',
        marks TEXT,
        checked INTEGER NOT NULL DEFAULT 0,
        indent INTEGER NOT NULL DEFAULT 0,
        position REAL NOT NULL DEFAULT 0,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        deleted_at TEXT
      )''');
    // The lists read a page at a time: a place's notes in their order, the archive and the trash.
    batch.execute('''
      CREATE INDEX idx_notes_place ON notes(account_id, category_id, pinned DESC, position, id)
      WHERE deleted_at IS NULL AND archived_at IS NULL AND trashed_at IS NULL''');
    batch.execute('''
      CREATE INDEX idx_notes_archive ON notes(archived_at DESC, id)
      WHERE deleted_at IS NULL AND archived_at IS NOT NULL AND trashed_at IS NULL''');
    batch.execute('''
      CREATE INDEX idx_notes_trash ON notes(trashed_at DESC, id)
      WHERE deleted_at IS NULL AND trashed_at IS NOT NULL''');
    batch.execute('CREATE INDEX idx_notes_category ON notes(category_id)');
    batch.execute('CREATE INDEX idx_blocks_note ON note_blocks(note_id, position, id) WHERE deleted_at IS NULL');
    _outboxTriggers(batch, 'notes');
    _outboxTriggers(batch, 'note_blocks');
  }

  /// Where a note's ticked items show: in place, at the bottom of their list, or not at all.
  static void _checklists(Batch batch) {
    batch.execute("ALTER TABLE notes ADD COLUMN checked_mode TEXT NOT NULL DEFAULT 'stay'");
  }

  /// The orders of Phase 5. `note_keys` is this device's own: never synced, never backed up, and built again from
  /// the notes when a key is missing (`NoteRepository.ensureTitleKeys`).
  static void _order(Batch batch) {
    batch.execute('''
      CREATE TABLE note_keys (
        note_id TEXT PRIMARY KEY,
        title_key TEXT NOT NULL
      )''');
    // A key goes when what it is made of changes: the title, or the lines an untitled note is sorted by.
    for (final (name, event, row) in [
      ('notes_title', 'UPDATE OF title ON notes', 'NEW.id'),
      ('notes_gone', 'DELETE ON notes', 'OLD.id'),
      ('blocks_new', 'INSERT ON note_blocks', 'NEW.note_id'),
      ('blocks_changed', 'UPDATE OF text, position, deleted_at ON note_blocks', 'NEW.note_id'),
      ('blocks_gone', 'DELETE ON note_blocks', 'OLD.note_id'),
    ]) {
      batch.execute('''
        CREATE TRIGGER note_keys_$name AFTER $event
        BEGIN
          DELETE FROM note_keys WHERE note_id = $row;
        END''');
    }
    for (final (name, column) in [('edited', 'edited_at'), ('created', 'created_at')]) {
      batch.execute('''
        CREATE INDEX idx_notes_$name ON notes(account_id, category_id, pinned DESC, $column DESC, id)
        WHERE deleted_at IS NULL AND archived_at IS NULL AND trashed_at IS NULL''');
    }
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
