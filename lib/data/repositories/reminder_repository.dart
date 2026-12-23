import '../../state/reminder_times.dart';
import '../../state/transfer/keepflow_file.dart';
import '../../state/zones.dart';
import '../models/models.dart';
import 'app_repository.dart';
import 'link_repository.dart';
import 'note_repository.dart';

/// This person's own reminders and those for everyone. Every write here is local; the outbox triggers queue it.
class ReminderRepository {
  final AppRepository base;

  /// This person's snooze of one for everyone, by its id and time.
  final Snooze? Function(String id, DateTime at)? ownSnooze;

  ReminderRepository(this.base, {this.ownSnooze});

  static const doneShown = 100;

  /// Another person's own never come down, but someone who was signed in here before may have left some.
  static const _mine = '(r.user_id IS NULL OR r.user_id = ?)';

  /// One about a line goes quiet with the line, and is back if the line is.
  static const _lineThere = '''(r.block_id IS NULL OR EXISTS (
    SELECT 1 FROM note_blocks l WHERE l.id = r.block_id AND l.note_id = r.note_id AND l.deleted_at IS NULL))''';

  Reminder _read(Map<String, Object?> r) => Reminder.fromRow(
    r,
    ownSnooze: r['user_id'] == null ? ownSnooze?.call(r['id'] as String, fromIso(r['at'] as String)) : null,
  );

  static Future<void> _zones(List<Map<String, Object?>> rows) =>
      Zones.ready([for (final r in rows) r['zone'] as String?]);

  static int _soonest(Reminder a, Reminder b) {
    final byDue = a.due.compareTo(b.due);
    return byDue != 0 ? byDue : a.id.compareTo(b.id);
  }

  /// A statement for the reminders not done of the note whose id is [noteId] in the statement around it.
  (String, List<Object?>) activeOn(String noteId) => (
    'SELECT 1 FROM reminders r WHERE r.note_id = $noteId AND r.deleted_at IS NULL AND r.done_at IS NULL '
        'AND $_mine AND $_lineThere',
    [base.actor.id],
  );

  /// Those not done of each of [noteIds], the soonest first. A note with none is not in the map.
  Future<Map<String, List<Reminder>>> ofNotes(List<String> noteIds) async {
    if (noteIds.isEmpty) return const {};
    final rows = await base.db.rawQuery(
      '''SELECT r.* FROM reminders r WHERE r.note_id IN (${List.filled(noteIds.length, '?').join(', ')})
           AND r.deleted_at IS NULL AND r.done_at IS NULL AND $_mine AND $_lineThere''',
      [...noteIds, base.actor.id],
    );
    await _zones(rows);
    final out = <String, List<Reminder>>{};
    for (final r in rows) {
      (out[r['note_id'] as String] ??= []).add(_read(r));
    }
    for (final list in out.values) {
      list.sort(_soonest);
    }
    return out;
  }

  /// Every one not done on a note that shows, the soonest first: what rings, and what the Reminders page lists.
  Future<List<ReminderItem>> active() async {
    final all = await _items('r.done_at IS NULL');
    return all..sort((a, b) => _soonest(a.reminder, b.reminder));
  }

  /// Those of one note, its lines' too, the soonest first. [words]: with a private note's lines too.
  Future<List<ReminderItem>> ofNote(String noteId, {bool words = false}) async {
    final all = await _items('r.done_at IS NULL AND r.note_id = ?', more: [noteId], words: words);
    return all..sort((a, b) => _soonest(a.reminder, b.reminder));
  }

  /// The last ones marked done.
  Future<List<ReminderItem>> lastDone() => _items('r.done_at IS NOT NULL ORDER BY r.done_at DESC, r.id LIMIT $doneShown');

