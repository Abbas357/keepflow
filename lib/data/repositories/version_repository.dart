import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../../state/versions.dart';
import '../models/models.dart';
import 'app_repository.dart';
import 'link_repository.dart';

/// A version as History lists it: everything but its words.
typedef VersionHead = ({String id, DateTime madeAt, String madeBy, String reason});

/// What notes said before they were changed. Every write here is local; the outbox triggers queue it.
class VersionRepository {
  final AppRepository base;

  VersionRepository(this.base);

  Database get _db => base.db;

  /// Android reads no row over about 1 MB, and a version holds a whole note: its lines are read in pieces.
  static const _piece = 200000;
  static const _head = 'id, account_id, note_id, made_at, made_by, reason, title, created_at, updated_at, deleted_at';

  static String _marks(int n) => List.filled(n, '?').join(', ');

  /// The rows of [ids] whole, however long their lines are: what sync and a backup read.
  static Future<List<Map<String, Object?>>> rows(DatabaseExecutor ex, [List<String>? ids]) async {
    final found = await ex.rawQuery(
      'SELECT $_head, length(content) AS size FROM note_versions${ids == null ? '' : ' WHERE id IN (${_marks(ids.length)})'}',
      ids,
    );
    final out = <Map<String, Object?>>[];
    for (final r in found) {
      final content = StringBuffer();
      for (var from = 0; from < (r['size'] as int? ?? 0); from += _piece) {
        final part = await ex.rawQuery(
          'SELECT substr(content, ?, $_piece) AS part FROM note_versions WHERE id = ?',
          [from + 1, r['id']],
        );
        if (part.isNotEmpty) content.write(part.first['part']);
      }
      out.add({...r, 'content': content.toString()}..remove('size'));
    }
    return out;
  }

  /// The versions of a note that are kept, the newest first.
  Future<List<VersionHead>> ofNote(String noteId) async => [
    for (final r in await _db.rawQuery(
      '''SELECT id, made_at, made_by, reason FROM note_versions
         WHERE note_id = ? AND deleted_at IS NULL ORDER BY made_at DESC, id''',
      [noteId],
    ))
      (
        id: r['id'] as String,
        madeAt: fromIso(r['made_at'] as String),
        madeBy: r['made_by'] as String? ?? '',
        reason: VersionReason.known(r['reason'] as String?),
      ),
  ];

  Future<NoteVersion?> find(String id) async {
    final found = await rows(_db, [id]);
    if (found.isEmpty || found.first['deleted_at'] != null) return null;
    final v = NoteVersion.fromRow(found.first);
    return v.withLines(await LinkRepository.inVersion(_db, v.lines));
  }

  /// The note as the database has it now, as the lines of a version.
  static Future<(String, List<VersionLine>)> read(DatabaseExecutor ex, String noteId) async {
    final note = await ex.query('notes', columns: ['title'], where: 'id = ?', whereArgs: [noteId]);
    final files = {
      for (final f in await ex.query(
        'note_files',
        columns: ['id', 'block_id'],
        where: 'note_id = ? AND deleted_at IS NULL',
        whereArgs: [noteId],
      ))
        f['block_id'] as String: f['id'] as String,
    };
    final blocks = await ex.query(
      'note_blocks',
      where: 'note_id = ? AND deleted_at IS NULL',
      whereArgs: [noteId],
      orderBy: 'position, id',
    );
    return (
      note.isEmpty ? '' : note.first['title'] as String? ?? '',
      [
        for (final b in blocks.map(Block.fromRow)) VersionLine.of(b, file: BlockKind.attached(b.kind) ? files[b.id] : null),
      ],
    );
  }

