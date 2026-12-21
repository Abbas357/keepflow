import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../../core/utils/days.dart';
import '../models/models.dart';
import '../../state/note_doc.dart';
import 'app_repository.dart';

/// Notes and their blocks. Every write here is local; the outbox triggers queue it for the cloud.
class NoteRepository {
  final AppRepository base;

  NoteRepository(this.base);

  Database get db => base.db;

  static const trashDays = 30;

  /// How many calendar days a note or category in the trash has left; 0 on its last day.
  static int daysLeft(DateTime trashedAt, [DateTime? now]) =>
      (trashDays - daysBetween(trashedAt, now ?? DateTime.now())).clamp(0, trashDays);

  static const _shown = 'n.deleted_at IS NULL AND n.archived_at IS NULL AND n.trashed_at IS NULL';
  static const _order = 'n.pinned DESC, n.position, n.id';
  static const _previewLines = 8;

  /// A stamp after the row's own, so a later change on this device is never taken for an older one (see 0002_notes.sql).
  static const _bump =
      "CASE WHEN updated_at < ? THEN ? ELSE strftime('%Y-%m-%dT%H:%M:%fZ', updated_at, '+0.001 seconds') END";

  static String _marks(int n) => List.filled(n, '?').join(', ');

  static Iterable<List<T>> _chunks<T>(List<T> all, [int size = 500]) sync* {
    for (var i = 0; i < all.length; i += size) {
      yield all.sublist(i, i + size > all.length ? all.length : i + size);
    }
  }

  /// The categories that show under [scope], [scope] included when it is a sub-category: none in the trash, nor under one.
  static (String, List<Object?>) _liveCategories(Place scope) {
    final (start, args) = scope.isHome
        ? ('c.parent_id IS NULL', <Object?>[])
        : scope.isTop
        ? ('c.parent_id IS NULL AND c.account_id = ?', <Object?>[scope.accountId])
        : ('c.id = ?', <Object?>[scope.categoryId]);
    return (
      '''WITH RECURSIVE live(id, account_id) AS (
           SELECT c.id, c.account_id FROM categories c JOIN accounts a ON a.id = c.account_id
           WHERE $start AND c.trashed_at IS NULL AND c.deleted_at IS NULL
             AND a.trashed_at IS NULL AND a.deleted_at IS NULL
           UNION
           SELECT c.id, c.account_id FROM categories c JOIN live l ON c.parent_id = l.id AND c.account_id = l.account_id
           WHERE c.trashed_at IS NULL AND c.deleted_at IS NULL)''',
      args,
    );
  }

  /// The notes [scope] holds, in it and everything under it, as a condition on `n` after [_liveCategories].
  static (String, List<Object?>) _within(Place scope) {
    if (scope.isHome) {
      return (
        '''n.account_id IN (SELECT id FROM accounts WHERE trashed_at IS NULL AND deleted_at IS NULL)
           AND (n.category_id IS NULL OR n.category_id IN (SELECT id FROM live))''',
        const [],
      );
    }
    if (scope.isTop) {
      return (
        'n.account_id = ? AND (n.category_id IS NULL OR n.category_id IN (SELECT id FROM live))',
        [scope.accountId],
      );
    }
    return ('n.account_id = ? AND n.category_id IN (SELECT id FROM live)', [scope.accountId]);
  }

  Future<NotePage> _page(String sql, List<Object?> args, String countSql, List<Object?> countArgs, int page) async {
    final total = _firstInt(await db.rawQuery(countSql, countArgs));
    final pages = total == 0 ? 1 : (total + NotePage.size - 1) ~/ NotePage.size;
    final at = page.clamp(1, pages);
    final rows = await db.rawQuery('$sql LIMIT ${NotePage.size} OFFSET ${(at - 1) * NotePage.size}', args);
    final notes = rows.map(Note.fromRow).toList();
    final lines = await _previews(notes);
    final tallies = await _tallies(notes);
    return NotePage(
      [
        for (final (i, n) in notes.indexed)
          NoteItem(n, lines[i], items: tallies[n.id]?.$2 ?? 0, ticked: tallies[n.id]?.$1 ?? 0),
      ],
      total,
      at,
    );
  }

  static int _firstInt(List<Map<String, Object?>> rows) =>
      rows.isEmpty ? 0 : (rows.first.values.first as num? ?? 0).toInt();