  /// A private note comes with its title alone, unless its [words] are asked for.
  Future<List<ReminderItem>> _items(String which, {List<Object?> more = const [], bool words = false}) async {
    final (cte, live, args) = NoteRepository.live();
    final rows = await base.db.rawQuery(
      '''$cte SELECT r.*, n.category_id AS category_id, n.private AS private,
           ${words ? '' : 'CASE WHEN n.private = 0 THEN '}substr(l.text, 1, 300)${words ? '' : ' END'} AS line, l.marks AS line_marks,
           n.title AS note_title, ${LinkRepository.firstLine(words: words)}
         FROM reminders r JOIN notes n ON n.id = r.note_id LEFT JOIN note_blocks l ON l.id = r.block_id
         WHERE $live AND r.deleted_at IS NULL AND $_mine AND $_lineThere AND $which''',
      [...args, base.actor.id, ...more],
    );
    await _zones(rows);
    final firsts = await LinkRepository.firsts(base.db, rows);
    final lines = await LinkRepository.named(base.db, [
      for (final r in rows) {'text': r['line'], 'marks': r['line_marks']},
    ]);
    return [
      for (final (i, r) in rows.indexed)
        () {
          final (account, category) = (r['account_id'] as String, r['category_id'] as String?);
          return ReminderItem(
            _read(r),
            category == null ? Place.top(account) : Place.sub(account, category),
            noteTitle: firsts[i]['first'] as String? ?? r['note_title'] as String? ?? '',
            itemText: lines[i]['text'] as String? ?? '',
            private: r['private'] == 1,
          );
        }(),
    ];
  }

  /// Those of one note as `keepflow.json` has them, done ones too: this person's own and those for everyone.
  Future<List<Map<String, Object?>>> toExport(String noteId) async => [
    for (final r in await base.db.rawQuery(
      'SELECT r.* FROM reminders r WHERE r.note_id = ? AND r.deleted_at IS NULL AND $_mine AND $_lineThere '
      'ORDER BY r.at, r.id',
      [noteId, base.actor.id],
    ))
      {
        for (final c in KeepFlowFile.reminderColumns) c: r[c],
        'line': r['block_id'],
        'everyone': r['user_id'] == null,
      },
  ];

  Future<Reminder?> find(String id) async {
    final rows = await base.db.query('reminders', where: 'id = ? AND deleted_at IS NULL', whereArgs: [id]);
    await _zones(rows);
    return rows.isEmpty ? null : _read(rows.first);
  }

  static Map<String, Object?> _time(ReminderTime t) => {
    'at': toIso(t.at),
    'repeat': t.repeat?.text,
    'until': t.repeat == null ? null : t.until,
    'clock': t.repeat == null ? null : clockText(t.minutes ?? t.at.hour * 60 + t.at.minute),
    'zone': t.repeat == null ? null : t.zone ?? Zones.here,
    'done_at': null,
    'snoozed_until': null,
  };

  Future<void> add({
    required String accountId,
    required String noteId,
    String? blockId,
    required ReminderTime time,
    required bool everyone,
  }) async {
    final now = isoNow();
    await base.db.insert('reminders', {
      'id': AppRepository.newId(),
      'account_id': accountId,
      'note_id': noteId,
      'block_id': blockId,
      'user_id': everyone ? null : base.actor.id,
      ..._time(time),
      'created_by': base.actor.id,
      'created_at': now,
      'updated_at': now,
    });
  }

  /// One for everyone that becomes this person's own is a new one: the others' devices are told only that the old
  /// one is gone, as they may not read the new. One removed meanwhile, on another device, is set anew.
  Future<void> change(Reminder r, ReminderTime time, {required bool everyone}) async {
    final there = await find(r.id) != null;
    if (!there || r.forEveryone && !everyone) {
      if (there) await remove(r.id);
      await add(accountId: r.accountId, noteId: r.noteId, blockId: r.blockId, time: time, everyone: everyone);
      return;
    }
    await _set(r.id, {..._time(time), 'user_id': everyone ? null : r.userId});
  }

  Future<void> remove(String id) => _set(id, {'deleted_at': isoNow()});

  Future<void> snooze(String id, DateTime until) => _set(id, {'snoozed_until': toIso(until)});

  /// To its next time after [when], or ended. Gives the values it had.
  Future<Map<String, Object?>> done(Reminder r, DateTime when) async {
    final next = r.nextAfter(when);
    final before = await base.db.query(
      'reminders',
      columns: ['id', 'at', 'done_at', 'snoozed_until'],
      where: 'id = ?',
      whereArgs: [r.id],
    );
    await _set(r.id, {if (next != null) 'at': toIso(next) else 'done_at': toIso(when), 'snoozed_until': null});
    return before.first;
  }

  Future<void> putBack(Map<String, Object?> row) => _set(row['id'] as String, {...row}..remove('id'));

  Future<void> _set(String id, Map<String, Object?> values) {
    final now = isoNow();
    final cols = values.keys.map((k) => '$k = ?').join(', ');
    return base.db.rawUpdate('UPDATE reminders SET $cols, updated_at = ${NoteRepository.bump} WHERE id = ?', [
      ...values.values,
      now,
      now,
      id,
    ]);
  }
}
