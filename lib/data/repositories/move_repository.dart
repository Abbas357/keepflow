import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../../state/positions.dart';
import '../../state/versions.dart';
import '../db/app_database.dart';
import '../models/models.dart';
import 'activity_repository.dart';
import 'app_repository.dart';
import 'link_repository.dart';
import 'note_repository.dart';
import 'version_repository.dart';

typedef _Row = Map<String, Object?>;

/// One row a move wrote anew: the row it was, the row it is, and the stamp each had when it was written.
class _Pair {
  final int seq;
  final String batch;
  final String act;
  final String oldId;
  final String newId;
  final String from;
  final String to;
  final String stamp;
  final String newStamp;
  final String movedAt;

  _Pair(_Row r)
    : seq = r['seq'] as int,
      batch = r['batch'] as String,
      act = r['act'] as String,
      oldId = r['old_id'] as String,
      newId = r['new_id'] as String,
      from = r['from_account'] as String,
      to = r['to_account'] as String,
      stamp = r['stamp'] as String,
      newStamp = r['new_stamp'] as String,
      movedAt = r['moved_at'] as String;
}

/// What a move did, for its Undo and for what this device keeps by the ids of rows.
class Moved {
  final String act;

  /// Old id to new id.
  final Map<String, String> notes;
  final Map<String, String> categories;
  final Map<String, String> reminders;

  const Moved(this.act, {this.notes = const {}, this.categories = const {}, this.reminders = const {}});
}

/// What stays on this device until its move is finished.
class HeldRows {
  /// Both notes of each, the old and the new.
  final Set<String> _notes;

  /// New notes whose lines, files, history and reminders wait too.
  final Set<String> _inside;

  /// Sub-categories they leave; then those with the ones they made.
  final Set<String> _categories;
  final Set<String> _places;

  /// Sub-categories they made, which wait with all that was put in them since.
  final Set<String> _made;

  const HeldRows(this._notes, this._inside, this._categories, this._places, this._made);

  bool has(String table, Map<String, Object?> row) => switch (table) {
    'notes' => _notes.contains(row['id']) || _made.contains(row['category_id']),
    'categories' => _categories.contains(row['id']) || _made.contains(row['id']) || _made.contains(row['parent_id']),
    'activity' => _notes.contains(row['note_id']) || _places.contains(row['category_id']),
    'note_blocks' || 'note_files' || 'note_versions' || 'reminders' => _inside.contains(row['note_id']),
    _ => false,
  };

}

/// Moves that could not be finished.
class TakenBack {
  /// Back where they were.
  int notes = 0;
  int categories = 0;

  /// In both places: the first is closed to this person now.
  int copies = 0;

  /// The id each note and reminder had, to the one it has again.
  final ids = <String, String>{};
  final reminders = <String, String>{};

  bool get isEmpty => notes + categories + copies == 0;
}

/// Moving to another top category, and copying to any. Access is per top category, so nothing changes its own: a
/// move writes the note there as new rows and marks the old one gone, in one transaction on this device. The cloud
/// hears of the two together, in one statement (`CloudSync._settle`), once what the new note holds is there: until
/// then the old rows keep their words and the pair waits in `moves`, so a note is never in both places nor in
/// neither, for anyone.
class MoveRepository {
  final AppRepository base;

  MoveRepository(this.base);

  Database get _db => base.db;
  String get _me => base.actor.id;

  /// How long a move can be taken back before the cloud may hear of it.
  static const undoFor = Duration(seconds: 8);

  final _released = <String>{};

  /// Moves the cloud is being told of now: too late to take back.
  final _settling = <String>{};

  static String _marks(int n) => List.filled(n, '?').join(', ');

  static Iterable<List<T>> _chunks<T>(List<T> all, [int size = 400]) sync* {
    for (var i = 0; i < all.length; i += size) {
      yield all.sublist(i, i + size > all.length ? all.length : i + size);
    }
  }

  static bool _after(Object? a, Object? b) => DateTime.parse(a! as String).isAfter(DateTime.parse(b! as String));

  // ---------------------------------------------------------------- moving and copying

  /// Moves [ids] into [to], a place of another top category, before the notes that are there. Notes that were in it
  /// already stay as they are.
  Future<Moved> moveNotes(List<String> ids, Place to, {bool Function(String account)? logs}) =>
      _db.transaction((txn) async {
        final act = AppRepository.newId();
        final rows = await _notes(txn, ids, 'account_id <> ?', [to.accountId]);
        final reminders = <String, String>{};
        final notes = <String, String>{};
        final top = await _above(txn, to, rows.length);
        for (final (i, r) in rows.indexed) {
          notes[r['id']! as String] = await _moveNote(txn, act, r, to, top + i, reminders);
        }
        await _link(txn, act, notes.keys.toList());
        await LinkRepository.follow(txn, notes, inside: notes.values, unheard: true);
        for (final r in rows) {
          await _tell(txn, r['account_id']! as String, to.accountId!, logs, note: (r['id']! as String, notes[r['id']]!));
        }
        return Moved(act, notes: notes, reminders: reminders);
      });