  /// The first lines of each, in one round trip. Ticked items are left out of a note that moves them to the
  /// bottom or hides them: its card shows what is still to do.
  Future<List<List<CardLine>>> _previews(List<Note> notes) async {
    if (notes.isEmpty) return const [];
    final batch = db.batch();
    for (final n in notes) {
      final open = n.checkedMode == CheckedMode.stay ? '' : "AND NOT (kind = '${BlockKind.check}' AND checked = 1)";
      batch.rawQuery(
        '''SELECT id, kind, substr(text, 1, 300) AS text, marks, checked, indent FROM note_blocks
           WHERE note_id = ? AND deleted_at IS NULL $open ORDER BY position, id LIMIT $_previewLines''',
        [n.id],
      );
    }
    final results = await batch.commit();
    return [
      for (final r in results)
        [
          for (final row in (r as List).cast<Map<String, Object?>>())
            CardLine(
              row['id'] as String,
              row['text'] as String? ?? '',
              kind: row['kind'] as String? ?? BlockKind.text,
              marks: row['marks'] as String?,
              checked: (row['checked'] as int? ?? 0) == 1,
              indent: row['indent'] as int? ?? 0,
            ),
        ],
    ];
  }

  /// How many items each note holds and how many are ticked, by note id: (ticked, items).
  Future<Map<String, (int, int)>> _tallies(List<Note> notes) async {
    if (notes.isEmpty) return const {};
    final rows = await db.rawQuery(
      '''SELECT note_id, COUNT(*) AS items, SUM(checked) AS ticked FROM note_blocks
         WHERE note_id IN (${_marks(notes.length)}) AND kind = ? AND deleted_at IS NULL GROUP BY note_id''',
      [for (final n in notes) n.id, BlockKind.check],
    );
    return {
      for (final r in rows)
        r['note_id'] as String: ((r['ticked'] as num? ?? 0).toInt(), (r['items'] as num? ?? 0).toInt()),
    };
  }

  /// The notes directly in [p], pinned first, a page at a time.
  Future<NotePage> inPlace(Place p, {int page = 1}) {
    const where = 'n.account_id = ? AND n.category_id IS ? AND $_shown';
    final args = [p.accountId, p.categoryId];
    return _page(
      'SELECT n.* FROM notes n WHERE $where ORDER BY $_order',
      args,
      'SELECT COUNT(*) FROM notes n WHERE $where',
      args,
      page,
    );
  }

  /// Archived notes of every category that shows, the latest first.
  Future<NotePage> archived({int page = 1}) {
    final (live, liveArgs) = _liveCategories(const Place.home());
    final (within, args) = _within(const Place.home());
    final where = '$within AND n.deleted_at IS NULL AND n.trashed_at IS NULL AND n.archived_at IS NOT NULL';
    return _page(
      '$live SELECT n.* FROM notes n WHERE $where ORDER BY n.archived_at DESC, n.id',
      [...liveArgs, ...args],
      '$live SELECT COUNT(*) FROM notes n WHERE $where',
      [...liveArgs, ...args],
      page,
    );
  }

  /// Notes put in the trash on their own, the latest first. Those inside a top category in the trash go with it.
  Future<NotePage> trashed({int page = 1}) {
    const where = '''n.deleted_at IS NULL AND n.trashed_at IS NOT NULL
      AND n.account_id IN (SELECT id FROM accounts WHERE trashed_at IS NULL AND deleted_at IS NULL)''';
    return _page(
      'SELECT n.* FROM notes n WHERE $where ORDER BY n.trashed_at DESC, n.id',
      const [],
      'SELECT COUNT(*) FROM notes n WHERE $where',
      const [],
      page,
    );
  }

  /// SQLite's lower() folds only A to Z, so a word is folded the same way: other letters must match as typed.
  static String fold(String s) => String.fromCharCodes(s.codeUnits.map((c) => c >= 65 && c <= 90 ? c + 32 : c));

  /// The words searched for, each once. A long paste is searched by its first [maxWords]: each word is two
  /// parameters, and SQLite on older phones takes no more than 999.
  static List<String> words(String query) => {
    for (final w in query.trim().split(RegExp(r'\s+')))
      if (w.isNotEmpty) fold(w),
  }.take(maxWords).toList();

  static const maxWords = 32;