  /// Whether a change [by] this person to the note now is far enough from their last kept version of it. A note
  /// they began a moment ago counts as one: its first words are not a version of their own.
  static Future<bool> due(DatabaseExecutor ex, String noteId, String by, DateTime now) async {
    final last = await ex.rawQuery(
      '''SELECT MAX(at) AS at FROM (
           SELECT MAX(made_at) AS at FROM note_versions WHERE note_id = ? AND made_by = ? AND reason = ?
           UNION ALL SELECT created_at FROM notes WHERE id = ? AND created_by = ?)''',
      [noteId, by, VersionReason.edit, noteId, by],
    );
    final at = last.first['at'] as String?;
    return at == null || now.difference(DateTime.parse(at)) >= Keeping.apart;
  }

  /// Keeps the note as the database has it now, with the changes of [swap] made to that copy only, and thins the
  /// versions of the note. Gives the new version's id.
  static Future<String> keep(
    DatabaseExecutor ex, {
    required String accountId,
    required String noteId,
    required String by,
    String reason = VersionReason.edit,
    DateTime? at,
    String? title,
    Map<String, VersionLine?> swap = const {},
  }) async {
    final (had, lines) = await read(ex, noteId);
    final shown = [
      for (final l in lines)
        if (swap.containsKey(l.id)) ?swap[l.id]?.withFile(l.file) else l,
      // A line taken out on this device, whose other words lost: at the end, so they are there to read.
      for (final e in swap.entries)
        if (e.value != null && !lines.any((l) => l.id == e.key)) e.value!,
    ];
    final now = toIso(at ?? DateTime.now());
    final id = AppRepository.newId();
    await ex.insert('note_versions', {
      'id': id,
      'account_id': accountId,
      'note_id': noteId,
      'made_at': now,
      'made_by': by,
      'reason': reason,
      'title': title ?? had,
      'content': VersionLine.encode(shown),
      'created_at': now,
      'updated_at': now,
    });
    await _thin(ex, 'note_id = ?', [noteId], at ?? DateTime.now());
    return id;
  }

  /// Gone for good: only the empty rows stay, so other devices learn of it.
  static Future<void> _blank(DatabaseExecutor ex, List<String> ids) async {
    final now = isoNow();
    for (var i = 0; i < ids.length; i += 400) {
      final chunk = ids.sublist(i, i + 400 > ids.length ? ids.length : i + 400);
      await ex.rawUpdate(
        "UPDATE note_versions SET title = '', content = '', deleted_at = ?, updated_at = ? "
        'WHERE id IN (${_marks(chunk.length)}) AND deleted_at IS NULL',
        [now, now, ...chunk],
      );
    }
  }

  static Future<void> _thin(DatabaseExecutor ex, String where, List<Object?> args, DateTime now) async {
    final byNote = <String, List<(String, DateTime, bool)>>{};
    for (final r in await ex.rawQuery(
      'SELECT id, note_id, made_at, reason FROM note_versions WHERE deleted_at IS NULL AND $where',
      args,
    )) {
      (byNote[r['note_id'] as String] ??= []).add((
        r['id'] as String,
        DateTime.parse(r['made_at'] as String),
        r['reason'] == VersionReason.conflict,
      ));
    }
    await _blank(ex, [for (final versions in byNote.values) ...Keeping.thin(versions, now)]);
  }

  /// Thins every note's versions as they age, in the top categories of [accounts]: those this person may write in.
  Future<void> thinAll(List<String> accounts, [DateTime? now]) async {
    if (accounts.isEmpty) return;
    final at = now ?? DateTime.now();
    await _db.transaction(
      (txn) => _thin(
        txn,
        '''account_id IN (${_marks(accounts.length)}) AND note_id IN (
             SELECT note_id FROM note_versions WHERE deleted_at IS NULL AND made_at < ?)''',
        [...accounts, toIso(at.subtract(Keeping.all))],
        at,
      ),
    );
  }

  /// A note gone for good takes its versions with it: those of the notes that [where] finds.
  static Future<void> purge(DatabaseExecutor ex, String where, List<Object?> args, String now) => ex.rawUpdate(
    '''UPDATE note_versions SET title = '', content = '', deleted_at = ?, updated_at = ?
       WHERE note_id IN (SELECT id FROM notes WHERE $where) AND deleted_at IS NULL''',
    [now, now, ...args],
  );
}