  /// Moves the sub-category [id] of [from] into [to], a place of another top category, last there, with every
  /// sub-category and note under it, those in the trash too.
  Future<Moved> moveCategory(String id, String from, Place to, {bool Function(String account)? logs}) =>
      _db.transaction((txn) async {
        final act = AppRepository.newId();
        final all = {
          for (final r in await txn.query('categories', where: 'account_id = ? AND deleted_at IS NULL', whereArgs: [from]))
            r['id']! as String: r,
        };
        if (!all.containsKey(id)) return Moved(act);
        final order = [id];
        final seen = {id};
        for (var i = 0; i < order.length; i++) {
          order.addAll([
            for (final r in all.values)
              if (r['parent_id'] == order[i] && seen.add(r['id']! as String)) r['id']! as String,
          ]);
        }
        final last = await txn.rawQuery(
          'SELECT MAX(position) AS p FROM categories WHERE account_id = ? AND parent_id IS ? AND deleted_at IS NULL',
          [to.accountId, to.categoryId],
        );
        final now = isoNow();
        final ids = {for (final c in order) c: AppRepository.newId()};
        for (final c in order) {
          final r = all[c]!;
          await txn.insert('categories', {
            ...r,
            'id': ids[c],
            'account_id': to.accountId,
            'parent_id': c == id ? to.categoryId : ids[r['parent_id']],
            if (c == id) ...{
              'position': Positions.between((last.first['p'] as num?)?.toDouble(), null),
              'trashed_at': null,
            },
            'updated_at': now,
          });
          await _pair(txn, act, 'category', c, ids[c]!, from, to.accountId!, r['updated_at']! as String, now);
        }
        final reminders = <String, String>{};
        final notes = <String, String>{};
        for (final chunk in _chunks(order)) {
          for (final r in await txn.query(
            'notes',
            where: 'category_id IN (${_marks(chunk.length)}) AND deleted_at IS NULL',
            whereArgs: chunk,
          )) {
            final place = Place.sub(to.accountId!, ids[r['category_id']]!);
            notes[r['id']! as String] = await _moveNote(txn, act, r, place, null, reminders);
          }
          await txn.update(
            'categories',
            {'deleted_at': now, 'updated_at': now},
            where: 'id IN (${_marks(chunk.length)})',
            whereArgs: chunk,
          );
        }
        await _link(txn, act, [...order, ...notes.keys]);
        await LinkRepository.follow(txn, notes, inside: notes.values, unheard: true);
        await _tell(txn, from, to.accountId!, logs, category: (id, ids[id]!));
        return Moved(act, notes: notes, categories: ids, reminders: reminders);
      });

  /// Copies [ids] into [to], before the notes that are there: this person's own new notes, with no reminder and no
  /// history. Gives the new ids. [asNew]: notes to write in, made from templates, with nothing ticked.
  Future<List<String>> copyNotes(List<String> ids, Place to, {bool Function(String account)? logs, bool asNew = false}) =>
      _db.transaction((txn) async {
        final rows = await _notes(txn, ids, 'deleted_at IS NULL', const []);
        final top = await _above(txn, to, rows.length);
        final out = <String>[];
        for (final (i, r) in rows.indexed) {
          final id = AppRepository.newId();
          final now = isoNow();
          await txn.insert('notes', {
            ...r,
            'id': id,
            'account_id': to.accountId,
            'category_id': to.categoryId,
            'position': top + i,
            'pinned': 0,
            if (asNew) 'template': 0,
            'archived_at': null,
            'trashed_at': null,
            'created_by': _me,
            'edited_by': _me,
            'created_at': now,
            'edited_at': now,
            'updated_at': now,
          });
          await _children(txn, r['id']! as String, id, to.accountId!);
          if (asNew) await txn.update('note_blocks', {'checked': 0}, where: 'note_id = ? AND checked = 1', whereArgs: [id]);
          if (logs?.call(to.accountId!) ?? false) {
            await ActivityRepository(base).log(txn, to.accountId!, Verb.made, noteId: id);
          }
          out.add(id);
        }
        await LinkRepository.follow(txn, const {}, inside: out);
        return out;
      });

  /// [ids] that [where] lets through, in the order they show in.
  Future<List<_Row>> _notes(DatabaseExecutor ex, List<String> ids, String where, List<Object?> args) async {
    final rows = [
      for (final chunk in _chunks(ids))
        ...await ex.query(
          'notes',
          where: 'id IN (${_marks(chunk.length)}) AND deleted_at IS NULL AND $where',
          whereArgs: [...chunk, ...args],
        ),
    ];
    return rows..sort((a, b) {
      final by = (a['position']! as num).compareTo(b['position']! as num);
      return by != 0 ? by : (a['id']! as String).compareTo(b['id']! as String);
    });
  }

  /// The position of the first of [n] notes put before those of [to].
  Future<double> _above(DatabaseExecutor ex, Place to, int n) async {
    final rows = await ex.rawQuery(
      'SELECT MIN(position) AS p FROM notes WHERE account_id = ? AND category_id IS ? AND deleted_at IS NULL',
      [to.accountId, to.categoryId],
    );
    return ((rows.first['p'] as num?)?.toDouble() ?? n + 1.0) - n;
  }

