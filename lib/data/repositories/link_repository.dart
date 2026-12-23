import 'package:flutter/widgets.dart' show StringCharacters;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../../core/utils/fold.dart';
import '../../state/marked_text.dart';
import '../../state/note_doc.dart';
import '../../state/versions.dart';
import '../db/app_database.dart';
import '../models/models.dart';
import 'app_repository.dart';
import 'note_repository.dart';

typedef Line = Map<String, Object?>;

/// What a link shows: the note's title as it is now, and its [LinkState] when it is not simply there to open.
typedef LinkTarget = ({String title, String? state, String account});

/// A note a link can point to, or one that holds a link.
typedef LinkedNote = ({String id, String title, Place place, bool private});

/// Links between notes. A line stores the other note's id and the words the link had when the line was last written.
/// What shows is worked out each time a line is read, so a rename changes no line anywhere.
class LinkRepository {
  final AppRepository base;

  LinkRepository(this.base);

  static const closedWords = 'A note you cannot open';
  static const goneWords = 'A deleted note';
  static const untitled = 'Untitled note';
  static const privateNote = 'Private note';

  /// Letters of a title a link shows.
  static const _most = 200;

  static String _marks(int n) => List.filled(n, '?').join(', ');

  static Iterable<List<String>> _chunks(Iterable<String> all) sync* {
    final list = all.toList();
    for (var i = 0; i < list.length; i += 400) {
      yield list.sublist(i, i + 400 > list.length ? list.length : i + 400);
    }
  }

  static bool holds(Object? marks) => marks is String && marks.contains('"kind":"note"');

  static Iterable<String> idsIn(Object? text, Object? marks) =>
      holds(marks) ? MarkedText.parse(text as String? ?? '', marks! as String).noteLinks.map((m) => m.url!) : const [];

  static String _short(String words) {
    final line = words.replaceAll(RegExp(r'\s+'), ' ').trim();
    return line.characters.length <= _most ? line : '${line.characters.take(_most).toString().trimRight()}…';
  }

  /// The columns `first` and `first_marks`: the first words of a note `n` with no title, for [firsts]. A private note
  /// does not tell them, unless its [words] are asked for.
  static String firstLine({bool words = false}) {
    String of(String what) =>
        '''CASE WHEN trim(n.title) = ''${words ? '' : ' AND n.private = 0'} THEN (
    SELECT $what FROM note_blocks b
    WHERE b.note_id = n.id AND b.deleted_at IS NULL AND trim(b.text) <> '' ORDER BY b.position, b.id LIMIT 1) END''';
    return "${of('substr(b.text, 1, 1000)')} AS first, ${of('b.marks')} AS first_marks";
  }

  /// [rows] with the links in their `first` as they show now. Not [deep]: a link in the first line of a note that a
  /// link shows by its first line keeps the words it was stored with, or two such notes would name each other for ever.
  static Future<List<Line>> firsts(DatabaseExecutor ex, List<Line> rows, {bool deep = true}) async {
    if (!rows.any((r) => holds(r['first_marks']))) return rows;
    final shown = await named(ex, [for (final r in rows) {'text': r['first'], 'marks': r['first_marks']}], deep: deep);
    return [for (final (i, r) in rows.indexed) {...r, 'first': shown[i]['text']}];
  }

  static String _title(Line r) {
    final title = _short(r['title'] as String? ?? '');
    if (title.isNotEmpty) return title;
    if (r['private'] == 1) return privateNote;
    final first = _short(r['first'] as String? ?? '');
    return first.isEmpty ? untitled : first;
  }

  static LinkedNote _linked(Line r) => (
    id: r['id']! as String,
    title: _title(r),
    place: r['category_id'] == null
        ? Place.top(r['account_id']! as String)
        : Place.sub(r['account_id']! as String, r['category_id']! as String),
    private: r['private'] == 1,
  );

  /// What a link to each of [ids] shows now. One gone for good has no title any more: the words of the link stay.
  static Future<Map<String, LinkTarget>> targets(DatabaseExecutor ex, Set<String> ids, {bool deep = true}) async {
    if (ids.isEmpty) return const {};
    final (cte, live, args) = NoteRepository.live();
    final out = <String, LinkTarget>{for (final id in ids) id: (title: closedWords, state: LinkState.closed, account: '')};
    for (final chunk in _chunks(ids)) {
      final rows = await ex.rawQuery(
        '''$cte SELECT n.id, n.account_id, n.title, n.private, n.deleted_at, ($live) AS live, ${firstLine()}
           FROM notes n WHERE n.id IN (${_marks(chunk.length)})''',
        [...args, ...chunk],
      );
      for (final r in deep ? await firsts(ex, rows, deep: false) : rows) {
        final gone = r['deleted_at'] != null;
        out[r['id']! as String] = (
          title: gone ? '' : _title(r),
          state: gone
              ? LinkState.gone
              : r['live'] == 1
              ? null
              : LinkState.trashed,
          account: r['account_id']! as String,
        );
      }
    }
    return out;
  }

