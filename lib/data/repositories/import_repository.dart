import '../../state/transfer/incoming.dart';
import '../../state/transfer/keepflow_file.dart';
import '../models/models.dart';
import 'activity_repository.dart';
import 'app_repository.dart';
import 'link_repository.dart';

/// A note ready to be written: where it goes, and the ids it and its lines get.
typedef ReadyNote = ({String id, Place place, IncomingNote note, List<String> lineIds, List<IncomingLine> lines});

/// Notes from a file on their way into the database. It only ever adds: nothing here changes a note that is there.
class ImportRepository {
  final AppRepository base;
  final ActivityRepository activity;

  ImportRepository(this.base, this.activity);

  static String _marks(int n) => List.filled(n, '?').join(', ');

  static Iterable<List<String>> _chunks(Iterable<String> all) sync* {
    final list = all.toList();
    for (var i = 0; i < list.length; i += 400) {
      yield list.sublist(i, i + 400 > list.length ? list.length : i + 400);
    }
  }

  /// Which of [ids] have a row in [table], and whether it is one deleted for good.
  Future<Map<String, bool>> gone(String table, Iterable<String> ids) async {
    final out = <String, bool>{};
    for (final chunk in _chunks(ids)) {
      for (final r in await base.db.rawQuery(
        'SELECT id, deleted_at FROM $table WHERE id IN (${_marks(chunk.length)})',
        chunk,
      )) {
        out[r['id']! as String] = r['deleted_at'] != null;
      }
    }
    return out;
  }

  /// Every top category this device has, those in the trash too.
  Future<List<String>> accounts() async => [
    for (final r in await base.db.query('accounts', columns: ['id'], where: 'deleted_at IS NULL')) r['id']! as String,
  ];

  /// Whether [accountId] holds nothing at all, not even something in the trash.
  Future<bool> isEmpty(String accountId) async {
    for (final t in ['notes', 'categories']) {
      final r = await base.db.query(
        t,
        columns: ['id'],
        where: 'account_id = ? AND deleted_at IS NULL',
        whereArgs: [accountId],
        limit: 1,
      );
      if (r.isNotEmpty) return false;
    }
    return true;
  }

  /// Once every note is written: the links between them say the titles they may.
  Future<void> settleLinks(Iterable<String> notes) =>
      base.db.transaction((txn) => LinkRepository.follow(txn, const {}, inside: notes));

  /// Writes [notes] whole or not at all, after the notes that are in their places. One that came meanwhile, by sync,
  /// is left as it is. [log]: the top categories whose Activity page hears of it.
  Future<int> add(List<ReadyNote> notes, {Set<String> log = const {}}) => base.db.transaction((txn) async {
    final by = base.actor.id;
    final now = isoNow();
    final ends = <Place, double>{};
    final there = <String>{};
    for (final (table, ids) in [
      ('notes', [for (final n in notes) n.id]),
      ('note_blocks', [for (final n in notes) ...n.lineIds]),
    ]) {
      for (final chunk in _chunks(ids)) {
        for (final r in await txn.query(table, columns: ['id'], where: 'id IN (${_marks(chunk.length)})', whereArgs: chunk)) {
          there.add(r['id']! as String);
        }
      }
    }
    final batch = txn.batch();
    var added = 0;
    for (final (:id, :place, note: n, :lineIds, :lines) in notes) {
      if (there.contains(id)) continue;
      added++;
      var last = ends[place];
      if (last == null) {
        final r = await txn.rawQuery(
          'SELECT MAX(position) AS last FROM notes WHERE account_id = ? AND category_id IS ? AND deleted_at IS NULL',
          [place.accountId, place.categoryId],
        );
        last = (r.first['last'] as num?)?.toDouble() ?? 0;
      }
      ends[place] = last + 1;
      final created = n.createdAt == null ? now : toIso(n.createdAt!);
      batch.insert('notes', {
        'id': id,
        'account_id': place.accountId,
        'category_id': place.categoryId,
        'title': n.title,
        'color': n.color,
        'pinned': n.pinned ? 1 : 0,
        'position': last + 1,
        'edited_at': n.editedAt == null ? created : toIso(n.editedAt!),
        'archived_at': n.archivedAt == null ? null : toIso(n.archivedAt!),
        // From today: it stays in the trash as long as any other.
        'trashed_at': n.trashed ? now : null,
        'checked_mode': n.checkedMode,
        if (n.private) ...{'private': 1, 'private_at': now},
        if (n.template) 'template': 1,
        'created_by': by,
        'edited_by': by,
        'created_at': created,
        'updated_at': now,
      });
      final keys = <String, String>{};
      final words = await LinkRepository.toStore(txn, [
        for (final l in lines) {'text': l.text, 'marks': l.marks},
      ], place.accountId!);
      for (final (i, l) in lines.indexed) {
        // A line's own id is taken only by a file someone wrote by hand.
        final lineId = there.contains(lineIds[i]) ? AppRepository.newId() : lineIds[i];
        if (l.key.isNotEmpty) keys[l.key] = lineId;
        batch.insert('note_blocks', {
          'id': lineId,
          'account_id': place.accountId,
          'note_id': id,
          'kind': l.kind,
          'text': words[i]['text'],
          'marks': words[i]['marks'],
          'checked': l.checked ? 1 : 0,
          'indent': l.indent,
          'position': i + 1.0,
          'created_at': created,
          'updated_at': now,
        });
      }
      for (final r in n.reminders) {
        final line = r['line'];
        if (line != null && !keys.containsKey(line)) continue;
        batch.insert('reminders', {
          'id': AppRepository.newId(),
          'account_id': place.accountId,
          'note_id': id,
          'block_id': keys[line],
          'user_id': r['everyone'] == true ? null : by,
          for (final c in KeepFlowFile.reminderColumns) c: r[c],
          'created_by': by,
          'created_at': now,
          'updated_at': now,
        });
      }
      if (log.contains(place.accountId)) await activity.log(txn, place.accountId!, Verb.made, noteId: id);
    }
    await batch.commit(noResult: true);
    return added;
  });
}
