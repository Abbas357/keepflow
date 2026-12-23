import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../../core/utils/days.dart';
import '../../core/utils/fold.dart';
import '../models/models.dart';
import '../../state/marked_text.dart';
import '../../state/note_doc.dart';
import '../../state/search.dart';
import '../../state/note_order.dart';
import '../../state/positions.dart';
import '../../state/versions.dart';
import 'activity_repository.dart';
import 'app_repository.dart';
import 'file_repository.dart';
import 'link_repository.dart';
import 'move_repository.dart';
import 'reminder_repository.dart';
import 'version_repository.dart';

/// Whether a note is private goes by a stamp of its own, not by the last change to the note, as in the cloud
/// (0008_lock.sql): the two columns as [a] or [b] has them, whichever was chosen later. Nothing when neither was.
Map<String, Object?> laterPrivate(Map<String, Object?> a, Map<String, Object?> b) {
  DateTime? at(Map<String, Object?> r) => switch (r['private_at']) {
    final String s => DateTime.parse(s),
    _ => null,
  };
  final (first, second) = (at(a), at(b));
  if (first == null && second == null) return const {};
  final from = second == null || first != null && !first.isBefore(second) ? a : b;
  return {'private': from['private'], 'private_at': from['private_at']};
}

/// Notes and their blocks. Every write here is local; the outbox triggers queue it for the cloud.
class NoteRepository {
  final AppRepository base;

  final ReminderRepository reminders;
  late final FileRepository files = FileRepository(base);
  late final VersionRepository versions = VersionRepository(base);
  late final ActivityRepository activity = ActivityRepository(base);
  late final MoveRepository moves = MoveRepository(base);
  late final LinkRepository links = LinkRepository(base);

  NoteRepository(this.base, [ReminderRepository? reminders]) : reminders = reminders ?? ReminderRepository(base);

  Database get db => base.db;

  static const trashDays = 30;

  /// How many calendar days a note or category in the trash has left; 0 on its last day.
  static int daysLeft(DateTime trashedAt, [DateTime? now]) =>
      (trashDays - daysBetween(trashedAt, now ?? DateTime.now())).clamp(0, trashDays);

  static const _shown = 'n.deleted_at IS NULL AND n.archived_at IS NULL AND n.trashed_at IS NULL AND n.template = 0';
  static const _previewLines = 8;
  static const _fileKinds = "'${BlockKind.image}', '${BlockKind.video}', '${BlockKind.file}'";

  /// The name of the file in block `b`; null for a line of words.
  static const _fileName = '''(SELECT f.name FROM note_files f
    WHERE f.block_id = b.id AND f.note_id = b.note_id AND f.deleted_at IS NULL LIMIT 1)''';

  /// Pinned notes first in a category, whatever the order. In title order the key is `k`, from [_from].
  static String _orderBy(NoteSort sort) => switch (sort) {
    NoteSort.hand => 'n.pinned DESC, n.position, n.id',
    NoteSort.edited => 'n.pinned DESC, n.edited_at DESC, n.id',
    NoteSort.created => 'n.pinned DESC, n.created_at DESC, n.id',
    NoteSort.title => 'n.pinned DESC, k.title_key, n.id',
    NoteSort.archived => 'n.archived_at DESC, n.id',
  };

  /// The Archive is not split by pin: a note is pinned only in its category.
  static String _archiveOrderBy(NoteSort sort) => switch (sort) {
    NoteSort.edited => 'n.edited_at DESC, n.id',
    NoteSort.created => 'n.created_at DESC, n.id',
    NoteSort.title => 'k.title_key, n.id',
    _ => 'n.archived_at DESC, n.id',
  };

  Future<String> _from(NoteSort sort) async {
    if (sort != NoteSort.title) return 'notes n';
    await ensureTitleKeys();
    return 'notes n LEFT JOIN note_keys k ON k.note_id = n.id';
  }