  Future<String> _moveNote(
    Transaction txn,
    String act,
    _Row r,
    Place to,
    double? position,
    Map<String, String> reminders,
  ) async {
    final oldId = r['id']! as String;
    final id = AppRepository.newId();
    final now = stampAfter(r['updated_at']! as String);
    await txn.insert('notes', {
      ...r,
      'id': id,
      'account_id': to.accountId,
      'category_id': to.categoryId,
      'position': position ?? r['position'],
      // The cloud takes this person's word for no one else.
      'edited_by': r['edited_by'] == _me ? _me : '',
      'updated_at': now,
    });
    final from = r['account_id']! as String;
    await _pair(txn, act, 'note', oldId, id, from, to.accountId!, r['updated_at']! as String, now, note: oldId);
    reminders.addAll(await _children(txn, oldId, id, to.accountId!, act: act, from: from));
    await txn.rawInsert(
      'INSERT OR REPLACE INTO note_seen (note_id, seen_at) SELECT ?, seen_at FROM note_seen WHERE note_id = ?',
      [id, oldId],
    );
    // Its words stay until the cloud has the new note: only the row says it is gone.
    await txn.update('notes', {'deleted_at': now, 'updated_at': now}, where: 'id = ?', whereArgs: [oldId]);
    return id;
  }

  static Future<void> _pair(
    DatabaseExecutor ex,
    String act,
    String kind,
    String oldId,
    String newId,
    String from,
    String to,
    String stamp,
    String newStamp, {
    String? note,
    String? batch,
    String? movedAt,
  }) => ex.insert('moves', {
    'batch': batch ?? act,
    'act': act,
    'kind': kind,
    'old_id': oldId,
    'new_id': newId,
    'note_id': note,
    'from_account': from,
    'to_account': to,
    'stamp': stamp,
    'new_stamp': newStamp,
    'moved_at': movedAt ?? isoNow(),
  });

  /// A move of what an unfinished one brought is finished with it, or taken back with it.
  static Future<void> _link(Transaction txn, String act, List<String> ids) async {
    for (final chunk in _chunks(ids)) {
      await txn.rawUpdate(
        '''UPDATE moves SET batch = ? WHERE batch IN (
             SELECT batch FROM moves WHERE kind IN ('note', 'category') AND new_id IN (${_marks(chunk.length)}))''',
        [act, ...chunk],
      );
    }
  }

  Future<void> _tell(
    DatabaseExecutor ex,
    String from,
    String to,
    bool Function(String account)? logs, {
    (String, String)? note,
    (String, String)? category,
  }) async {
    final activity = ActivityRepository(base);
    if (logs?.call(from) ?? false) {
      await activity.log(ex, from, Verb.movedOut, noteId: note?.$1, categoryId: category?.$1);
    }
    if (logs?.call(to) ?? false) {
      await activity.log(ex, to, Verb.movedIn, noteId: note?.$2, categoryId: category?.$2);
    }
  }

  // ---------------------------------------------------------------- what a note holds

  static const _whole = {
    'line': ('note_blocks', ['kind', 'text', 'marks', 'checked', 'indent', 'position', 'deleted_at']),
    'reminder': ('reminders', ['at', 'repeat', 'until', 'clock', 'zone', 'done_at', 'snoozed_until', 'deleted_at']),
  };