  /// For the lines of an open note, which links to [ids].
  Future<MarkedText Function(MarkedText)> reader(Set<String> ids) async {
    final to = await targets(base.db, ids);
    return (m) => _shown(m, to);
  }

  static MarkedText _shown(MarkedText m, Map<String, LinkTarget> targets) {
    final named = m.named((id) {
      final t = targets[id];
      if (t == null) return null;
      if (t.state != LinkState.gone) return (t.title, t.state);
      final at = m.noteLinks.firstWhere((x) => x.url == id);
      final had = m.text.substring(m.utf16(at.start), m.utf16(at.end));
      return (had == closedWords || had.trim().isEmpty ? goneWords : had, t.state);
    });
    // A line has no room for more than it may hold.
    return named.text.length <= NoteDoc.maxChars ? named : m;
  }

  /// [rows] of lines, each with `text` and `marks`, as they show now.
  static Future<List<Line>> named(DatabaseExecutor ex, List<Line> rows, {bool deep = true}) async {
    final ids = {for (final r in rows) ...idsIn(r['text'], r['marks'])};
    if (ids.isEmpty) return rows;
    final to = await targets(ex, ids, deep: deep);
    return [
      for (final r in rows)
        if (!holds(r['marks']))
          r
        else
          () {
            final m = _shown(MarkedText.parse(r['text'] as String? ?? '', r['marks']! as String), to);
            return {...r, 'text': m.text, 'marks': m.json};
          }(),
    ];
  }

  /// A line with its links to [ids] changed, old id to new.
  static MarkedText renamed(MarkedText m, Map<String, String> ids) => MarkedText(m.text, [
    for (final x in m.marks) x.kind == MarkKind.note ? Mark(x.kind, x.start, x.end, ids[x.url] ?? x.url) : x,
  ]);

  static const _moved = 'moved:';

  /// Where each of [ids] is now, of those whose note this device saw move to another top category.
  static Future<Map<String, String>> _since(DatabaseExecutor ex, Set<String> ids) async {
    final out = <String, String>{};
    for (final id in ids) {
      var at = id;
      while (true) {
        final r = await ex.query('sync_meta', columns: ['value'], where: 'key = ?', whereArgs: ['$_moved$at']);
        if (r.isEmpty || r.first['value'] == id) break;
        at = r.first['value']! as String;
      }
      if (at != id) out[id] = at;
    }
    return out;
  }

  /// A version's lines as they show now. A version is never written again, so it still has the id a note had before
  /// it moved.
  static Future<List<VersionLine>> inVersion(DatabaseExecutor ex, List<VersionLine> lines) async {
    if (!lines.any((l) => holds(l.marks))) return lines;
    final ids = await _since(ex, {for (final l in lines) ...idsIn(l.text, l.marks)});
    final shown = await named(ex, [
      for (final l in lines)
        {'text': l.text, 'marks': holds(l.marks) ? renamed(MarkedText.parse(l.text, l.marks), ids).json : l.marks},
    ]);
    return [
      for (final (i, l) in lines.indexed)
        holds(l.marks) ? l.withText((shown[i]['text']! as String, shown[i]['marks'] as String?)) : l,
    ];
  }

  /// The words of a line as they are stored in a note of [account]: a title goes to nobody who may not have the note
  /// it is of, so a link out of the top category holds none.
  static (String, String?) stored(String text, String? marks, String account, Map<String, LinkTarget> targets) {
    if (!holds(marks)) return (text, marks);
    final m = MarkedText.parse(text, marks);
    final kept = m.named((id) {
      final t = targets[id];
      final at = m.noteLinks.firstWhere((x) => x.url == id);
      final had = m.text.substring(m.utf16(at.start), m.utf16(at.end));
      if (t == null || t.state == LinkState.closed || t.account != account) return (closedWords, null);
      return (t.state == LinkState.gone ? had : t.title, null);
    });
    return kept.text.length <= NoteDoc.maxChars ? (kept.text, kept.json) : (text, m.json);
  }

  /// Lines on their way into notes of [account]: see [stored].
  static Future<List<Line>> toStore(DatabaseExecutor ex, List<Line> rows, String account) async {
    final ids = {for (final r in rows) ...idsIn(r['text'], r['marks'])};
    if (ids.isEmpty) return rows;
    final to = await targets(ex, ids);
    return [
      for (final r in rows)
        () {
          if (!holds(r['marks'])) return r;
          final (text, marks) = stored(r['text'] as String? ?? '', r['marks'] as String?, account, to);
          return {...r, 'text': text, 'marks': marks};
        }(),
    ];
  }