  /// Notes in [scope] and everything under it whose title or text holds every word of [query], archived ones too.
  Future<NotePage> search(Place scope, String query, {int page = 1}) {
    final ws = words(query);
    if (ws.isEmpty) return Future.value(NotePage.empty);
    final (live, liveArgs) = _liveCategories(scope);
    final (within, withinArgs) = _within(scope);
    final match = [
      for (final _ in ws)
        '''(instr(lower(n.title), ?) > 0 OR EXISTS (SELECT 1 FROM note_blocks b
             WHERE b.note_id = n.id AND b.deleted_at IS NULL AND instr(lower(b.text), ?) > 0))''',
    ].join(' AND ');
    final where = '$within AND n.deleted_at IS NULL AND n.trashed_at IS NULL AND $match';
    final args = [
      ...liveArgs,
      ...withinArgs,
      for (final w in ws) ...[w, w],
    ];
    return _page(
      '$live SELECT n.* FROM notes n WHERE $where ORDER BY n.archived_at IS NOT NULL, n.edited_at DESC, n.id',
      args,
      '$live SELECT COUNT(*) FROM notes n WHERE $where',
      args,
      page,
    );
  }

  /// How many notes show directly in each place, by (account, category). Sums over the tree are the caller's.
  Future<Map<(String, String?), int>> counts() => _counts(_shown);

  /// Notes that come back when a category in the trash is restored: all but those gone or in the trash on their own.
  Future<Map<(String, String?), int>> keptCounts() => _counts('n.deleted_at IS NULL AND n.trashed_at IS NULL');

  Future<Map<(String, String?), int>> _counts(String where) async => {
    for (final r in await db.rawQuery(
      'SELECT n.account_id, n.category_id, COUNT(*) AS n FROM notes n WHERE $where GROUP BY n.account_id, n.category_id',
    ))
      (r['account_id'] as String, r['category_id'] as String?): (r['n'] as num).toInt(),
  };

  Future<Note?> note(String id) async {
    final rows = await db.query('notes', where: 'id = ?', whereArgs: [id]);
    return rows.isEmpty ? null : Note.fromRow(rows.first);
  }

  /// In order; [removed] also gives the rows taken out, so a merge knows of them.
  Future<List<Block>> blocks(String noteId, {bool removed = false}) async {
    final rows = await db.query(
      'note_blocks',
      where: removed ? 'note_id = ?' : 'note_id = ? AND deleted_at IS NULL',
      whereArgs: [noteId],
      orderBy: 'position, id',
    );
    return rows.map(Block.fromRow).toList();
  }

  /// Writes one save of a note and gives the stamps its rows now carry: (blocks by id, the note's).
  Future<(Map<String, String>, String)> save(DocSave s) async {
    final stamps = <String, String>{};
    var noteStamp = '';
    await db.transaction((txn) async {
      final now = isoNow();
      final found = await txn.query('notes', columns: ['updated_at', 'deleted_at'], where: 'id = ?', whereArgs: [s.noteId]);
      // Gone for good, here or on another device: its words are not written back.
      if (found.isNotEmpty && found.first['deleted_at'] != null) {
        noteStamp = found.first['updated_at'] as String;
        return;
      }
      if (found.isEmpty) {
        final first = await txn.rawQuery(
          '''SELECT MIN(position) FROM notes WHERE account_id = ? AND category_id IS ? AND deleted_at IS NULL''',
          [s.accountId, s.categoryId],
        );
        final top = (first.first.values.first as num?)?.toDouble();
        noteStamp = stampAfter(null);
        await txn.insert('notes', {
          'id': s.noteId,
          'account_id': s.accountId,
          'category_id': s.categoryId,
          'title': s.title ?? '',
          'pinned': 0,
          'position': top == null ? 1 : top - 1,
          'edited_at': now,
          'created_by': base.actor.id,
          'created_at': now,
          'updated_at': noteStamp,
        });
      } else {
        noteStamp = found.first['updated_at'] as String;
        if (s.title != null || s.words) {
          noteStamp = stampAfter(noteStamp);
          await txn.update(
            'notes',
            {'title': ?s.title, if (s.words) 'edited_at': now, 'updated_at': noteStamp},
            where: 'id = ?',
            whereArgs: [s.noteId],
          );
        }
      }

      final ids = [for (final b in s.blocks) b['id'] as String, ...s.removed];
      final had = <String, String>{};
      for (final chunk in _chunks(ids)) {
        for (final r in await txn.query(
          'note_blocks',
          columns: ['id', 'updated_at'],
          where: 'id IN (${_marks(chunk.length)})',
          whereArgs: chunk,
        )) {
          had[r['id'] as String] = r['updated_at'] as String;
        }
      }
      final batch = txn.batch();
      for (final b in s.blocks) {
        final id = b['id'] as String;
        final stamp = stamps[id] = stampAfter(had[id]);
        final row = {...b, 'account_id': s.accountId, 'note_id': s.noteId, 'updated_at': stamp, 'deleted_at': null};
        if (had.containsKey(id)) {
          batch.update('note_blocks', row, where: 'id = ?', whereArgs: [id]);
        } else {
          batch.insert('note_blocks', row);
        }
      }
      for (final id in s.removed) {
        if (!had.containsKey(id)) continue;
        batch.update(
          'note_blocks',
          {'text': '', 'marks': null, 'deleted_at': now, 'updated_at': stamps[id] = stampAfter(had[id])},
          where: 'id = ?',
          whereArgs: [id],
        );
      }
      await batch.commit(noResult: true);
    });
    return (stamps, noteStamp);
  }