  /// Writes what note [src] holds into note [dst] of [account]: its lines, its files, this person's own reminders
  /// and its history. Run again, it writes only what [src] got since, and gives what it changed to the later of the
  /// two; the words that lose are kept in the history of [dst]. With no [act] it is a plain copy. [back]: [src] is
  /// the note a move wrote. Gives the reminders written, old id to new.
  Future<Map<String, String>> _children(
    Transaction txn,
    String src,
    String dst,
    String account, {
    String? act,
    String? from,
    bool back = false,
  }) async {
    final keeps = act != null;
    final pairs = <String, Map<String, _Pair>>{};
    if (keeps) {
      for (final r in await txn.query('moves', where: 'note_id = ? AND act = ?', whereArgs: [back ? dst : src, act])) {
        final p = _Pair(r);
        (pairs[r['kind']! as String] ??= {})[back ? p.newId : p.oldId] = p;
      }
    }
    String? partner(String kind, Object? id) {
      final p = pairs[kind]?[id];
      return p == null ? null : (back ? p.oldId : p.newId);
    }

    final fresh = <String, Map<String, String>>{};
    Future<String> write(String kind, String table, _Row r, _Row values) async {
      final id = AppRepository.newId();
      final own = r['id']! as String;
      await txn.insert(table, {...r, 'id': id, 'account_id': account, 'note_id': dst, ...values});
      (fresh[kind] ??= {})[own] = id;
      if (keeps) {
        final stamp = r['updated_at']! as String;
        await _pair(
          txn,
          act,
          kind,
          back ? id : own,
          back ? own : id,
          back ? account : from!,
          back ? from! : account,
          stamp,
          stamp,
          note: back ? dst : src,
          batch: pairs['note']?.values.firstOrNull?.batch,
          // What comes along later does not give the move new seconds to be taken back in.
          movedAt: pairs['note']?.values.firstOrNull?.movedAt,
        );
      }
      return id;
    }

    String? now(String kind, Object? id) => partner(kind, id) ?? fresh[kind]?[id];

    final lost = <String, VersionLine?>{};

    /// The later change of the two shows.
    Future<void> take(String kind, _Row r, _Pair p) async {
      if (!_after(r['updated_at'], p.stamp)) return;
      final (table, columns) = _whole[kind]!;
      final id = back ? p.oldId : p.newId;
      final here = (await txn.query(table, where: 'id = ?', whereArgs: [id])).firstOrNull;
      if (here == null) return;
      final both = _after(here['updated_at'], p.stamp);
      final mine = both && !_after(r['updated_at'], here['updated_at']);
      if (both && kind == 'line' && r['text'] != here['text']) {
        final loser = mine ? r : here;
        if (loser['deleted_at'] == null && loser['text'] != '') {
          lost[id] = VersionLine.of(Block.fromRow({...loser, 'id': id}));
        }
      }
      if (!mine) {
        await txn.update(table, {for (final c in columns) c: r[c], 'updated_at': r['updated_at']}, where: 'id = ?', whereArgs: [id]);
      }
      await txn.update('moves', {'stamp': r['updated_at']}, where: 'seq = ?', whereArgs: [p.seq]);
    }

    final files = await txn.query('note_files', where: 'note_id = ? AND deleted_at IS NULL', whereArgs: [src]);
    final withFile = {for (final f in files) f['block_id']};
    for (final r in await txn.query('note_blocks', where: 'note_id = ?', whereArgs: [src])) {
      final p = pairs['line']?[r['id']];
      if (p != null) {
        await take('line', r, p);
      } else if (r['deleted_at'] == null || keeps && withFile.contains(r['id'])) {
        // A line taken out goes only while its picture is kept for the history.
        await write('line', 'note_blocks', r, {if (!keeps) ...{'created_at': isoNow(), 'updated_at': isoNow()}});
      }
    }

    for (final f in files) {
      final line = now('line', f['block_id']);
      if (line == null || partner('file', f['id']) != null) continue;
      final id = await write('file', 'note_files', f, {
        'block_id': line,
        'path': '',
        'uploaded_at': null,
        if (!keeps) 'created_at': isoNow(),
        'updated_at': keeps ? f['updated_at'] : isoNow(),
      });
      final waits = (await txn.query('file_copies', where: 'file_id = ?', whereArgs: [f['id']])).firstOrNull;
      final up = f['uploaded_at'] != null && f['path'] != '';
      await txn.update('note_files', {'path': '$account/$dst/$id'}, where: 'id = ?', whereArgs: [id]);
      await txn.insert('file_copies', {
        'file_id': id,
        // One that is itself still to be copied: from where that one comes.
        'from_id': up || waits == null ? f['id'] : waits['from_id'],
        'path': up ? f['path'] : waits?['path'],
      });
    }

    if (keeps) {
      for (final r in await txn.query('reminders', where: 'note_id = ? AND user_id = ?', whereArgs: [src, _me])) {
        final p = pairs['reminder']?[r['id']];
        final line = now('line', r['block_id']);
        if (p != null) {
          await take('reminder', r, p);
        } else if (r['deleted_at'] == null && (r['block_id'] == null || line != null)) {
          await write('reminder', 'reminders', r, {'block_id': line});
        }
      }
      await _versions(txn, src, dst, account, now, write, (id) => partner('version', id) != null);
    }

    if (lost.isNotEmpty) await _keepLost(txn, dst, account, swap: lost);
    return fresh['reminder'] ?? const {};
  }

  /// The history goes along, its lines and files under the ids they have now: putting one back finds them.
  Future<void> _versions(
    Transaction txn,
    String src,
    String dst,
    String account,
    String? Function(String kind, Object? id) now,
    Future<String> Function(String kind, String table, _Row r, _Row values) write,
    bool Function(Object? id) there,
  ) async {
    final ids = [
      for (final r in await txn.query(
        'note_versions',
        columns: ['id'],
        where: 'note_id = ? AND deleted_at IS NULL',
        whereArgs: [src],
      ))
        if (!there(r['id'])) r['id']! as String,
    ];
    // Lines that are in the history only: one id for each, the same in every version.
    final gone = <String, String>{};
    // A version holds a whole note: a few at a time.
    for (final chunk in _chunks(ids, 10)) {
      for (final v in await VersionRepository.rows(txn, chunk)) {
        await write('version', 'note_versions', v, {
          'made_by': v['made_by'] == _me ? _me : '',
          'content': VersionLine.encode([
            // Titles of notes that others may not have stay behind: a link shows what it can when it is read.
            for (final l in VersionLine.decode(v['content'] as String? ?? ''))
              l.withText(LinkRepository.stored(l.text, l.marks, account, const {})).moved(
                l.id == null ? null : now('line', l.id) ?? (gone[l.id!] ??= AppRepository.newId()),
                l.file == null ? null : now('file', l.file),
              ),
          ]),
        });
      }
    }
  }

  Future<void> _keepLost(
    Transaction txn,
    String note,
    String account, {
    String? title,
    Map<String, VersionLine?> swap = const {},
  }) => VersionRepository.keep(
    txn,
    accountId: account,
    noteId: note,
    by: '',
    reason: VersionReason.conflict,
    title: title,
    swap: swap,
  );

  // ---------------------------------------------------------------- until the cloud has it

  /// Rows that wait for their move, whatever the outbox says.
  Future<HeldRows> held() async {
    final notes = <String>{};
    final inside = <String>{};
    final categories = <String>{};
    final places = <String>{};
    final made = <String>{};
    for (final r in await _db.query(
      'moves',
      columns: ['batch', 'kind', 'old_id', 'new_id'],
      where: "kind IN ('note', 'category')",
    )) {
      final (old, now) = (r['old_id']! as String, r['new_id']! as String);
      if (r['kind'] == 'note') {
        notes.addAll([old, now]);
        if (!_released.contains(r['batch'])) inside.add(now);
      } else {
        categories.add(old);
        places.addAll([old, now]);
        if (!_released.contains(r['batch'])) made.add(now);
      }
    }
    return HeldRows(notes, inside, categories, places, made);
  }

