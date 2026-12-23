import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../../state/upload_queue.dart';
import '../models/models.dart';
import 'app_repository.dart';
import 'note_repository.dart';

/// What a card shows of a note's files.
typedef CardFiles = ({NoteFile? cover, int pictures, int attached});

/// A file with its note, for the list of what takes room.
typedef RoomFile = ({NoteFile file, String noteTitle, bool private});

/// The facts about the pictures, videos and files in notes, and this device's queue of uploads. Every write is local;
/// the outbox triggers queue the facts for the cloud. The bytes are never here.
class FileRepository {
  final AppRepository base;

  FileRepository(this.base);

  Database get _db => base.db;

  /// Days a file stays in the cloud after its block was taken out of the note.
  static const keptDays = NoteRepository.trashDays;

  static String _marks(int n) => List.filled(n, '?').join(', ');

  static Iterable<List<String>> _chunks(Iterable<String> all) sync* {
    final list = all.toList();
    for (var i = 0; i < list.length; i += 400) {
      yield list.sublist(i, i + 400 > list.length ? list.length : i + 400);
    }
  }

  /// A file whose block is in its note.
  static const _inNote = '''f.deleted_at IS NULL AND EXISTS (
    SELECT 1 FROM note_blocks b WHERE b.id = f.block_id AND b.note_id = f.note_id AND b.deleted_at IS NULL)''';

  /// [again]: over a row with its id that was left without its note.
  Future<void> add(NoteFile f, {bool again = false}) async {
    final now = isoNow();
    await _db.insert(
      'note_files',
      {...f.toRow(), 'created_at': now, 'updated_at': now},
      conflictAlgorithm: again ? ConflictAlgorithm.replace : null,
    );
  }

  Future<NoteFile?> find(String id) async {
    final rows = await _db.query('note_files', where: 'id = ? AND deleted_at IS NULL', whereArgs: [id]);
    return rows.isEmpty ? null : NoteFile.fromRow(rows.first);
  }

  /// By block, those of removed blocks too: an Undo brings the block back.
  Future<Map<String, NoteFile>> ofNote(String noteId) async => {
    for (final r in await _db.query('note_files', where: 'note_id = ? AND deleted_at IS NULL', whereArgs: [noteId]))
      r['block_id'] as String: NoteFile.fromRow(r),
  };

  /// By note; one with none is not in the map.
  Future<Map<String, CardFiles>> ofNotes(List<String> noteIds) async {
    final out = <String, CardFiles>{};
    for (final chunk in _chunks(noteIds)) {
      final rows = await _db.rawQuery(
        '''SELECT f.* FROM note_files f JOIN note_blocks b ON b.id = f.block_id AND b.note_id = f.note_id
           WHERE f.note_id IN (${_marks(chunk.length)}) AND f.deleted_at IS NULL AND b.deleted_at IS NULL
           ORDER BY f.note_id, b.position, b.id''',
        chunk,
      );
      for (final r in rows) {
        final f = NoteFile.fromRow(r);
        final had = out[f.noteId] ?? (cover: null, pictures: 0, attached: 0);
        out[f.noteId] = f.isPicture
            ? (cover: had.cover ?? f, pictures: had.pictures + 1, attached: had.attached)
            : (cover: had.cover, pictures: had.pictures, attached: had.attached + 1);
      }
    }
    return out;
  }

  Future<void> _set(List<String> ids, Map<String, Object?> values) async {
    final now = isoNow();
    final cols = values.keys.map((k) => '$k = ?').join(', ');
    await _db.transaction((txn) async {
      for (final chunk in _chunks(ids)) {
        await txn.rawUpdate(
          'UPDATE note_files SET $cols, updated_at = ${NoteRepository.bump} WHERE id IN (${_marks(chunk.length)})',
          [...values.values, now, now, ...chunk],
        );
      }
    });
  }

  Future<void> setUploaded(List<String> ids, DateTime? at) => _set(ids, {'uploaded_at': at == null ? null : toIso(at)});

  /// Found out once the video was opened.
  Future<void> setFacts(String id, {required int width, required int height, required int durationMs}) =>
      _set([id], {'width': width, 'height': height, 'duration_ms': durationMs});

  Future<void> remove(String id) => _set([id], {'name': '', 'path': '', 'deleted_at': isoNow()});

  /// In a note and in the cloud, the newest first: what a device may fetch. Not those let go of here.
  Future<List<NoteFile>> fetchable() async => [
    for (final r in await _db.rawQuery(
      '''SELECT f.* FROM note_files f WHERE f.uploaded_at IS NOT NULL AND f.path <> '' AND $_inNote
           AND f.id NOT IN (SELECT file_id FROM files_let_go) ORDER BY f.created_at DESC, f.id''',
    ))
      NoteFile.fromRow(r),
  ];

  /// Ids of the files still to go up, where this person may write: not those the cloud itself is to copy, nor those
  /// of a note that is leaving for another top category.
  Future<List<String>> notUploaded() async => [
    for (final r in await _db.rawQuery('''SELECT f.id FROM note_files f JOIN accounts a ON a.id = f.account_id
         WHERE f.uploaded_at IS NULL AND a.role <> 'viewer' AND $_inNote
           AND f.id NOT IN (SELECT file_id FROM file_copies WHERE path IS NOT NULL)
           AND f.note_id NOT IN (SELECT id FROM notes WHERE deleted_at IS NOT NULL) ORDER BY f.created_at, f.id'''))
      r['id'] as String,
  ];

