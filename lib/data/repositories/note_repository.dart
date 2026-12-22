import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../../core/utils/days.dart';
import '../../core/utils/fold.dart';
import '../models/models.dart';
import '../../state/note_doc.dart';
import '../../state/search.dart';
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

  /// With a [query], a note's lines are those it finds, where it finds any.
  Future<NotePage> _page(
    String sql,
    List<Object?> args,
    String countSql,
    List<Object?> countArgs,
    int page, {
    SearchQuery query = SearchQuery.none,
  }) async {
    final total = _firstInt(await db.rawQuery(countSql, countArgs));
    final pages = total == 0 ? 1 : (total + NotePage.size - 1) ~/ NotePage.size;
    final at = page.clamp(1, pages);
    final rows = await db.rawQuery('$sql LIMIT ${NotePage.size} OFFSET ${(at - 1) * NotePage.size}', args);
    final notes = rows.map(Note.fromRow).toList();
    final matching = await _matching(notes, query);
    final others = [
      for (final n in notes)
        if (!matching.containsKey(n.id)) n,
    ];
    final previews = await _previews(others);
    final lines = {...matching, for (final (i, n) in others.indexed) n.id: previews[i]};
    final tallies = await _tallies(notes);
    return NotePage(
      [
        for (final n in notes)
          NoteItem(n, lines[n.id]!, items: tallies[n.id]?.$2 ?? 0, ticked: tallies[n.id]?.$1 ?? 0),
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
        '''SELECT id, kind, substr(text, 1, 300) AS text, checked, indent FROM note_blocks
           WHERE note_id = ? AND deleted_at IS NULL $open ORDER BY position, id LIMIT $_previewLines''',
        [n.id],
      );
    }
    final results = await batch.commit();
    return [
      for (final r in results)
        [
          for (final row in (r as List).cast<Map<String, Object?>>())
            _cardLine(row, row['text'] as String? ?? ''),
        ],
    ];
  }

  /// [indented] false for a line shown apart from those above it.
  static CardLine _cardLine(Map<String, Object?> row, String text, {bool indented = true}) => CardLine(
    row['id'] as String,
    text,
    kind: row['kind'] as String? ?? BlockKind.text,
    checked: (row['checked'] as int? ?? 0) == 1,
    indent: indented ? row['indent'] as int? ?? 0 : 0,
  );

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

  /// Writes the words of the notes that have none in `note_search`: all of them once, then those changed since.
  /// A few at a time, so a note being saved never waits long.
  Future<void> fillSearch() async {
    const some = 100;
    for (var got = some; got == some;) {
      got = await db.transaction((txn) async {
        final rows = await txn.rawQuery(
          '''SELECT n.id, n.title FROM notes n LEFT JOIN note_search s ON s.note_id = n.id
             WHERE s.note_id IS NULL AND n.deleted_at IS NULL LIMIT $some''',
        );
        if (rows.isEmpty) return 0;
        final ids = [for (final r in rows) r['id'] as String];
        final lines = <String, StringBuffer>{};
        for (final b in await txn.rawQuery(
          '''SELECT note_id, text FROM note_blocks WHERE note_id IN (${_marks(ids.length)}) AND deleted_at IS NULL
             ORDER BY note_id, position, id''',
          ids,
        )) {
          (lines[b['note_id'] as String] ??= StringBuffer())
            ..write('\n')
            ..write(foldWords(b['text'] as String? ?? '').text);
        }
        final batch = txn.batch();
        for (final r in rows) {
          final title = foldWords(r['title'] as String? ?? '').text;
          batch.insert('note_search', {'note_id': r['id'], 'title': title, 'words': '$title${lines[r['id']] ?? ''}'});
        }
        await batch.commit(noResult: true);
        return rows.length;
      });
    }
  }

  /// Notes in [scope] and everything under it that [query] and [filter] ask for, archived ones too: those with a
  /// match in the title first, then the last edited. Each comes with the lines that match. [edited]: the moments
  /// they were edited between, the second not included.
  Future<NotePage> search(
    Place scope,
    String query, {
    SearchFilter filter = SearchFilter.none,
    (DateTime, DateTime)? edited,
    int page = 1,
  }) async {
    final q = SearchQuery.parse(query);
    if (q.isEmpty && filter.isEmpty) return NotePage.empty;
    if (!q.isEmpty) await fillSearch();

    final where = <String>['n.deleted_at IS NULL'];
    final args = <Object?>[];
    var live = '';
    if (filter.trashed && scope.isHome) {
      // As the Trash lists them: a note deleted by itself stays there when its category is deleted too.
      where.add('n.account_id IN (SELECT id FROM accounts WHERE trashed_at IS NULL AND deleted_at IS NULL)');
    } else {
      final (sql, liveArgs) = _liveCategories(scope);
      final (within, withinArgs) = _within(scope);
      live = sql;
      args.addAll([...liveArgs, ...withinArgs]);
      where.add(within);
    }
    void need(String sql, [List<Object?> values = const []]) {
      where.add(sql);
      args.addAll(values);
    }

    need(filter.trashed ? 'n.trashed_at IS NOT NULL' : 'n.trashed_at IS NULL');
    if (filter.archived) need('n.archived_at IS NOT NULL');
    if (filter.pinned) need('n.pinned = 1');
    if (filter.color case (final name,)) need('n.color IS ?', [name]);
    if (filter.writtenBy case final who?) need('n.created_by = ?', [who]);
    if (edited case (final from, final to)) need('n.edited_at >= ? AND n.edited_at < ?', [toIso(from), toIso(to)]);
    if (filter.hasList) {
      need(
        'EXISTS (SELECT 1 FROM note_blocks b WHERE b.note_id = n.id AND b.deleted_at IS NULL AND b.kind = ?)',
        [BlockKind.check],
      );
    }
    for (final t in q.want) {
      need('instr(s.words, ?) > 0', [t.needle]);
    }
    for (final t in q.without) {
      need('instr(s.words, ?) = 0', [t.needle]);
    }

    final from = '''FROM notes n ${q.isEmpty ? '' : 'JOIN note_search s ON s.note_id = n.id'}
      WHERE ${where.join(' AND ')}''';
    final inTitle = q.want.isEmpty ? '' : '(${[for (final _ in q.want) 'instr(s.title, ?) > 0'].join(' OR ')}) DESC, ';
    return _page(
      '$live SELECT n.* $from ORDER BY ${inTitle}n.edited_at DESC, n.id',
      [...args, for (final t in q.want) t.needle],
      '$live SELECT COUNT(*) $from',
      args,
      page,
      query: q,
    );
  }

  /// How many matching lines a card shows.
  static const _matchLines = 3;

  /// Android reads no row over about 1 MB, and a note may be longer: its words are read in pieces.
  static const _piece = 200000;

  /// The lines of each note that [q] finds, ticked ones too: the first for each word, then the next ones. A note
  /// with none (its title matches, or nothing was asked for by word) is not in the map.
  Future<Map<String, List<CardLine>>> _matching(List<Note> notes, SearchQuery q) async {
    if (notes.isEmpty || q.want.isEmpty) return const {};
    final batch = db.batch();
    final of = <String>[];
    for (final r in await db.rawQuery(
      '''SELECT note_id, substr(words, 1, $_piece) AS words, length(words) AS size FROM note_search
         WHERE note_id IN (${_marks(notes.length)})''',
      [for (final n in notes) n.id],
    )) {
      final words = StringBuffer(r['words'] as String);
      for (var from = _piece; from < (r['size'] as int); from += _piece) {
        final more = await db.rawQuery(
          'SELECT substr(words, ?, $_piece) AS words FROM note_search WHERE note_id = ?',
          [from + 1, r['note_id']],
        );
        if (more.isNotEmpty) words.write(more.first['words']);
      }
      // The first line is the title; the others are the blocks, in order.
      final lines = words.toString().split('\n');
      final picked = <int>{};
      for (final t in q.want) {
        final k = lines.indexWhere((l) => l.contains(t.needle), 1);
        if (k > 0 && picked.length < _matchLines) picked.add(k - 1);
      }
      for (var k = 1; k < lines.length && picked.length < _matchLines; k++) {
        if (q.want.any((t) => lines[k].contains(t.needle))) picked.add(k - 1);
      }
      for (final k in picked.toList()..sort()) {
        of.add(r['note_id'] as String);
        batch.rawQuery(
          '''SELECT id, kind, text, checked, indent FROM note_blocks
             WHERE note_id = ? AND deleted_at IS NULL ORDER BY position, id LIMIT 1 OFFSET ?''',
          [r['note_id'], k],
        );
      }
    }
    if (of.isEmpty) return const {};
    final out = <String, List<CardLine>>{};
    for (final (i, r) in (await batch.commit()).indexed) {
      for (final row in (r as List).cast<Map<String, Object?>>()) {
        (out[of[i]] ??= []).add(_cardLine(row, snippet(row['text'] as String? ?? '', q), indented: false));
      }
    }
    return out;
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