  /// Notes and lines that are elsewhere until their move is finished: old id to the one that shows, with the top
  /// category it is in, and the stamp the old one had.
  Future<Map<String, ({String id, String account, String stamp})>> standIns() async {
    final to = <String, ({String id, String account, String stamp})>{};
    for (final r in await _db.query('moves', where: "kind IN ('note', 'line')", orderBy: 'seq DESC')) {
      final p = _Pair(r);
      final on = to[p.newId];
      to[p.oldId] = (id: on?.id ?? p.newId, account: on?.account ?? p.to, stamp: p.stamp);
    }
    return to;
  }

  /// All is ready but for what the new notes of [batch] hold: that may go up now, and not before, so that a move
  /// that is refused leaves no words where it was going.
  void release(String batch) => _released.add(batch);

  /// Notes whose files are not all copied yet: their move is not finished.
  Future<Set<String>> moving() async => {
    for (final r in await _db.rawQuery(
      '''SELECT m.new_id FROM moves m WHERE m.kind = 'note' AND EXISTS (
           SELECT 1 FROM moves f JOIN file_copies c ON c.file_id = f.new_id WHERE f.batch = m.batch AND f.kind = 'file')''',
    ))
      r['new_id']! as String,
  };

  /// Moves that may be finished: their files are copied, and there is no taking them back any more unless [now].
  Future<List<String>> ready({bool now = false}) async => [
    for (final r in await _db.rawQuery(
      '''SELECT m.batch FROM moves m GROUP BY m.batch HAVING MAX(m.moved_at) <= ? AND NOT EXISTS (
           SELECT 1 FROM moves f JOIN file_copies c ON c.file_id = f.new_id WHERE f.batch = m.batch AND f.kind = 'file')''',
      [now ? '9999' : toIso(DateTime.now().subtract(undoFor))],
    ))
      if (!_settling.contains(r['batch'])) r['batch']! as String,
  ];

  /// Whether one was made that can still be taken back.
  Future<bool> fresh() async => (await _db.query(
    'moves',
    columns: ['seq'],
    where: 'moved_at > ?',
    whereArgs: [toIso(DateTime.now().subtract(undoFor))],
    limit: 1,
  )).isNotEmpty;

  static Future<List<_Pair>> _pairs(DatabaseExecutor ex, String kind, String batch) async => [
    for (final r in await ex.query('moves', where: 'batch = ? AND kind = ?', whereArgs: [batch, kind], orderBy: 'seq'))
      _Pair(r),
  ];

  /// The ids of the notes [batch] leaves, and of those it wrote.
  Future<(List<String>, List<String>)> notesOf(String batch) async {
    final pairs = await _pairs(_db, 'note', batch);
    return ([for (final p in pairs) p.oldId], [for (final p in pairs) p.newId]);
  }

  void settling(String batch, bool on) => on ? _settling.add(batch) : _settling.remove(batch);

  /// The notes and sub-categories that moves to or from [shut] are leaving, or the move [only].
  Future<Map<String, List<String>>> leaving({Set<String> shut = const {}, String? only}) async {
    final ids = <String, List<String>>{'notes': [], 'categories': []};
    final batches = {
      for (final r in await _db.query('moves', columns: ['batch', 'from_account', 'to_account'], distinct: true))
        if (r['batch'] == only || shut.contains(r['from_account']) || shut.contains(r['to_account'])) r['batch']! as String,
    };
    for (final batch in batches) {
      ids['notes']!.addAll([for (final p in await _pairs(_db, 'note', batch)) p.oldId]);
      ids['categories']!.addAll([for (final p in await _pairs(_db, 'category', batch)) p.oldId]);
    }
    return ids;
  }

  /// The sub-categories [batch] made.
  Future<List<String>> placesOf(String batch) async => [for (final p in await _pairs(_db, 'category', batch)) p.newId];

  /// Before the cloud is told: what others changed in the old notes since the move goes along. [theirs]: the old
  /// notes' rows as the cloud has them. True when something was written, which must go up first.
  Future<bool> carry(String batch, Map<String, Map<String, Object?>> theirs) => _db.transaction((txn) async {
    final changes = await _count(txn);
    for (final p in await _pairs(txn, 'note', batch)) {
      final cloud = theirs[p.oldId];
      // Gone for good there meanwhile: its lines are empty now, and the ones that moved are not to be.
      if (cloud?['deleted_at'] != null) continue;
      await _children(txn, p.oldId, p.newId, p.to, act: p.act, from: p.from);
      final old = cloud ?? (await txn.query('notes', where: 'id = ?', whereArgs: [p.oldId])).first;
      // The row here was stamped as it was marked gone.
      final was = cloud == null && _after(p.newStamp, p.stamp) ? p.newStamp : p.stamp;
      await _row(txn, old, p.newId, p.to, p, was);
    }
    final notes = {for (final p in await _pairs(txn, 'note', batch)) p.oldId: p.newId};
    await LinkRepository.follow(txn, notes, inside: notes.values);
    // What others put in the sub-categories meanwhile stays with them.
    final left = [for (final p in await _pairs(txn, 'category', batch)) p.oldId];
    final now = isoNow();
    for (final chunk in _chunks(left)) {
      final marks = _marks(chunk.length);
      await txn.rawUpdate(
        'UPDATE notes SET category_id = NULL, updated_at = ${NoteRepository.bump} '
        'WHERE category_id IN ($marks) AND deleted_at IS NULL',
        [now, now, ...chunk],
      );
      await txn.rawUpdate(
        'UPDATE categories SET parent_id = NULL, updated_at = ? WHERE parent_id IN ($marks) AND deleted_at IS NULL',
        [now, ...chunk],
      );
    }
    return await _count(txn) != changes;
  });