  Future<void> _set(String id, Map<String, Object?> values) {
    final now = isoNow();
    final cols = values.keys.map((k) => '$k = ?').join(', ');
    return db.rawUpdate('UPDATE notes SET $cols, updated_at = $_bump WHERE id = ?', [...values.values, now, now, id]);
  }

  Future<void> setPinned(String id, bool pinned) => _set(id, {'pinned': pinned ? 1 : 0});

  Future<void> setColor(String id, String? color) => _set(id, {'color': color});

  Future<void> setCheckedMode(String id, String mode) => _set(id, {'checked_mode': mode});

  Future<void> moveTo(String id, String? categoryId) => _set(id, {'category_id': categoryId});

  Future<void> setArchived(String id, DateTime? at) => _set(id, {'archived_at': at == null ? null : toIso(at)});

  Future<void> setTrashed(String id, DateTime? at) => _set(id, {'trashed_at': at == null ? null : toIso(at)});

  /// Out of the trash, into [categoryId] of its top category (null: directly in it).
  Future<void> restore(String id, String? categoryId) => _set(id, {'trashed_at': null, 'category_id': categoryId});

  /// Rows of notes in the trash on their own: what the trash's days are counted on.
  Future<List<Note>> trashedNotes() async =>
      (await db.query('notes', where: 'deleted_at IS NULL AND trashed_at IS NOT NULL')).map(Note.fromRow).toList();

  /// Gone for good: the words are blanked and deleted_at set. Only the empty rows stay, so other devices learn of it.
  /// [categories] take every note in them; [account] takes all of a top category, its row too.
  Future<void> purge({List<String> notes = const [], List<String> categories = const [], String? account}) async {
    final now = isoNow();
    await db.transaction((txn) async {
      Future<void> notesWhere(String where, List<Object?> args) async {
        await txn.rawUpdate(
          '''UPDATE note_blocks SET text = '', marks = NULL, deleted_at = COALESCE(deleted_at, ?), updated_at = $_bump
             WHERE note_id IN (SELECT id FROM notes WHERE $where) AND (deleted_at IS NULL OR text <> '' OR marks IS NOT NULL)''',
          [now, now, now, ...args],
        );
        await txn.rawUpdate(
          "UPDATE notes SET title = '', deleted_at = ?, updated_at = $_bump WHERE ($where) AND deleted_at IS NULL",
          [now, now, now, ...args],
        );
      }

      for (final chunk in _chunks(notes)) {
        await notesWhere('id IN (${_marks(chunk.length)})', chunk);
      }
      for (final chunk in _chunks(categories)) {
        final marks = _marks(chunk.length);
        await notesWhere('category_id IN ($marks)', chunk);
        await txn.rawUpdate(
          "UPDATE categories SET name = '', deleted_at = ?, updated_at = ? WHERE id IN ($marks) AND deleted_at IS NULL",
          [now, now, ...chunk],
        );
      }
      if (account != null) {
        await notesWhere('account_id = ?', [account]);
        await txn.rawUpdate(
          "UPDATE categories SET name = '', deleted_at = ?, updated_at = ? WHERE account_id = ? AND deleted_at IS NULL",
          [now, now, account],
        );
        await txn.rawUpdate(
          "UPDATE accounts SET name = '', deleted_at = ?, updated_at = ? WHERE id = ? AND deleted_at IS NULL",
          [now, now, account],
        );
      }
    });
  }
}