  /// Notes that got new ids ([ids], old to new): the links to them follow, in every line this person may write.
  /// [inside]: notes that came into another top category than before, whose lines are looked over in any case; with
  /// [unheard] nobody else has those yet, and they keep their stamps.
  static Future<void> follow(
    DatabaseExecutor ex,
    Map<String, String> ids, {
    Iterable<String> inside = const [],
    bool unheard = false,
  }) async {
    for (final MapEntry(key: old, value: id) in ids.entries) {
      // Moved back: the way there is no way any more.
      await ex.delete('sync_meta', where: 'key = ? AND value = ?', whereArgs: ['$_moved$id', old]);
      // Once only: a move that is being finished looks whether anything was still written (MoveRepository.carry).
      await ex.insert('sync_meta', {'key': '$_moved$old', 'value': id}, conflictAlgorithm: ConflictAlgorithm.ignore);
    }
    final among = inside.toSet();
    final found = <(Line, MarkedText)>[];
    // A note a move left keeps its lines as they were: Undo brings them back.
    for (final r in await ex.rawQuery(
      '''SELECT b.id, b.note_id, b.account_id, b.text, b.marks, a.role FROM note_blocks b
         JOIN notes n ON n.id = b.note_id JOIN accounts a ON a.id = b.account_id
         WHERE ${AppDatabase.linking('b.')} AND n.deleted_at IS NULL''',
    )) {
      final m = MarkedText.parse(r['text']! as String, r['marks']! as String);
      final moved = r['role'] != AccountRole.viewer.name && m.noteLinks.any((x) => ids.containsKey(x.url));
      if (!moved && !among.contains(r['note_id'])) continue;
      found.add((r, moved ? renamed(m, ids) : m));
    }
    if (found.isEmpty) return;
    final to = await targets(ex, {for (final (_, m) in found) for (final x in m.noteLinks) x.url!});
    final now = isoNow();
    for (final (r, m) in found) {
      final (text, marks) = stored(m.text, m.json, r['account_id']! as String, to);
      if (text == r['text'] && marks == r['marks']) continue;
      final quiet = unheard && among.contains(r['note_id']);
      await ex.rawUpdate(
        'UPDATE note_blocks SET text = ?, marks = ?${quiet ? '' : ', updated_at = ${NoteRepository.bump}'} WHERE id = ?',
        [text, marks, if (!quiet) ...[now, now], r['id']],
      );
    }
  }

  /// The notes that link to [id], the last edited first: those that show on some screen, and templates.
  Future<List<LinkedNote>> to(String id) async {
    final (cte, live, args) = NoteRepository.live();
    final rows = await base.db.rawQuery(
      '''$cte SELECT n.id, n.account_id, n.category_id, n.title, n.private, ${firstLine()} FROM notes n
         WHERE $live AND n.id <> ? AND n.id IN (
           SELECT note_id FROM note_blocks WHERE ${AppDatabase.linking()} AND instr(marks, ?) > 0)
         ORDER BY n.edited_at DESC, n.id''',
      [...args, id, '"url":"$id"'],
    );
    return (await firsts(base.db, rows)).map(_linked).toList();
  }

  /// Every note a link can point to, the last edited first. [accounts]: only in these.
  Future<List<LinkedNote>> all({String? but, List<String>? accounts}) async {
    final (cte, live, args) = NoteRepository.live();
    final some = accounts == null ? '' : ' AND n.account_id IN (${_marks(accounts.length)})';
    final rows = await base.db.rawQuery(
      '''$cte SELECT n.id, n.account_id, n.category_id, n.title, n.private, ${firstLine()} FROM notes n
         WHERE $live AND n.template = 0 AND n.id <> ?$some ORDER BY n.edited_at DESC, n.id''',
      [...args, but ?? '', ...?accounts],
    );
    return (await firsts(base.db, rows)).map(_linked).toList();
  }
}

/// [all] narrowed as a title is typed: those that hold every word of it, each as the start of a word, first those
/// that start with it.
class LinkPicks {
  final List<LinkedNote> all;
  late final List<String> _folded = [for (final n in all) foldWords(n.title).text];

  LinkPicks(this.all);

  List<LinkedNote> of(String typed, {int most = 8}) {
    final said = foldWords(typed).text.trimRight();
    if (said.isEmpty) return all.take(most).toList();
    final words = [for (final w in said.trim().split(' ')) ' $w'];
    final first = <LinkedNote>[];
    final rest = <LinkedNote>[];
    for (var i = 0; i < all.length && first.length < most; i++) {
      final title = _folded[i];
      if (title.startsWith(said)) {
        first.add(all[i]);
      } else if (rest.length < most && words.every(title.contains)) {
        rest.add(all[i]);
      }
    }
    return [...first, ...rest].take(most).toList();
  }
}