  static Future<int> _count(DatabaseExecutor ex) async =>
      ((await ex.rawQuery('SELECT total_changes()')).first.values.first as num).toInt();

  static const _rowColumns = ['title', 'color', 'pinned', 'checked_mode', 'template', 'archived_at', 'trashed_at'];

  /// What was changed about note row [src] since the move, on row [id].
  Future<void> _row(Transaction txn, _Row src, String id, String account, _Pair p, String was) async {
    final here = (await txn.query('notes', where: 'id = ?', whereArgs: [id])).first;
    final private = laterPrivate(src, here);
    if (private.isNotEmpty && private['private_at'] != here['private_at']) {
      await txn.update('notes', {
        ...private,
        'updated_at': stampAfter(here['updated_at']! as String),
      }, where: 'id = ?', whereArgs: [id]);
    }
    if (!_after(src['updated_at'], was)) return;
    final both = _after(here['updated_at'], p.newStamp);
    final mine = both && !_after(src['updated_at'], here['updated_at']);
    if (both && src['title'] != here['title']) {
      final loser = (mine ? src : here)['title']! as String;
      if (loser.isNotEmpty) await _keepLost(txn, id, account, title: loser);
    }
    final later = _after(src['edited_at'], here['edited_at']);
    if (!mine || later) {
      await txn.update(
        'notes',
        {
          if (!mine)
            for (final c in _rowColumns)
              if (src.containsKey(c)) c: src[c],
          if (later) ...{'edited_at': src['edited_at'], 'edited_by': src['edited_by'] == _me ? _me : ''},
          'updated_at': stampAfter(here['updated_at']! as String),
        },
        where: 'id = ?',
        whereArgs: [id],
      );
    }
    await txn.update('moves', {'stamp': src['updated_at']}, where: 'seq = ?', whereArgs: [p.seq]);
  }

  /// The move is done: the old notes lose their words and what they held, as notes gone for good do.
  Future<void> finish(String batch) => _db.transaction((txn) async {
    final now = isoNow();
    final notes = [for (final p in await _pairs(txn, 'note', batch)) p.oldId];
    for (final chunk in _chunks(notes)) {
      await clearLeft(txn, 'id IN (${_marks(chunk.length)})', chunk);
    }
    final categories = [for (final p in await _pairs(txn, 'category', batch)) p.oldId];
    for (final chunk in _chunks(categories)) {
      await txn.rawUpdate(
        "UPDATE categories SET name = '', updated_at = ? WHERE id IN (${_marks(chunk.length)})",
        [now, ...chunk],
      );
    }
    await txn.delete('moves', where: 'batch = ?', whereArgs: [batch]);
  });

  /// The words of notes that are gone, and all they held: those that [where] finds.
  static Future<void> clearLeft(Transaction txn, String where, List<Object?> args) async {
    await NoteRepository.clearChildren(txn, where, args, isoNow());
    await AppDatabase.quietly(
      txn,
      () => txn.rawUpdate("UPDATE notes SET title = '' WHERE $where AND title <> ''", args),
    );
  }

  /// On a device that never signed in there is no cloud to wait for.
  Future<void> finishHere() async {
    for (final batch in await ready()) {
      await finish(batch);
    }
  }

  // ---------------------------------------------------------------- taking one back

  /// Undo of the move [act]: false when it has gone too far for that.
  Future<bool> undo(String act) async {
    final found = await _db.query('moves', columns: ['batch'], where: 'act = ?', whereArgs: [act], limit: 1);
    if (found.isEmpty || _settling.contains(found.first['batch'])) return false;
    return _db.transaction((txn) async {
      // Moved on since: only the later move can be taken back.
      final on = await txn.rawQuery(
        '''SELECT 1 FROM moves a JOIN moves b ON b.old_id = a.new_id AND b.kind = a.kind
           WHERE a.act = ? AND a.kind IN ('note', 'category') LIMIT 1''',
        [act],
      );
      if (on.isNotEmpty) return false;
      await _back(txn, act, hard: false);
      return true;
    });
  }

  /// What was said of a move in Activity goes too, while nobody else has heard it.
  static Future<void> _untell(Transaction txn, String act) => AppDatabase.quietly(txn, () async {
    const its = 'SELECT old_id FROM moves WHERE act = ?1 UNION SELECT new_id FROM moves WHERE act = ?1';
    await txn.rawDelete(
      '''DELETE FROM activity WHERE verb IN ('${Verb.movedOut}', '${Verb.movedIn}')
           AND (note_id IN ($its) OR category_id IN ($its))
           AND id IN (SELECT row_id FROM sync_outbox WHERE tbl = 'activity')''',
      [act],
    );
    await txn.rawDelete(
      "DELETE FROM sync_outbox WHERE tbl = 'activity' AND row_id NOT IN (SELECT id FROM activity)",
    );
  });

