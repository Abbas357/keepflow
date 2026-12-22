import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../models/models.dart';
import 'app_repository.dart';

/// What was done to a note or a sub-category of a shared category. A verb this app does not know reads as changed.
abstract final class Verb {
  static const made = 'made';
  static const changed = 'changed';
  static const moved = 'moved';
  static const archived = 'archived';
  static const unarchived = 'unarchived';
  static const deleted = 'deleted';
  static const restored = 'restored';
  static const purged = 'purged';
  static const putBack = 'put_back';

  /// Moved to another top category, and from one: neither side is told which.
  static const movedOut = 'moved_out';
  static const movedIn = 'moved_in';

  static const _all = {
    made, changed, moved, archived, unarchived, deleted, restored, purged, putBack, movedOut, movedIn, //
  };

  static String known(String? verb) => _all.contains(verb) ? verb! : changed;
}

/// One line of the Activity page: who, what, and the name of what it was done to. Never a note's words.
class ActivityEntry {
  final String id;
  final String verb;
  final DateTime madeAt;
  final String madeBy;

  /// Null for a sub-category.
  final String? noteId;
  final String? categoryId;

  /// The note's title or the sub-category's name as it is now; empty for a note with no title.
  final String name;

  /// Gone for good since: there is nothing to open, and no name.
  final bool gone;

  /// Where a note was moved to: a sub-category's name, or empty for the top category itself.
  final String to;

  const ActivityEntry({
    required this.id,
    required this.verb,
    required this.madeAt,
    required this.madeBy,
    this.noteId,
    this.categoryId,
    this.name = '',
    this.gone = false,
    this.to = '',
  });

  bool get isNote => noteId != null;
}

/// Who did what in a shared category. Every write here is local; the outbox triggers queue it.
class ActivityRepository {
  final AppRepository base;

  ActivityRepository(this.base);

  static const pageSize = 100;

  /// Entries are kept as long as versions are.
  static const kept = Duration(days: 365);

  /// One entry by this person, about a note or about a sub-category.
  Future<void> log(DatabaseExecutor ex, String accountId, String verb, {String? noteId, String? categoryId}) {
    final now = isoNow();
    return ex.insert('activity', {
      'id': AppRepository.newId(),
      'account_id': accountId,
      'note_id': noteId,
      'category_id': categoryId,
      'verb': verb,
      'made_at': now,
      'made_by': base.actor.id,
      'created_at': now,
      'updated_at': now,
    });
  }

  Future<int> count(String accountId) async {
    final rows = await base.db.rawQuery(
      'SELECT COUNT(*) FROM activity WHERE account_id = ? AND deleted_at IS NULL',
      [accountId],
    );
    return (rows.first.values.first as num? ?? 0).toInt();
  }

  /// The latest first, [pageSize] at a time. Names are read now, so one that changed shows as it is.
  Future<List<ActivityEntry>> page(String accountId, {int page = 1}) async => [
    for (final r in await base.db.rawQuery(
      '''SELECT a.*, n.title AS note_title, n.deleted_at AS note_gone, n.id AS note_here,
                c.name AS category_name, c.deleted_at AS category_gone, c.id AS category_here
         FROM activity a LEFT JOIN notes n ON n.id = a.note_id LEFT JOIN categories c ON c.id = a.category_id
         WHERE a.account_id = ? AND a.deleted_at IS NULL
         ORDER BY a.made_at DESC, a.id LIMIT $pageSize OFFSET ?''',
      [accountId, (page - 1) * pageSize],
    ))
      ActivityEntry(
        id: r['id'] as String,
        verb: Verb.known(r['verb'] as String?),
        madeAt: fromIso(r['made_at'] as String),
        madeBy: r['made_by'] as String? ?? '',
        noteId: r['note_id'] as String?,
        categoryId: r['note_id'] == null ? r['category_id'] as String? : null,
        name: ((r['note_id'] != null ? r['note_title'] : r['category_name']) as String? ?? '').trim(),
        to: r['note_id'] != null && r['category_gone'] == null ? (r['category_name'] as String? ?? '').trim() : '',
        gone: r['note_id'] != null
            ? r['note_here'] == null || r['note_gone'] != null
            : r['category_here'] == null || r['category_gone'] != null,
      ),
  ];

  /// Entries older than a year go, in the top categories of [accounts]: those this person may write in.
  Future<void> sweep(List<String> accounts, [DateTime? now]) async {
    if (accounts.isEmpty) return;
    final at = isoNow();
    await base.db.rawUpdate(
      '''UPDATE activity SET deleted_at = ?, updated_at = ?
         WHERE deleted_at IS NULL AND made_at < ? AND account_id IN (${List.filled(accounts.length, '?').join(', ')})''',
      [at, at, toIso((now ?? DateTime.now()).subtract(kept)), ...accounts],
    );
  }
}