  /// Every file a note may still show, those of removed blocks too: what this device may keep. And those another is
  /// still to be copied from.
  Future<Set<String>> known() async => {
    for (final r in await _db.query('file_copies', columns: ['from_id'])) r['from_id'] as String,
    for (final r in await _db.query('note_files', columns: ['id'], where: 'deleted_at IS NULL')) r['id'] as String,
  };

  /// Files whose place in the cloud is to be cleared, where this person may write: their note is gone for good, or
  /// their block was taken out [keptDays] ago, or they never got a block at all.
  Future<List<NoteFile>> toSweep(DateTime now) async {
    final old = toIso(now.subtract(const Duration(days: keptDays)));
    return [
      for (final r in await _db.rawQuery(
        '''SELECT f.* FROM note_files f JOIN accounts a ON a.id = f.account_id
           LEFT JOIN note_blocks b ON b.id = f.block_id LEFT JOIN notes n ON n.id = f.note_id
           WHERE a.role <> 'viewer' AND f.id NOT IN (SELECT from_id FROM file_copies)
             AND f.note_id NOT IN (SELECT old_id FROM moves WHERE kind = 'note') AND (f.deleted_at IS NOT NULL AND f.path <> '' OR f.deleted_at IS NULL AND (
             n.deleted_at IS NOT NULL OR b.deleted_at < ? OR b.id IS NULL AND f.created_at < ?))''',
        [old, old],
      ))
        NoteFile.fromRow(r),
    ];
  }

  /// Only the empty row stays, so other devices learn of it.
  Future<void> swept(List<String> ids) =>
      _set(ids, {'name': '', 'path': '', 'uploaded_at': null, 'deleted_at': isoNow()});

  /// The cloud paths of every file in a top category that is this person's own.
  Future<List<String>> owned() async => [
    for (final r in await _db.rawQuery('''SELECT f.path FROM note_files f JOIN accounts a ON a.id = f.account_id
         WHERE a.role = 'owner' AND f.path <> '' '''))
      r['path']! as String,
  ];

  /// Every file that takes room, the biggest first, those of removed blocks too until they are swept.
  Future<List<RoomFile>> room() async => [
    for (final r in await _db.rawQuery(
      '''SELECT f.*, CASE WHEN trim(n.title) <> '' THEN n.title ELSE '' END AS note_title, n.private AS private
         FROM note_files f LEFT JOIN notes n ON n.id = f.note_id
         WHERE f.deleted_at IS NULL AND f.note_id NOT IN (SELECT old_id FROM moves WHERE kind = 'note') ORDER BY f.bytes DESC, f.id''',
    ))
      (file: NoteFile.fromRow(r), noteTitle: r['note_title'] as String? ?? '', private: r['private'] == 1),
  ];

  // ---------------------------------------------------------------- copies

  /// Files whose bytes are still to be copied, each with the one they are copied from, and where that is in the
  /// cloud: not known until the device it was added on has sent it. One whose row is gone comes with none.
  /// [removed]: its line is gone from the note, and only the history may show it.
  Future<List<({String id, NoteFile? file, String fromId, String? path, bool removed})>> copies() async => [
    for (final c in await _db.rawQuery(
      '''SELECT c.file_id, c.from_id, COALESCE(c.path, CASE WHEN s.uploaded_at IS NOT NULL AND s.path <> '' THEN s.path END) AS path,
           EXISTS (SELECT 1 FROM note_files f JOIN note_blocks b ON b.id = f.block_id
                   WHERE f.id = c.file_id AND b.deleted_at IS NOT NULL) AS removed
         FROM file_copies c LEFT JOIN note_files s ON s.id = c.from_id''',
    ))
      (
        id: c['file_id'] as String,
        file: await find(c['file_id'] as String),
        fromId: c['from_id'] as String,
        path: c['path'] as String?,
        removed: c['removed'] == 1,
      ),
  ];

  /// The cloud does not have the one it comes from: this device sends its own copy instead.
  Future<void> copyFromHere(String id) =>
      _db.update('file_copies', {'path': null, 'from_id': id}, where: 'file_id = ?', whereArgs: [id]);

  Future<void> copied(String id) => _db.delete('file_copies', where: 'file_id = ?', whereArgs: [id]);

  // ---------------------------------------------------------------- this device's own

  Future<List<Upload>> uploads() async => [
    for (final r in await _db.query('file_uploads', orderBy: 'seq'))
      Upload(
        r['file_id'] as String,
        tries: r['tries'] as int? ?? 0,
        notBefore: r['not_before'] == null ? null : fromIso(r['not_before'] as String),
        session: r['session'] as String?,
      ),
  ];

  Future<void> keepUpload(Upload u) async {
    final row = {
      'tries': u.tries,
      'not_before': u.notBefore == null ? null : toIso(u.notBefore!),
      'session': u.session,
    };
    final n = await _db.update('file_uploads', row, where: 'file_id = ?', whereArgs: [u.id]);
    if (n == 0) await _db.insert('file_uploads', {'file_id': u.id, ...row});
  }

  Future<void> dropUpload(String id) => _db.delete('file_uploads', where: 'file_id = ?', whereArgs: [id]);

  Future<void> letGo(String id, bool gone) => gone
      ? _db.insert('files_let_go', {'file_id': id}, conflictAlgorithm: ConflictAlgorithm.replace)
      : _db.delete('files_let_go', where: 'file_id = ?', whereArgs: [id]);

  Future<void> forgetDevice() async {
    await _db.delete('file_uploads');
    await _db.delete('files_let_go');
    await _db.delete('file_copies');
  }
}