  /// Takes back every move that cannot be finished: this person may no longer write where it was going, or [only] is
  /// the one the cloud refused. The notes are where they were, with what was changed in them since. One whose old
  /// place is closed to this person stays as a copy. [shut]: top categories they may not write in now, or do not
  /// see any more.
  /// [theirs]: the old notes and sub-categories as the cloud has them now ([leaving]).
  Future<TakenBack> takeBack({
    Set<String> shut = const {},
    String? only,
    Map<String, Map<String, Object?>> theirs = const {},
  }) async {
    final done = TakenBack();
    final batches = <String, (Set<String>, Set<String>)>{};
    for (final r in await _db.query('moves', columns: ['batch', 'from_account', 'to_account'], distinct: true)) {
      final (from, to) = batches[r['batch']! as String] ??= ({}, {});
      from.add(r['from_account']! as String);
      to.add(r['to_account']! as String);
    }
    for (final MapEntry(key: batch, value: (from, to)) in batches.entries) {
      final hard = to.any(shut.contains);
      if (hard || batch == only) {
        await _db.transaction((txn) async {
          final acts = [
            for (final r in await txn.rawQuery(
              'SELECT act FROM moves WHERE batch = ? GROUP BY act ORDER BY MIN(seq) DESC',
              [batch],
            ))
              r['act']! as String,
          ];
          final (notes, categories) = await _firsts(txn, batch);
          done.notes += notes;
          done.categories += categories;
          for (final (kind, ids) in [('note', done.ids), ('reminder', done.reminders)]) {
            for (final p in await _pairs(txn, kind, batch)) {
              ids[p.newId] = p.oldId;
            }
          }
          for (final act in acts) {
            await _back(txn, act, hard: hard, theirs: theirs);
          }
        });
      } else if (from.any(shut.contains)) {
        await _db.transaction((txn) async {
          final (notes, categories) = await _firsts(txn, batch);
          done.copies += notes + categories;
          await _leaveBoth(txn, batch, theirs);
        });
      }
    }
    return done;
  }

  /// How many notes and sub-categories [batch] took from where they were: one moved twice counts once.
  static Future<(int, int)> _firsts(Transaction txn, String batch) async {
    Future<int> of(String kind) async {
      final pairs = await _pairs(txn, kind, batch);
      final made = {for (final p in pairs) p.newId};
      return pairs.where((p) => !made.contains(p.oldId)).length;
    }

    return (await of('note'), await of('category'));
  }

  /// The old rows as they were, with what the new ones got since; the new ones go. [hard]: the cloud must not hear of
  /// the new ones, for it would refuse them.
  Future<void> _back(
    Transaction txn,
    String act, {
    required bool hard,
    Map<String, Map<String, Object?>> theirs = const {},
  }) async {
    Future<List<_Pair>> pairs(String kind) async => [
      for (final r in await txn.query('moves', where: 'act = ? AND kind = ?', whereArgs: [act, kind], orderBy: 'seq'))
        _Pair(r),
    ];
    await _untell(txn, act);
    final notes = await pairs('note');
    final categories = await pairs('category');
    for (final p in categories) {
      final here = (await txn.query('categories', where: 'id = ?', whereArgs: [p.newId])).firstOrNull;
      await txn.update(
        'categories',
        {
          ..._newer(theirs[p.oldId], p.stamp),
          if (here != null && _after(here['updated_at'], p.newStamp))
            for (final c in ['name', 'icon', 'color']) c: here[c],
          'deleted_at': null,
          'updated_at': isoNow(),
        },
        where: 'id = ?',
        whereArgs: [p.oldId],
      );
    }
    for (final p in notes) {
      await _children(txn, p.newId, p.oldId, p.from, act: act, from: p.to, back: true);
      final now = (await txn.query('notes', where: 'id = ?', whereArgs: [p.newId])).firstOrNull;
      final had = (await txn.query('notes', where: 'id = ?', whereArgs: [p.oldId])).first;
      final cloud = _newer(theirs[p.oldId], p.stamp);
      // Changed in both: the later shows.
      final changed =
          now != null &&
          _after(now['updated_at'], p.newStamp) &&
          (cloud.isEmpty || _after(now['updated_at'], cloud['updated_at']));
      await txn.update(
        'notes',
        {
          ...cloud,
          if (changed) ...{
            for (final c in [..._rowColumns, 'edited_at', 'edited_by']) c: now[c],
          },
          ...laterPrivate(now ?? const {}, {...had, ...cloud}),
          'deleted_at': null,
          'updated_at': stampAfter(
            cloud.isNotEmpty && _after(cloud['updated_at'], had['updated_at'])
                ? cloud['updated_at']! as String
                : had['updated_at']! as String,
          ),
        },
        where: 'id = ?',
        whereArgs: [p.oldId],
      );
    }
    // Its own sub-category may have moved away since.
    for (final chunk in _chunks([for (final p in notes) p.oldId])) {
      await txn.rawUpdate(
        'UPDATE notes SET category_id = NULL WHERE id IN (${_marks(chunk.length)}) '
        'AND category_id IN (SELECT id FROM categories WHERE deleted_at IS NOT NULL)',
        chunk,
      );
    }
    final gone = [for (final p in notes) p.newId];
    // Deepest first, so one that holds only those that go is empty when its turn comes.
    final places = [for (final p in categories.reversed) p.newId];
    if (hard) {
      await _forget(txn, gone);
    } else {
      final now = isoNow();
      for (final chunk in _chunks(gone)) {
        final where = 'id IN (${_marks(chunk.length)})';
        await NoteRepository.clearChildren(txn, where, chunk, now);
        await txn.rawUpdate(
          "UPDATE notes SET title = '', deleted_at = ?, updated_at = ${NoteRepository.bump} WHERE $where",
          [now, now, now, ...chunk],
        );
      }
    }
    for (final id in places) {
      // One that got something else since stays, with it.
      final kept = await txn.rawQuery(
        '''SELECT 1 FROM notes WHERE category_id = ? AND deleted_at IS NULL
           UNION ALL SELECT 1 FROM categories WHERE parent_id = ? AND deleted_at IS NULL LIMIT 1''',
        [id, id],
      );
      if (kept.isNotEmpty) continue;
      if (hard) {
        await AppDatabase.quietly(txn, () async {
          await txn.delete('sync_outbox', where: "tbl = 'categories' AND row_id = ?", whereArgs: [id]);
          await txn.delete('categories', where: 'id = ?', whereArgs: [id]);
        });
        continue;
      }
      final now = isoNow();
      await txn.update('categories', {'name': '', 'deleted_at': now, 'updated_at': now}, where: 'id = ?', whereArgs: [id]);
    }
    await LinkRepository.follow(txn, {for (final p in notes) p.newId: p.oldId}, inside: [for (final p in notes) p.oldId]);
    await txn.delete('moves', where: 'act = ?', whereArgs: [act]);
  }

