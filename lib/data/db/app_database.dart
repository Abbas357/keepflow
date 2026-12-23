import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'db_factory_io.dart' if (dart.library.js_interop) 'db_factory_web.dart';

/// The tables mirror `supabase/migrations` column for column, and a later version only ever adds tables and columns.
class AppDatabase {
  static const fileName = 'keepflow.db';
  static const version = 11;

  /// Parents first. Every table here is in migration 0001, so the cloud has them all.
  static const baseTables = ['accounts', 'account_members', 'categories'];

  /// Parents first. A table after [baseTables] comes with a migration that may not have been run yet.
  static const syncedTables = [
    ...baseTables,
    'notes',
    'note_blocks',
    'reminders',
    'note_files',
    'note_versions',
    'activity',
  ];

  /// Columns added to a synced table after its first migration, with their defaults. A cloud that lacks one
  /// takes the rows that hold the default without it; the others wait in the outbox for its migration.
  static const laterColumns = <String, Map<String, Object>>{
    'notes': {'checked_mode': 'stay', 'edited_by': '', 'private': 0, 'private_at': '', 'template': 0},
  };

  /// Those of [laterColumns] that hold nothing a person made: a cloud that lacks one takes every row without it.
  static const looseColumns = {
    'notes': {'edited_by', 'private_at'},
  };

  static Future<Database> open() async {
    final (factory, path) = await openFactory(fileName);
    return openWith(factory, path);
  }