  /// The keys of title order for every note that lacks one: they go whenever a title or a first line changes.
  /// In one transaction, so a save cannot slip in between reading a title and writing its key. A private note with
  /// no title goes by nothing: its place would hint at its first line.
  Future<void> ensureTitleKeys() => db.transaction((txn) async {
    final rows = await txn.rawQuery('''SELECT n.id, n.title, ${LinkRepository.firstLine()} FROM notes n
         WHERE n.deleted_at IS NULL AND NOT EXISTS (SELECT 1 FROM note_keys k WHERE k.note_id = n.id)''');
    if (rows.isEmpty) return;
    final batch = txn.batch();
    for (final r in await LinkRepository.firsts(txn, rows)) {
      batch.insert('note_keys', {
        'note_id': r['id'],
        'title_key': titleKey(r['title'] as String? ?? '', r['first'] as String? ?? ''),
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
    await batch.commit(noResult: true);
  });

  /// A stamp after the row's own, so a later change on this device is never taken for an older one (see 0002_notes.sql).
  static const bump =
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

  /// Every note that shows on some screen, archived ones too: the start of a statement, a condition on `n`, and
  /// their arguments.
  static (String, String, List<Object?>) live() {
    final (cte, cteArgs) = _liveCategories(const Place.home());
    final (within, args) = _within(const Place.home());
    return (cte, '$within AND n.deleted_at IS NULL AND n.trashed_at IS NULL', [...cteArgs, ...args]);
  }

  /// With a [query], a note's lines are those it finds, where it finds any.
  Future<NotePage> _page(
    String sql,
    List<Object?> args,
    String countSql,
    List<Object?> countArgs,
    int page, {
    SearchQuery query = SearchQuery.none,
    List<String?> colours = const [],
  }) async {
    final total = _firstInt(await db.rawQuery(countSql, countArgs));
    final pages = total == 0 ? 1 : (total + NotePage.size - 1) ~/ NotePage.size;
    final at = page.clamp(1, pages);
    final rows = await db.rawQuery('$sql LIMIT ${NotePage.size} OFFSET ${(at - 1) * NotePage.size}', args);
    final notes = rows.map(Note.fromRow).toList();
    final told = [
      for (final n in notes)
        if (!n.private) n,
    ];
    final matching = await _matching(told, query);
    final others = [
      for (final n in told)
        if (!matching.containsKey(n.id)) n,
    ];
    final previews = await _previews(others);
    final lines = {...matching, for (final (i, n) in others.indexed) n.id: previews[i]};
    final tallies = await _tallies(told);
    final ids = [for (final n in notes) n.id];
    final (due, attached, unseen, onTheirWay) = await (
      reminders.ofNotes(ids),
      files.ofNotes([for (final n in told) n.id]),
      newsIn(ids),
      moves.moving(),
    ).wait;
    return NotePage(
      [
        for (final n in notes)
          NoteItem(
            n,
            lines[n.id] ?? const [],
            items: tallies[n.id]?.$2 ?? 0,
            ticked: tallies[n.id]?.$1 ?? 0,
            reminder: due[n.id]?.first,
            reminders: due[n.id]?.length ?? 0,
            cover: attached[n.id]?.cover,
            pictures: attached[n.id]?.pictures ?? 0,
            attached: attached[n.id]?.attached ?? 0,
            isNew: unseen.contains(n.id),
            moving: onTheirWay.contains(n.id),
          ),
      ],
      total,
      at,
      colours: colours,
    );
  }

  static int _firstInt(List<Map<String, Object?>> rows) =>
      rows.isEmpty ? 0 : (rows.first.values.first as num? ?? 0).toInt();

  /// The first lines of each, in one round trip. Ticked items are left out of a note that moves them to the
  /// bottom or hides them: its card shows what is still to do. Pictures and files show on the card in their own way.
  Future<List<List<CardLine>>> _previews(List<Note> notes) async {
    if (notes.isEmpty) return const [];
    final batch = db.batch();
    for (final n in notes) {
      final open = n.checkedMode == CheckedMode.stay ? '' : "AND NOT (kind = '${BlockKind.check}' AND checked = 1)";
      batch.rawQuery(
        '''SELECT id, kind, substr(text, 1, 300) AS text, marks, checked, indent FROM note_blocks
           WHERE note_id = ? AND deleted_at IS NULL AND kind NOT IN ($_fileKinds) $open
           ORDER BY position, id LIMIT $_previewLines''',
        [n.id],
      );
    }
    final rows = [
      for (final (i, r) in (await batch.commit()).indexed)
        for (final row in (r as List).cast<Map<String, Object?>>()) {...row, 'of': i},
    ];
    final out = [for (final _ in notes) <CardLine>[]];
    for (final row in await LinkRepository.named(db, rows)) {
      out[row['of']! as int].add(_cardLine(row));
    }
    return out;
  }

  static CardLine _cardLine(Map<String, Object?> row) => CardLine(
    row['id'] as String,
    row['text'] as String? ?? '',
    kind: row['kind'] as String? ?? BlockKind.text,
    marks: row['marks'] as String?,
    checked: (row['checked'] as int? ?? 0) == 1,
    indent: row['indent'] as int? ?? 0,
  );

  /// A line [q] finds, cut to show its match. It stands apart from the lines around it, so it has no depth, and a
  /// numbered line shows a bullet: its number would be wrong.
  static CardLine _foundLine(Map<String, Object?> row, SearchQuery q) {
    final kind = row['kind'] as String? ?? BlockKind.text;
    final name = row['file_name'] as String? ?? '';
    final words = MarkedText.parse(row['text'] as String? ?? '', row['marks'] as String?);
    // Found by its file's name, not by its caption.
    final m = snippet(name.isNotEmpty && q.ranges(words.text).isEmpty ? MarkedText(name) : words, q);
    return CardLine(
      row['id'] as String,
      m.text,
      kind: kind == BlockKind.number ? BlockKind.bullet : kind,
      marks: m.json,
      checked: (row['checked'] as int? ?? 0) == 1,
    );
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

  /// The notes directly in [p], or those of one colour (`(null,)` for none).
  static (String, List<Object?>) _inPlace(Place p, (String?,)? colour) => (
    'n.account_id = ? AND n.category_id IS ? AND $_shown${colour == null ? '' : ' AND n.color IS ?'}',
    [p.accountId, p.categoryId, if (colour != null) colour.$1],
  );

  /// The notes directly in [p] in [sort] order, pinned first, a page at a time.
  Future<NotePage> inPlace(Place p, {int page = 1, NoteSort sort = NoteSort.hand, (String?,)? colour}) async {
    final (where, args) = _inPlace(p, colour);
    final (all, allArgs) = _inPlace(p, null);
    final colours = [
      for (final r in await db.rawQuery('SELECT DISTINCT n.color FROM notes n WHERE $all', allArgs))
        r['color'] as String?,
    ];
    return _page(
      'SELECT n.* FROM ${await _from(sort)} WHERE $where ORDER BY ${_orderBy(sort)}',
      args,
      'SELECT COUNT(*) FROM notes n WHERE $where',
      args,
      page,
      colours: colours,
    );
  }

  static List<(String, bool)> _ids(List<Map<String, Object?>> rows) => [
    for (final r in rows) (r['id'] as String, (r['pinned'] as int? ?? 0) == 1),
  ];

  /// Every note [inPlace] lists, as ids with whether each is pinned: "Select all" reaches the pages not on screen.
  Future<List<(String, bool)>> idsInPlace(Place p, {(String?,)? colour}) async {
    final (where, args) = _inPlace(p, colour);
    return _ids(await db.rawQuery('SELECT n.id, n.pinned FROM notes n WHERE $where', args));
  }

  static (String, String, List<Object?>) _archive() {
    final (live, liveArgs) = _liveCategories(const Place.home());
    final (within, args) = _within(const Place.home());
    return (
      live,
      '$within AND n.deleted_at IS NULL AND n.trashed_at IS NULL AND n.archived_at IS NOT NULL AND n.template = 0',
      [...liveArgs, ...args],
    );
  }

  /// Archived notes of every category that shows, the latest put away first unless [sort] says otherwise.
  Future<NotePage> archived({int page = 1, NoteSort sort = NoteSort.archived}) async {
    final (live, where, args) = _archive();
    return _page(
      '$live SELECT n.* FROM ${await _from(sort)} WHERE $where ORDER BY ${_archiveOrderBy(sort)}',
      args,
      '$live SELECT COUNT(*) FROM notes n WHERE $where',
      args,
      page,
    );
  }

  static (String, String, List<Object?>) _everywhere((String?,)? colour) {
    final (cte, where, args) = live();
    return (
      cte,
      '$where AND n.archived_at IS NULL AND n.template = 0${colour == null ? '' : ' AND n.color IS ?'}',
      [...args, if (colour != null) colour.$1],
    );
  }

  /// The notes of every category that shows, in one list: pinned first, then as [sort] says. By hand is a category's
  /// own order, so here it is the last edited first.
  Future<NotePage> everywhere({int page = 1, NoteSort sort = NoteSort.edited, (String?,)? colour}) async {
    final (cte, where, args) = _everywhere(colour);
    final (_, all, allArgs) = _everywhere(null);
    final colours = [
      for (final r in await db.rawQuery('$cte SELECT DISTINCT n.color FROM notes n WHERE $all', allArgs))
        r['color'] as String?,
    ];
    final by = NoteSort.forAll.contains(sort) ? sort : NoteSort.edited;
    return _page(
      '$cte SELECT n.* FROM ${await _from(by)} WHERE $where ORDER BY ${_orderBy(by)}',
      args,
      '$cte SELECT COUNT(*) FROM notes n WHERE $where',
      args,
      page,
      colours: colours,
    );
  }

  /// Every note [everywhere] lists that is in one of [accounts]: those this person may change.
  Future<List<(String, bool)>> idsEverywhere(List<String> accounts, {(String?,)? colour}) async {
    if (accounts.isEmpty) return const [];
    final (cte, where, args) = _everywhere(colour);
    return _ids(
      await db.rawQuery(
        '$cte SELECT n.id, n.pinned FROM notes n WHERE $where AND n.account_id IN (${_marks(accounts.length)})',
        [...args, ...accounts],
      ),
    );
  }

  /// What an export of [place] and all under it, or of [ids], would hold: the notes in the order of their places,
  /// archived ones too, how many are private, about how many letters they have, and their files.
  Future<({List<String> ids, Set<Place> places, int private, int letters, List<NoteFile> files})> toExport({
    Place? place,
    List<String>? ids,
  }) async {
    final (cte, cteArgs) = _liveCategories(place ?? const Place.home());
    final (within, args) = _within(place ?? const Place.home());
    final rows = <Map<String, Object?>>[];
    final files = <NoteFile>[];
    for (final some in ids == null ? [null] : _chunks(ids).toList()) {
      final where =
          '$within AND n.deleted_at IS NULL AND n.trashed_at IS NULL'
          '${some == null ? '' : ' AND n.id IN (${_marks(some.length)})'}';
      final all = [...cteArgs, ...args, ...?some];
      rows.addAll(
        await db.rawQuery(
          '''$cte SELECT n.id, n.account_id, n.category_id, n.private, n.position, length(n.title) + COALESCE((
               SELECT SUM(length(b.text)) FROM note_blocks b WHERE b.note_id = n.id AND b.deleted_at IS NULL), 0) AS letters
             FROM notes n WHERE $where''',
          all,
        ),
      );
      files.addAll([
        for (final r in await db.rawQuery(
          '''$cte SELECT f.* FROM note_files f JOIN notes n ON n.id = f.note_id
             JOIN note_blocks b ON b.id = f.block_id AND b.note_id = f.note_id
             WHERE $where AND f.deleted_at IS NULL AND b.deleted_at IS NULL''',
          all,
        ))
          NoteFile.fromRow(r),
      ]);
    }
    rows.sort((a, b) {
      final by = (a['position']! as num).compareTo(b['position']! as num);
      return by != 0 ? by : (a['id']! as String).compareTo(b['id']! as String);
    });
    return (
      ids: [for (final r in rows) r['id']! as String],
      places: {
        for (final r in rows)
          r['category_id'] == null
              ? Place.top(r['account_id']! as String)
              : Place.sub(r['account_id']! as String, r['category_id']! as String),
      },
      private: rows.where((r) => r['private'] == 1).length,
      letters: rows.fold(0, (sum, r) => sum + (r['letters']! as num).toInt()),
      files: files,
    );
  }

  static (String, String, List<Object?>) _templates() {
    final (cte, where, args) = live();
    return (cte, '$where AND n.template = 1', args);
  }

  /// The templates of every category that shows, the last edited first.
  Future<NotePage> templates({int page = 1}) async {
    final (cte, where, args) = _templates();
    return _page(
      '$cte SELECT n.* FROM notes n WHERE $where ORDER BY n.edited_at DESC, n.id',
      args,
      '$cte SELECT COUNT(*) FROM notes n WHERE $where',
      args,
      page,
    );
  }

  Future<List<(String, bool)>> idsArchived([List<String>? accounts]) async {
    final (live, where, args) = _archive();
    final mine = accounts == null ? '' : ' AND n.account_id IN (${_marks(accounts.length)})';
    return _ids(await db.rawQuery('$live SELECT n.id, n.pinned FROM notes n WHERE $where$mine', [...args, ...?accounts]));
  }

  // ---------------------------------------------------------------- seen

  /// Changed by another person since this one last had it open. A note edited before the cloud said by whom has no
  /// name on it, and counts as seen.
  static const _news = '''n.edited_by <> '' AND n.edited_by <> ? AND NOT EXISTS (
    SELECT 1 FROM note_seen s WHERE s.note_id = n.id AND s.seen_at >= n.edited_at)''';

  /// How many such notes show directly in each place of the shared top categories.
  Future<Map<(String, String?), int>> news() => _counts(
    '$_shown AND $_news AND n.account_id IN (SELECT id FROM accounts WHERE is_shared = 1 OR role <> ?)',
    [base.actor.id, AccountRole.owner.name],
  );

  /// Those of [ids] with such a change.
  Future<Set<String>> newsIn(List<String> ids) async => {
    for (final chunk in _chunks(ids))
      for (final r in await db.rawQuery(
        '''SELECT n.id FROM notes n WHERE n.id IN (${_marks(chunk.length)}) AND $_news
             AND n.account_id IN (SELECT id FROM accounts WHERE is_shared = 1 OR role <> ?)''',
        [...chunk, base.actor.id, AccountRole.owner.name],
      ))
        r['id'] as String,
  };

  /// True when there was something new to see.
  Future<bool> see(String id) async => await db.rawInsert(
        '''INSERT OR REPLACE INTO note_seen (note_id, seen_at) SELECT n.id, n.edited_at FROM notes n
           WHERE n.id = ? AND $_news''',
        [id, base.actor.id],
      ) > 0;

  /// Everything in [accounts] as it is now: a category that has just been shared with this person is not news.
  static Future<void> seeAll(DatabaseExecutor ex, List<String> accounts) => ex.rawInsert(
    '''INSERT OR REPLACE INTO note_seen (note_id, seen_at)
       SELECT id, edited_at FROM notes WHERE account_id IN (${_marks(accounts.length)}) AND deleted_at IS NULL''',
    accounts,
  );

  /// The top categories [ids] are in.
  Future<Set<String>> accountsOf(List<String> ids) async => {
    for (final chunk in _chunks(ids))
      for (final r in await db.rawQuery(
        'SELECT DISTINCT account_id FROM notes WHERE id IN (${_marks(chunk.length)})',
        chunk,
      ))
        r['account_id'] as String,
  };

  // ---------------------------------------------------------------- order by hand

  static const _group =
      'account_id = ? AND category_id IS ? AND pinned = ? AND deleted_at IS NULL AND archived_at IS NULL '
      'AND trashed_at IS NULL AND template = 0 AND id != ?';

  /// Puts note [id] just before or after [targetId], among the notes of the target's place that are pinned as it
  /// is. The neighbours come from the database, so a note dropped at the edge of a page lands between that note
  /// and the next one, on the next page. Only the moved note changes, unless its new neighbours leave no room.
  Future<void> placeNote(String id, String targetId, {required bool after}) => db.transaction((txn) async {
    final target = (await txn.query('notes', where: 'id = ?', whereArgs: [targetId])).firstOrNull;
    if (target == null || id == targetId) return;
    final group = [target['account_id'], target['category_id'], target['pinned'], id];
    final at = (target['position'] as num).toDouble();
    double? before = at;
    if (!after) {
      final above = await txn.rawQuery(
        'SELECT position FROM notes WHERE $_group AND (position < ? OR (position = ? AND id < ?)) '
        'ORDER BY position DESC, id DESC LIMIT 1',
        [...group, at, at, targetId],
      );
      before = above.isEmpty ? null : (above.first['position'] as num).toDouble();
    }
    Future<List<(String, double)>> run([int? limit]) async => [
      for (final r in await txn.rawQuery(
        'SELECT id, position FROM notes WHERE $_group AND (position > ? OR (position = ? AND id ${after ? '>' : '>='} ?)) '
        'ORDER BY position, id${limit == null ? '' : ' LIMIT $limit'}',
        [...group, at, at, targetId],
      ))
        (r['id'] as String, (r['position'] as num).toDouble()),
    ];
    var placed = Positions.insert(before, await run(1), 1);
    // No room between the neighbours: the run after them moves on, as far as it must.
    if (placed.moved.isNotEmpty) placed = Positions.insert(before, await run(), 1);
    await _positions(txn, {id: placed.fresh.single, ...placed.moved});
  });

  /// First or last among the notes of its place that are pinned as it is, across every page.
  Future<void> moveToEdge(String id, {required bool top}) => db.transaction((txn) async {
    final n = (await txn.query('notes', where: 'id = ?', whereArgs: [id])).firstOrNull;
    if (n == null) return;
    final edge = await txn.rawQuery('SELECT ${top ? 'MIN' : 'MAX'}(position) AS p FROM notes WHERE $_group', [
      n['account_id'],
      n['category_id'],
      n['pinned'],
      id,
    ]);
    final p = (edge.first['p'] as num?)?.toDouble();
    if (p == null) return;
    await _positions(txn, {id: top ? p - 1 : p + 1});
  });

  /// A move is not a word: `edited_at` stays as it was.
  Future<void> _positions(DatabaseExecutor ex, Map<String, double> positions) async {
    final now = isoNow();
    for (final MapEntry(key: id, value: position) in positions.entries) {
      await ex.rawUpdate('UPDATE notes SET position = ?, updated_at = $bump WHERE id = ?', [position, now, now, id]);
    }
  }

  // ---------------------------------------------------------------- many at once

  /// Those of [ids] that are in one of [accounts] and not gone for good.
  Future<List<String>> within(List<String> ids, List<String> accounts) async {
    if (accounts.isEmpty) return const [];
    return [
      for (final chunk in _chunks(ids, 400))
        for (final r in await db.rawQuery(
          'SELECT id FROM notes WHERE id IN (${_marks(chunk.length)}) AND account_id IN (${_marks(accounts.length)}) '
          'AND deleted_at IS NULL',
          [...chunk, ...accounts],
        ))
          r['id'] as String,
    ];
  }

  /// The top category of each of [ids].
  Future<Map<String, String>> accountOf(List<String> ids) async => {
    for (final chunk in _chunks(ids))
      for (final r in await db.rawQuery(
        'SELECT id, account_id FROM notes WHERE id IN (${_marks(chunk.length)})',
        chunk,
      ))
        r['id'] as String: r['account_id'] as String,
  };

  /// The [columns] of each of [ids] as they are now, for an Undo that puts back only what was changed.
  Future<List<Map<String, Object?>>> snapshot(List<String> ids, List<String> columns) async => [
    for (final chunk in _chunks(ids))
      ...await db.query(
        'notes',
        columns: ['id', ...columns],
        where: 'id IN (${_marks(chunk.length)}) AND deleted_at IS NULL',
        whereArgs: chunk,
      ),
  ];

  /// The same [values] on every one of [ids], in one transaction.
  Future<void> setMany(List<String> ids, Map<String, Object?> values) async {
    final now = isoNow();
    final cols = values.keys.map((k) => '$k = ?').join(', ');
    await db.transaction((txn) async {
      for (final chunk in _chunks(ids)) {
        await txn.rawUpdate(
          'UPDATE notes SET $cols, updated_at = $bump WHERE id IN (${_marks(chunk.length)}) AND deleted_at IS NULL',
          [...values.values, now, now, ...chunk],
        );
      }
    });
  }

  /// Each row of a [snapshot] back as it was.
  Future<void> putBack(List<Map<String, Object?>> rows) async {
    final now = isoNow();
    await db.transaction((txn) async {
      for (final r in rows) {
        final values = {...r}..remove('id');
        final cols = values.keys.map((k) => '$k = ?').join(', ');
        await txn.rawUpdate('UPDATE notes SET $cols, updated_at = $bump WHERE id = ? AND deleted_at IS NULL', [
          ...values.values,
          now,
          now,
          r['id'],
        ]);
      }
    });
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
        final blocks = await txn.rawQuery(
          '''SELECT b.note_id, b.text, b.marks, $_fileName AS file_name FROM note_blocks b
             WHERE b.note_id IN (${_marks(ids.length)}) AND b.deleted_at IS NULL ORDER BY b.note_id, b.position, b.id''',
          ids,
        );
        for (final b in await LinkRepository.named(txn, blocks)) {
          (lines[b['note_id'] as String] ??= StringBuffer())
            ..write('\n')
            ..write(foldWords(b['text'] as String? ?? '').text)
            // On the line of its block (see _matching).
            ..write(foldWords((b['file_name'] as String? ?? '').replaceAll('\n', ' ')).text);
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
  /// they were edited between, the second not included. A private note is found by its title alone, and by nothing
  /// else that is in it, unless private notes are [open].
  Future<NotePage> search(
    Place scope,
    String query, {
    SearchFilter filter = SearchFilter.none,
    (DateTime, DateTime)? edited,
    int page = 1,
    bool open = false,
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
    if (filter.template || !filter.trashed) need('n.template = ${filter.template ? 1 : 0}');
    if (filter.archived) need('n.archived_at IS NOT NULL');
    if (filter.pinned) need('n.pinned = 1');
    if (filter.color case (final name,)) need('n.color IS ?', [name]);
    if (filter.writtenBy case final who?) need('n.created_by = ?', [who]);
    if (edited case (final from, final to)) need('n.edited_at >= ? AND n.edited_at < ?', [toIso(from), toIso(to)]);
    if (!open && (filter.hasList || filter.file != null)) need('n.private = 0');
    if (filter.hasList) {
      need(
        'EXISTS (SELECT 1 FROM note_blocks b WHERE b.note_id = n.id AND b.deleted_at IS NULL AND b.kind = ?)',
        [BlockKind.check],
      );
    }
    if (filter.file case final file?) {
      need(
        'EXISTS (SELECT 1 FROM note_blocks b WHERE b.note_id = n.id AND b.deleted_at IS NULL AND '
        '${file == FileFilter.any ? 'b.kind IN ($_fileKinds)' : 'b.kind = ?'})',
        [if (file != FileFilter.any) file.kind],
      );
    }
    if (filter.hasReminder) {
      final (sql, own) = reminders.activeOn('n.id');
      need('EXISTS ($sql)', own);
    }
    final words = open ? 's.words' : 'CASE WHEN n.private = 1 THEN s.title ELSE s.words END';
    for (final t in q.want) {
      need('instr($words, ?) > 0', [t.needle]);
    }
    for (final t in q.without) {
      need('instr($words, ?) = 0', [t.needle]);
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
          '''SELECT b.id, b.kind, b.text, b.marks, b.checked, $_fileName AS file_name FROM note_blocks b
             WHERE b.note_id = ? AND b.deleted_at IS NULL ORDER BY b.position, b.id LIMIT 1 OFFSET ?''',
          [r['note_id'], k],
        );
      }
    }
    if (of.isEmpty) return const {};
    final rows = [
      for (final (i, r) in (await batch.commit()).indexed)
        for (final row in (r as List).cast<Map<String, Object?>>()) {...row, 'of': of[i]},
    ];
    final out = <String, List<CardLine>>{};
    for (final row in await LinkRepository.named(db, rows)) {
      (out[row['of']! as String] ??= []).add(_foundLine(row, q));
    }
    return out;
  }

  /// How many notes show directly in each place, by (account, category). Sums over the tree are the caller's.
  Future<Map<(String, String?), int>> counts() => _counts(_shown);

  /// Notes that come back when a category in the trash is restored: all but those gone or in the trash on their own.
  Future<Map<(String, String?), int>> keptCounts() => _counts('n.deleted_at IS NULL AND n.trashed_at IS NULL');

  Future<Map<(String, String?), int>> _counts(String where, [List<Object?>? args]) async => {
    for (final r in await db.rawQuery(
      'SELECT n.account_id, n.category_id, COUNT(*) AS n FROM notes n WHERE $where GROUP BY n.account_id, n.category_id',
      args,
    ))
      (r['account_id'] as String, r['category_id'] as String?): (r['n'] as num).toInt(),
  };

  Future<Note?> note(String id) async {
    final rows = await db.query('notes', where: 'id = ?', whereArgs: [id]);
    return rows.isEmpty ? null : Note.fromRow(rows.first);
  }

  /// In order, each link to a note under that note's title as it is now; [removed] also gives the rows taken out, so a merge knows of them.
  Future<List<Block>> blocks(String noteId, {bool removed = false}) async {
    final rows = await db.query(
      'note_blocks',
      where: removed ? 'note_id = ?' : 'note_id = ? AND deleted_at IS NULL',
      whereArgs: [noteId],
      orderBy: 'position, id',
    );
    return (await LinkRepository.named(db, rows)).map(Block.fromRow).toList();
  }

  /// Writes one save of a note and gives the stamps its rows now carry: (blocks by id, the note's). Before a note
  /// that was there is changed, what it said is kept as a version: at the first change of a [sitting] (the note
  /// was just opened), and then at most every ten minutes for one person. A [reason] other than an edit always
  /// keeps one. [log]: the note is in a shared category, so the Activity page hears of it.
  Future<(Map<String, String>, String)> save(
    DocSave s, {
    bool sitting = false,
    bool log = false,
    String reason = VersionReason.edit,
  }) async {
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
          'edited_by': base.actor.id,
          'created_at': now,
          'updated_at': noteStamp,
        });
        if (log) await activity.log(txn, s.accountId, Verb.made, noteId: s.noteId);
      } else {
        final forced = reason != VersionReason.edit;
        if (forced || sitting || await VersionRepository.due(txn, s.noteId, base.actor.id, DateTime.now())) {
          await VersionRepository.keep(
            txn,
            accountId: s.accountId,
            noteId: s.noteId,
            by: base.actor.id,
            reason: reason,
          );
          if (log) await activity.log(txn, s.accountId, forced ? Verb.putBack : Verb.changed, noteId: s.noteId);
        }
        noteStamp = found.first['updated_at'] as String;
        if (s.title != null || s.words) {
          noteStamp = stampAfter(noteStamp);
          await txn.update(
            'notes',
            {
              'title': ?s.title,
              if (s.words) ...{'edited_at': now, 'edited_by': base.actor.id},
              'updated_at': noteStamp,
            },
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
      for (final b in await LinkRepository.toStore(txn, s.blocks, s.accountId)) {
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
    return db.rawUpdate('UPDATE notes SET $cols, updated_at = $bump WHERE id = ?', [...values.values, now, now, id]);
  }

  Future<void> setPinned(String id, bool pinned) => _set(id, {'pinned': pinned ? 1 : 0});

  Future<void> setColor(String id, String? color) => _set(id, {'color': color});

  Future<void> setCheckedMode(String id, String mode) => _set(id, {'checked_mode': mode});

  Future<void> setPrivate(String id, bool private) async {
    final had = await db.query('notes', columns: ['private_at'], where: 'id = ?', whereArgs: [id]);
    if (had.isEmpty) return;
    await _set(id, {'private': private ? 1 : 0, 'private_at': stampAfter(had.first['private_at'] as String?)});
  }

  /// Whether any note here is private: a backup holds their words as they are.
  Future<bool> anyPrivate() async =>
      _firstInt(await db.rawQuery('SELECT COUNT(*) FROM notes WHERE private = 1 AND deleted_at IS NULL')) > 0;

  Future<void> moveTo(String id, String? categoryId) => _set(id, {'category_id': categoryId});

  Future<void> setTemplate(String id, bool template) => _set(id, {'template': template ? 1 : 0});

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
        // One that moved away and is not through yet keeps its words until it is: they may still go along.
        await clearChildren(txn, "($where) AND id NOT IN (SELECT old_id FROM moves WHERE kind = 'note')", args, now);
        await txn.rawUpdate(
          "UPDATE notes SET title = '', deleted_at = ?, updated_at = $bump WHERE ($where) AND deleted_at IS NULL",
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

  /// All that the notes [where] finds hold goes for good: only empty rows stay, so other devices learn of it.
  static Future<void> clearChildren(DatabaseExecutor ex, String where, List<Object?> args, String now) async {
    await ex.rawUpdate(
      '''UPDATE note_blocks SET text = '', marks = NULL, deleted_at = COALESCE(deleted_at, ?), updated_at = $bump
         WHERE note_id IN (SELECT id FROM notes WHERE $where) AND (deleted_at IS NULL OR text <> '' OR marks IS NOT NULL)''',
      [now, now, now, ...args],
    );
    // Its path stays until the sweep has taken it out of the cloud.
    await ex.rawUpdate(
      '''UPDATE note_files SET name = '', deleted_at = ?, updated_at = $bump
         WHERE note_id IN (SELECT id FROM notes WHERE $where) AND deleted_at IS NULL''',
      [now, now, now, ...args],
    );
    // Other people's own are not on this device; with their note gone they show nowhere.
    await ex.rawUpdate(
      '''UPDATE reminders SET deleted_at = ?, updated_at = $bump
         WHERE note_id IN (SELECT id FROM notes WHERE $where) AND deleted_at IS NULL''',
      [now, now, now, ...args],
    );
    await VersionRepository.purge(ex, where, args, now);
  }
}