  /// What the cloud has of a row that waited in its move, if it was changed there since [stamp]: it did not come
  /// down meanwhile.
  static _Row _newer(_Row? cloud, String stamp) =>
      cloud == null || !_after(cloud['updated_at'], stamp) ? const {} : ({...cloud}..remove('id'));

  /// Notes the cloud never had go from this device as if they had not been, with all they held.
  static Future<void> _forget(Transaction txn, List<String> notes) => AppDatabase.quietly(txn, () async {
    for (final chunk in _chunks(notes)) {
      final marks = _marks(chunk.length);
      for (final t in ['note_blocks', 'note_files', 'note_versions', 'reminders']) {
        await txn.rawDelete(
          'DELETE FROM sync_outbox WHERE tbl = ? AND row_id IN (SELECT id FROM $t WHERE note_id IN ($marks))',
          [t, ...chunk],
        );
        await txn.delete(t, where: 'note_id IN ($marks)', whereArgs: chunk);
      }
      await txn.delete('sync_outbox', where: "tbl = 'notes' AND row_id IN ($marks)", whereArgs: chunk);
      await txn.delete('notes', where: 'id IN ($marks)', whereArgs: chunk);
    }
  });

  /// The old notes stay where they are, for the cloud has them still: this person may not take them out.
  Future<void> _leaveBoth(Transaction txn, String batch, Map<String, Map<String, Object?>> theirs) => AppDatabase.quietly(txn, () async {
    for (final (kind, table) in [('note', 'notes'), ('category', 'categories')]) {
      final pairs = await _pairs(txn, kind, batch);
      // Moved twice: the place between the two never had it.
      final made = {for (final p in pairs) p.newId};
      final between = [for (final p in pairs) if (made.contains(p.oldId)) p.oldId];
      if (kind == 'note') await _forget(txn, between);
      for (final p in pairs) {
        if (made.contains(p.oldId)) continue;
        await txn.update(
          table,
          {'deleted_at': null, 'updated_at': p.stamp, ..._newer(theirs[p.oldId], p.stamp)},
          where: 'id = ? AND deleted_at IS NOT NULL',
          whereArgs: [p.oldId],
        );
        await txn.delete('sync_outbox', where: 'tbl = ? AND row_id = ?', whereArgs: [table, p.oldId]);
      }
    }
    await txn.delete('moves', where: 'batch = ?', whereArgs: [batch]);
  });

  // ---------------------------------------------------------------- questions before one

  /// Files in [notes], or in the notes in and under [categories], that the cloud does not have yet: a move cannot be
  /// finished without those that are on another device only.
  Future<List<String>> filesNotSent({List<String> notes = const [], List<String> categories = const []}) async => [
    for (final (column, ids) in [('id', notes), ('category_id', categories)])
      for (final chunk in _chunks(ids))
        for (final r in await _db.rawQuery(
          '''SELECT f.id FROM note_files f JOIN notes n ON n.id = f.note_id JOIN note_blocks b ON b.id = f.block_id
             WHERE n.$column IN (${_marks(chunk.length)}) AND n.deleted_at IS NULL AND b.deleted_at IS NULL
               AND f.deleted_at IS NULL AND f.uploaded_at IS NULL AND f.id NOT IN (SELECT file_id FROM file_copies)''',
          chunk,
        ))
          r['id']! as String,
  ];

  /// How many reminders for everyone would not go along with [notes], or with the notes in and under [categories].
  Future<int> remindersLeft({List<String> notes = const [], List<String> categories = const []}) async {
    var n = 0;
    for (final (column, ids) in [('id', notes), ('category_id', categories)]) {
      for (final chunk in _chunks(ids)) {
        final rows = await _db.rawQuery(
          '''SELECT COUNT(*) FROM reminders r JOIN notes n ON n.id = r.note_id
             WHERE n.$column IN (${_marks(chunk.length)}) AND n.deleted_at IS NULL
               AND r.user_id IS NULL AND r.deleted_at IS NULL AND r.done_at IS NULL''',
          chunk,
        );
        n += (rows.first.values.first as num).toInt();
      }
    }
    return n;
  }
}