  /// Waits until all that was written is kept, also if the page closes now.
  static Future<void> kept() => onDisk();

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
    if (from < 5 && to >= 5) {
      // A build of search made before it met Phase 5 also called itself version 4, without these.
      _order(batch);
      _search(batch);
    }
    if (from < 6 && to >= 6) _reminders(batch);
    if (from < 7 && to >= 7) _files(batch);
    if (from < 8 && to >= 8) _history(batch);
    if (from < 9 && to >= 9) _together(batch);
    if (from < 10 && to >= 10) _lock(batch);
    if (from < 11 && to >= 11) _links(batch);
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
      CREATE TABLE IF NOT EXISTS note_keys (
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
        CREATE TRIGGER IF NOT EXISTS note_keys_$name AFTER $event
        BEGIN
          DELETE FROM note_keys WHERE note_id = $row;
        END''');
    }
    for (final (name, column) in [('edited', 'edited_at'), ('created', 'created_at')]) {
      batch.execute('''
        CREATE INDEX IF NOT EXISTS idx_notes_$name ON notes(account_id, category_id, pinned DESC, $column DESC, id)
        WHERE deleted_at IS NULL AND archived_at IS NULL AND trashed_at IS NULL''');
    }
  }

  /// What search reads: a note's words folded, its title and then each block on a line of its own. This device's own,
  /// never synced nor backed up. A change to a note takes its row away, and the next search writes it again
  /// (NoteRepository.fillSearch), so a row that is there is never out of date.
  static void _search(Batch batch) {
    batch.execute('''
      CREATE TABLE IF NOT EXISTS note_search (
        note_id TEXT PRIMARY KEY,
        title TEXT NOT NULL,
        words TEXT NOT NULL
      )''');
    for (final (table, event, ids) in [
      ('notes', 'UPDATE OF title, deleted_at', 'NEW.id'),
      ('notes', 'DELETE', 'OLD.id'),
      ('note_blocks', 'INSERT', 'NEW.note_id'),
      ('note_blocks', 'UPDATE OF note_id, text, position, deleted_at', 'OLD.note_id, NEW.note_id'),
      ('note_blocks', 'DELETE', 'OLD.note_id'),
    ]) {
      batch.execute('''
        CREATE TRIGGER IF NOT EXISTS search_${table}_${event.split(' ').first.toLowerCase()} AFTER $event ON $table
        BEGIN
          DELETE FROM note_search WHERE note_id IN ($ids);
        END''');
    }
  }

  /// No foreign key on note_id or block_id, as in [_notes]. user_id is empty on one for everyone who shares the
  /// category.
  static void _reminders(Batch batch) {
    batch.execute('''
      CREATE TABLE reminders (
        id TEXT PRIMARY KEY,
        account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
        note_id TEXT NOT NULL,
        block_id TEXT,
        user_id TEXT,
        at TEXT NOT NULL,
        repeat TEXT,
        until TEXT,
        clock TEXT,
        zone TEXT,
        done_at TEXT,
        snoozed_until TEXT,
        created_by TEXT NOT NULL DEFAULT '',
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        deleted_at TEXT
      )''');
    batch.execute('CREATE INDEX idx_reminders_note ON reminders(note_id) WHERE deleted_at IS NULL');
    batch.execute('CREATE INDEX idx_reminders_done ON reminders(done_at DESC) WHERE deleted_at IS NULL');
    _outboxTriggers(batch, 'reminders');
  }

  /// The facts about the pictures, videos and files in notes; no foreign key on note_id or block_id, as in [_notes].
  /// Their bytes are never in a table (`FileStore`). file_uploads and files_let_go are this device's own: never
  /// synced, never backed up.
  static void _files(Batch batch) {
    batch.execute('''
      CREATE TABLE note_files (
        id TEXT PRIMARY KEY,
        account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
        note_id TEXT NOT NULL,
        block_id TEXT NOT NULL,
        kind TEXT NOT NULL,
        name TEXT NOT NULL DEFAULT '',
        path TEXT NOT NULL DEFAULT '',
        mime TEXT NOT NULL DEFAULT '',
        bytes INTEGER NOT NULL DEFAULT 0,
        width INTEGER,
        height INTEGER,
        duration_ms INTEGER,
        uploaded_at TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        deleted_at TEXT
      )''');
    batch.execute('CREATE INDEX idx_files_note ON note_files(note_id)');
    batch.execute('CREATE INDEX idx_files_block ON note_files(block_id)');
    _outboxTriggers(batch, 'note_files');
    // Search reads a file's name with its block's line (see [_search]).
    for (final (event, ids) in [
      ('INSERT', 'NEW.note_id'),
      ('UPDATE OF note_id, block_id, name, deleted_at', 'OLD.note_id, NEW.note_id'),
      ('DELETE', 'OLD.note_id'),
    ]) {
      batch.execute('''
        CREATE TRIGGER search_note_files_${event.split(' ').first.toLowerCase()} AFTER $event ON note_files
        BEGIN
          DELETE FROM note_search WHERE note_id IN ($ids);
        END''');
    }
    batch.execute('''
      CREATE TABLE file_uploads (
        seq INTEGER PRIMARY KEY AUTOINCREMENT,
        file_id TEXT NOT NULL UNIQUE,
        tries INTEGER NOT NULL DEFAULT 0,
        not_before TEXT,
        session TEXT
      )''');
    batch.execute('CREATE TABLE files_let_go (file_id TEXT PRIMARY KEY)');
  }

  /// What a note said before it was changed, and who did what in a shared category; no foreign key on note_id or
  /// category_id, as in [_notes]. `content` is the note's lines as JSON (`VersionLine`). A version thinned out keeps
  /// its row with its words blanked, as a note gone for good does.
  static void _history(Batch batch) {
    batch.execute('''
      CREATE TABLE note_versions (
        id TEXT PRIMARY KEY,
        account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
        note_id TEXT NOT NULL,
        made_at TEXT NOT NULL,
        made_by TEXT NOT NULL DEFAULT '',
        reason TEXT NOT NULL DEFAULT 'edit',
        title TEXT NOT NULL DEFAULT '',
        content TEXT NOT NULL DEFAULT '',
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        deleted_at TEXT
      )''');
    batch.execute('CREATE INDEX idx_versions_note ON note_versions(note_id, made_at DESC, id)');
    batch.execute('''
      CREATE TABLE activity (
        id TEXT PRIMARY KEY,
        account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
        note_id TEXT,
        category_id TEXT,
        verb TEXT NOT NULL,
        made_at TEXT NOT NULL,
        made_by TEXT NOT NULL DEFAULT '',
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        deleted_at TEXT
      )''');
    batch.execute('CREATE INDEX idx_activity_account ON activity(account_id, made_at DESC, id) WHERE deleted_at IS NULL');
    _outboxTriggers(batch, 'note_versions');
    _outboxTriggers(batch, 'activity');
    // The stamp and the words a note or a line had when this device first changed it since the cloud last had it:
    // a cloud row with another stamp was changed elsewhere meanwhile, and words that lose are kept
    // (CloudSync._keepLosers).
    batch.execute('ALTER TABLE sync_outbox ADD COLUMN base TEXT');
    batch.execute('ALTER TABLE sync_outbox ADD COLUMN base_text TEXT');
    for (final (t, words) in [('notes', 'title'), ('note_blocks', 'text')]) {
      final had = "FROM sync_outbox WHERE tbl = '$t' AND row_id = NEW.id AND op = 'upsert' AND base IS NOT NULL";
      batch.execute('DROP TRIGGER sync_${t}_update');
      batch.execute('''
        CREATE TRIGGER sync_${t}_update AFTER UPDATE ON $t
        WHEN $_local
        BEGIN
          INSERT OR REPLACE INTO sync_outbox (tbl, row_id, op, base, base_text) VALUES ('$t', NEW.id, 'upsert',
            COALESCE((SELECT base $had), OLD.updated_at),
            CASE WHEN EXISTS (SELECT 1 $had) THEN (SELECT base_text $had) ELSE OLD.$words END);
        END''');
    }
  }

  /// Who edited a note last, and this device's own tables of Phase 10, never synced nor backed up. `moves`: what a
  /// move to another top category wrote as new rows, until the cloud has it whole (`MoveRepository`); the notes a
  /// move leaves keep their rows and words, marked gone, until then. `file_copies`: files whose bytes are still to
  /// be copied from another one's. `note_seen`: up to which edit this person has seen a note.
  static void _together(Batch batch) {
    batch.execute("ALTER TABLE notes ADD COLUMN edited_by TEXT NOT NULL DEFAULT ''");
    batch.execute('''
      CREATE TABLE moves (
        seq INTEGER PRIMARY KEY AUTOINCREMENT,
        batch TEXT NOT NULL,
        act TEXT NOT NULL,
        kind TEXT NOT NULL,
        old_id TEXT NOT NULL,
        new_id TEXT NOT NULL,
        note_id TEXT,
        from_account TEXT NOT NULL,
        to_account TEXT NOT NULL,
        stamp TEXT NOT NULL,
        new_stamp TEXT NOT NULL,
        moved_at TEXT NOT NULL
      )''');
    batch.execute('CREATE INDEX idx_moves_batch ON moves(batch, kind)');
    batch.execute('CREATE INDEX idx_moves_note ON moves(note_id, act)');
    batch.execute('CREATE INDEX idx_moves_new ON moves(new_id)');
    batch.execute('''
      CREATE TABLE file_copies (
        file_id TEXT PRIMARY KEY,
        from_id TEXT NOT NULL,
        path TEXT
      )''');
    batch.execute('''
      CREATE TABLE note_seen (
        note_id TEXT PRIMARY KEY,
        seen_at TEXT NOT NULL
      )''');
    batch.execute('''
      CREATE TRIGGER note_seen_gone AFTER DELETE ON notes
      BEGIN
        DELETE FROM note_seen WHERE note_id = OLD.id;
      END''');
  }

  /// A note whose words show only after a check on this device. The check itself is no part of the database: the PIN
  /// is kept with this device's settings (`AppLock`).
  /// `private_at`: when `private` was last chosen, so an edit from a device that had not heard of it never undoes it.
  static void _lock(Batch batch) {
    batch.execute('ALTER TABLE notes ADD COLUMN private INTEGER NOT NULL DEFAULT 0');
    batch.execute('ALTER TABLE notes ADD COLUMN private_at TEXT');
    // The notes are asked for once more: what came before this upgrade came without the two.
    batch.execute("DELETE FROM sync_meta WHERE key = 'cursor:notes'");
    batch.execute('''
      CREATE TRIGGER IF NOT EXISTS note_keys_private AFTER UPDATE OF private ON notes
      WHEN OLD.private IS NOT NEW.private BEGIN
        DELETE FROM note_keys WHERE note_id = NEW.id;
      END''');
  }

  /// Lines that hold a link to a note, as `MarkedText` writes one: the words an index and its readers share.
  static String linking([String t = '']) => "${t}deleted_at IS NULL AND instr(${t}marks, '\"kind\":\"note\"') > 0";

  static String _unindex(String id) => [
    for (final t in ['note_search', 'note_keys'])
      'DELETE FROM $t WHERE note_id IN (SELECT note_id FROM note_blocks WHERE ${linking()} AND instr(marks, $id) > 0);',
  ].join(' ');

  /// Templates, and links between notes. A link shows the other note's title, so what search holds of the notes that
  /// link to it, and their place in title order, go when that title does, or the first words of a note without one.
  static void _links(Batch batch) {
    batch.execute('ALTER TABLE notes ADD COLUMN template INTEGER NOT NULL DEFAULT 0');
    // The notes are asked for once more: what came before this upgrade came without it.
    batch.execute("DELETE FROM sync_meta WHERE key = 'cursor:notes'");
    batch.execute('CREATE INDEX idx_blocks_links ON note_blocks(note_id) WHERE ${linking()}');
    batch.execute('CREATE INDEX idx_notes_templates ON notes(edited_at DESC, id) WHERE template = 1');
    for (final (name, event, only) in [
      ('new', 'INSERT', ''),
      (
        'changed',
        'UPDATE OF title, private, deleted_at',
        'WHEN OLD.title IS NOT NEW.title OR OLD.private IS NOT NEW.private OR OLD.deleted_at IS NOT NEW.deleted_at',
      ),
    ]) {
      batch.execute('CREATE TRIGGER search_links_$name AFTER $event ON notes $only BEGIN ${_unindex('NEW.id')} END');
    }
    const untitled = "EXISTS (SELECT 1 FROM notes WHERE id = NEW.note_id AND trim(title) = '')";
    for (final (name, event, only) in [
      ('line', 'INSERT', 'WHEN $untitled'),
      (
        'line_changed',
        'UPDATE OF text, position, deleted_at',
        '''WHEN (OLD.text IS NOT NEW.text OR OLD.position IS NOT NEW.position OR OLD.deleted_at IS NOT NEW.deleted_at)
           AND $untitled''',
      ),
    ]) {
      batch.execute(
        'CREATE TRIGGER search_links_$name AFTER $event ON note_blocks $only BEGIN ${_unindex('NEW.note_id')} END',
      );
    }
  }

  static const _accountColumnsSynced =
      'name, owner_id, icon, color, is_shared, created_at, updated_at, trashed_at, deleted_at';

  static const _local = "NOT EXISTS (SELECT 1 FROM sync_meta WHERE key = 'applying')";

  /// Tables that are this device's own and hold ids of notes: emptied with the notes.
  static const ownTables = ['moves', 'file_copies', 'note_seen'];

  /// Runs [work] with the outbox triggers off: rows from the cloud, or rows it never heard of.
  static Future<void> quietly(Transaction txn, Future<void> Function() work) async {
    await txn.insert('sync_meta', {'key': 'applying', 'value': '1'}, conflictAlgorithm: ConflictAlgorithm.replace);
    await work();
    await txn.delete('sync_meta', where: 'key = ?', whereArgs: ['applying']);
  }

  static void _outboxTriggers(Batch batch, String table, {String? updateOf}) {
    for (final (event, row, op) in [
      ('INSERT', 'NEW', 'upsert'),
      (updateOf == null ? 'UPDATE' : 'UPDATE OF $updateOf', 'NEW', 'upsert'),
      ('DELETE', 'OLD', 'delete'),
    ]) {
      batch.execute('''
        CREATE TRIGGER sync_${table}_${event.split(' ').first.toLowerCase()} AFTER $event ON $table
        WHEN $_local
        BEGIN
          INSERT OR REPLACE INTO sync_outbox (tbl, row_id, op) VALUES ('$table', $row.id, '$op');
        END''');
    }
  }
}
