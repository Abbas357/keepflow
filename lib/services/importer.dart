import 'dart:typed_data';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/widgets.dart' show StringCharacters;
import 'package:uuid/uuid.dart';

import '../data/db/app_database.dart';
import '../data/models/models.dart';
import '../data/repositories/app_repository.dart';
import '../data/repositories/import_repository.dart';
import '../data/repositories/link_repository.dart';
import '../state/app_controller.dart';
import '../state/category_tree.dart';
import '../state/marked_text.dart';
import '../state/transfer/incoming.dart';
import '../state/transfer/zip.dart';
import 'files.dart';

/// Where a category of the file goes: one that is here ([make] false), or one still to be made.
class _Spot {
  final Place place;
  final bool make;
  final Place? parent;
  final String name;
  final String? icon;
  final String? color;

  const _Spot(this.place, {this.make = false, this.parent, this.name = '', this.icon, this.color});
}

/// What an import would do, worked out before anything is written.
class ImportPlan {
  final Incoming incoming;
  final List<(String id, Place place, IncomingNote note)> _fresh;
  final List<_Spot> _tops;
  final List<_Spot> _categories;

  /// The id here of each note of the file, by its key: links between them follow.
  final Map<String, String> _ids;

  /// Notes that are here already, wherever they are now.
  final int here;

  /// Notes from this file that were deleted for good here, and are not brought back.
  final int gone;

  /// Top categories that get notes and that other people see too.
  final List<String> sharedNames;

  const ImportPlan._(
    this.incoming,
    this._fresh,
    this._tops,
    this._categories,
    this._ids, {
    required this.here,
    required this.gone,
    required this.sharedNames,
  });

  Iterable<IncomingNote> get notes => _fresh.map((f) => f.$3);
  int get count => _fresh.length;
  int get lists => notes.where((n) => n.isList).length;
  int get archived => notes.where((n) => n.archivedAt != null).length;
  int get trashed => notes.where((n) => n.trashed).length;
  int get private => notes.where((n) => n.private).length;
  int get pictures => _ofKind((k) => k == BlockKind.image);
  int get files => _ofKind((k) => k != BlockKind.image);
  int get newTops => _tops.where((t) => t.make).length;
  int get newCategories => _categories.where((c) => c.make).length;

  /// Of the sub-categories to be made, a few by name.
  List<String> get categoryNames => [
    for (final c in [..._tops, ..._categories])
      if (c.make) c.name,
  ];

  bool get isEmpty => _fresh.isEmpty && newTops == 0 && newCategories == 0;

  int _ofKind(bool Function(String kind) want) =>
      notes.fold(0, (sum, n) => sum + n.files.where((f) => want(f.kind)).length);
}

/// How an import ended.
class ImportResult {
  final int notes;
  final int categories;

  /// Pictures and files that could not be read or kept.
  final int lostFiles;

  /// Why it ended before the last note, in words; null when it went through.
  final String? stoppedBy;

  const ImportResult({this.notes = 0, this.categories = 0, this.lostFiles = 0, this.stoppedBy});
}

/// Writes what a file holds into the app. Every note gets an id made from what identifies it in the file, so the
/// same file a second time finds its notes here and adds nothing.
class Importer {
  final AppController app;
  final Files files;
  late final _repo = ImportRepository(app.repo, app.notes.activity);

  Importer(this.app, this.files);

  static const _uuid = Uuid();

  /// This app's own, so that its ids are never another program's.
  static const _space = '0f0a3f6e-6d2c-5c0e-9b55-1f3f8a4c7d21';

  /// The id of [what] in [accountId]. Ids are one list for everyone in the cloud, so the top category is part of it:
  /// two people who bring in the same file do not get the same rows. [nth]: one more each time it was deleted for
  /// good, since a deleted row never comes back.
  static String idFor(String accountId, String what, [int nth = 0]) =>
      _uuid.v5(_space, '$accountId|$what${nth == 0 ? '' : '|$nth'}');

  static String _note(String key) => 'note $key';
  static String _category(String key) => 'category $key';

  /// [into] is the category picked; a KeepFlow export has its own. [again]: also the notes that were deleted for good.
  Future<ImportPlan> plan(Incoming what, {Place? into, bool again = false}) async {
    final accounts = await _repo.accounts();
    final tops = await _topsOf(what, accounts);
    Place placeOf(String? top) => top == null ? into! : tops[top]!.place;

    // The notes that are here, whichever category they went into then, and how many times each was deleted for good.
    var left = what.notes;
    final here = <String>{};
    final gone = <String>{};
    final now = <String, String>{};
    for (var nth = 0; left.isNotEmpty; nth++) {
      final ids = {
        for (final n in left)
          n.key: [if (nth == 0 && n.top != null) n.key, for (final a in accounts) idFor(a, _note(n.key), nth)],
      };
      final rows = await _repo.gone('notes', ids.values.expand((i) => i));
      final next = <IncomingNote>[];
      for (final n in left) {
        final found = ids[n.key]!.map((id) => rows[id]).nonNulls;
        if (found.contains(false)) {
          here.add(n.key);
          now[n.key] = ids[n.key]!.firstWhere((id) => rows[id] == false);
        } else if (found.contains(true)) {
          gone.add(n.key);
          next.add(n);
        }
      }
      left = next;
    }
    // The same text file in two folders is one note.
    final seen = <String>{};
    final want = [
      for (final n in what.notes)
        if (!here.contains(n.key) && (again || !gone.contains(n.key)) && seen.add(n.key)) n,
    ];

    // A top category whose notes are all here, or all deleted, is not made again empty.
    final some = {for (final n in what.notes) ?n.top};
    final wanted = {for (final n in want) ?n.top};
    tops.removeWhere((key, t) => t.make && some.contains(key) && !wanted.contains(key));

    final categories = await _categoriesOf(what, tops, into, {for (final n in want) ?n.category});
    final places = [for (final n in want) n.category == null ? placeOf(n.top) : categories[n.category]!.place];
    final ids = await _free('notes', [
      for (final (i, n) in want.indexed)
        (
          places[i].accountId!,
          n.top == places[i].accountId && Uuid.isValidUUID(fromString: n.key) ? n.key : null,
          _note(n.key),
        ),
    ]);
    return ImportPlan._(
      what,
      [for (final (i, n) in want.indexed) (ids[i], places[i], n)],
      tops.values.toList(),
      categories.values.toList(),
      {...now, for (final (i, n) in want.indexed) n.key: ids[i]},
      here: here.length,
      gone: again ? 0 : gone.difference(here).length,
      sharedNames: [
        for (final a in app.tree.tops)
          if (a.sharedLook && places.any((p) => p.accountId == a.id)) a.name,
      ],
    );
  }

  /// For each (top category, id it had, what it is) the first id no row here has.
  Future<List<String>> _free(String table, List<(String, String?, String)> all) async {
    final out = List<String?>.filled(all.length, null);
    for (var nth = -1; out.contains(null); nth++) {
      final tries = {
        for (final (i, (account, own, what)) in all.indexed)
          if (out[i] == null)
            if (nth >= 0) i: idFor(account, what, nth) else i: ?own,
      };
      final rows = await _repo.gone(table, tries.values);
      for (final MapEntry(key: i, value: id) in tries.entries) {
        if (!rows.containsKey(id)) out[i] = id;
      }
    }
    return out.cast<String>();
  }

  /// Each top category of an export as it is here: the same one, the one it was brought into before, an empty one of
  /// the person's own with its name (a new device has "My notes"), or a new one.
  Future<Map<String, _Spot>> _topsOf(Incoming what, List<String> accounts) async {
    final out = <String, _Spot>{};
    final used = <String>{};
    final names = {for (final a in app.tree.tops) CategoryTree.fold(a.name)};
    final mine = [
      for (final a in app.tree.tops)
        if (a.canEdit) a,
    ];
    for (final t in what.tops) {
      if (mine.any((a) => a.id == t.key)) {
        used.add(t.key);
        out[t.key] = _Spot(Place.top(t.key));
      }
    }
    for (final t in what.tops) {
      if (out.containsKey(t.key)) continue;
      Account? found;
      var most = 0;
      for (final a in mine.where((a) => !used.contains(a.id))) {
        final notes = await _repo.gone('notes', [
          for (final n in what.notes)
            if (n.top == t.key) idFor(a.id, _note(n.key)),
        ]);
        final categories = await _repo.gone('categories', [
          for (final c in what.categories)
            if (c.top == t.key) idFor(a.id, _category(c.key)),
        ]);
        final n = notes.length + categories.length;
        if (n > most) (found, most) = (a, n);
      }
      for (final a in mine) {
        if (found != null) break;
        final free = !used.contains(a.id) && !a.sharedLook && CategoryTree.fold(a.name) == CategoryTree.fold(t.name);
        if (free && await _repo.isEmpty(a.id)) found = a;
      }
      if (found != null) {
        used.add(found.id);
        out[t.key] = _Spot(Place.top(found.id), name: t.name, icon: t.icon, color: t.color);
        continue;
      }
      var name = _short(t.name);
      for (var n = 2; !names.add(CategoryTree.fold(name)); n++) {
        name = '${_short(t.name, CategoryTree.maxName - 5)} ($n)';
      }
      out[t.key] = _Spot(
        Place.top(AppRepository.newId()),
        make: true,
        parent: const Place.home(),
        name: name,
        icon: t.icon,
        color: t.color,
      );
    }
    return out;
  }

  static String _short(String name, [int most = CategoryTree.maxName]) {
    final n = name.trim().characters.take(most).toString().trim();
    return n.isEmpty ? 'Untitled' : n;
  }

  /// Each sub-category of the file as it is here: the one it became before, one of its name in the same place, or a
  /// new one. New ones only where one of [filled] needs it, or where an export has it and it was never here.
  Future<Map<String, _Spot>> _categoriesOf(
    Incoming what,
    Map<String, _Spot> tops,
    Place? into,
    Set<String> filled,
  ) async {
    final tree = app.tree;
    final needed = {...filled};
    final all = [
      for (final c in what.categories)
        if (c.top == null || tops.containsKey(c.top)) c,
    ];
    for (final c in all.reversed) {
      if (needed.contains(c.key) && c.parent != null) needed.add(c.parent!);
    }
    String accountOf(IncomingCategory c) => (c.top == null ? into! : tops[c.top]!.place).accountId!;
    final before = await _repo.gone('categories', [
      for (final c in all) ...[if (c.top != null) c.key, idFor(accountOf(c), _category(c.key))],
    ]);
    final out = <String, _Spot>{};
    final used = <String>{};
    for (final c in all) {
      final account = accountOf(c);
      final parent = c.parent != null
          ? out[c.parent]?.place
          : c.top == null
          ? into!
          : Place.top(account);
      final ids = [if (c.top == account) c.key, idFor(account, _category(c.key))];
      final was = ids.where((id) => tree.contains(Place.sub(account, id)) && !used.contains(id)).firstOrNull;
      final named = parent == null
          ? null
          : tree
                .children(parent)
                .where((x) => CategoryTree.fold(x.name) == CategoryTree.fold(_short(c.name)) && !used.contains(x.id))
                .firstOrNull
                ?.id;
      if (was ?? named case final id?) {
        used.add(id);
        out[c.key] = _Spot(Place.sub(account, id));
        continue;
      }
      // One that was deleted here stays deleted, unless its whole top category comes back.
      final known = !(tops[c.top]?.make ?? false) && ids.any(before.containsKey);
      if (parent == null || !needed.contains(c.key) && (c.top == null || known)) continue;
      final id = ids.where((id) => !before.containsKey(id)).firstOrNull ?? AppRepository.newId();
      out[c.key] = _Spot(
        Place.sub(account, id),
        make: true,
        parent: parent,
        name: _short(c.name),
        icon: c.icon,
        color: c.color,
      );
    }
    return out;
  }

  // ---------------------------------------------------------------- writing

  static const _together = 50;

  /// Writes [plan], a few notes at a time so that the app stays free. [read] gives the bytes of a file by its path.
  /// Ends early when [stopped] says so, or when there is no going on: what is written then stays, and the same file
  /// picked again goes on from there.
  Future<ImportResult> run(
    ImportPlan plan, {
    required Future<Uint8List> Function(String at) read,
    required void Function(int done) onProgress,
    required bool Function() stopped,
  }) async {
    var notes = 0;
    var categories = 0;
    var lost = 0;
    var told = DateTime.now();
    String? stoppedBy;
    try {
      final here = await _linkable(plan);
      for (final t in plan._tops) {
        if (stopped()) throw const FileProblem(_stopped);
        if (t.make) {
          await app.repo.createAccount(t.name, icon: t.icon, color: t.color, id: t.place.accountId);
          categories++;
        } else if (t.name.isNotEmpty && await _repo.isEmpty(t.place.accountId!)) {
          await app.repo.updateAccount(t.place.accountId!, name: t.name, icon: t.icon, color: t.color);
        }
      }
      await app.changed();
      final last = <Place, double?>{};
      for (final c in plan._categories.where((c) => c.make)) {
        if (stopped()) throw const FileProblem(_stopped);
        if (!app.canEdit(c.parent!)) throw const FileProblem(_closed);
        final at = CategoryTree.between(
          last.containsKey(c.parent) ? last[c.parent] : app.tree.children(c.parent!).lastOrNull?.position,
          null,
        );
        last[c.parent!] = at;
        await app.repo.createCategory(
          c.parent!,
          name: c.name,
          icon: c.icon,
          color: c.color,
          position: at,
          id: c.place.categoryId,
        );
        categories++;
      }
      await app.changed();

      for (var i = 0; i < plan.count;) {
        final some = <ReadyNote>[];
        for (; i < plan.count && some.length < _together; i++) {
          final (id, place, note) = plan._fresh[i];
          // One with files comes alone: they are kept first, and take their time.
          if (some.isNotEmpty && note.files.isNotEmpty) break;
          final (ready, missed) = await _ready(id, _open(place), note, plan._ids, here, exact: plan.incoming.exact, read: read);
          lost += missed;
          some.add(ready);
          if (note.files.isNotEmpty) {
            i++;
            break;
          }
        }
        // Right before what it writes: a sign-out empties this device as soon as this has ended.
        if (stopped()) throw const FileProblem(_stopped);
        notes += await _repo.add(
          some,
          log: {
            for (final a in app.tree.tops)
              if (a.sharedLook) a.id,
          },
        );
        onProgress(i);
        if (DateTime.now().difference(told) > const Duration(seconds: 3)) {
          await app.notesChanged();
          told = DateTime.now();
        }
        await Future<void>.delayed(Duration.zero);
      }
      await _repo.settleLinks([for (final (id, _, _) in plan._fresh) id]);
    } on FileProblem catch (p) {
      stoppedBy = p.message;
    } on Object catch (e) {
      debugPrint('KeepFlow: an import ended early (${e.runtimeType})');
      stoppedBy = 'It could not go on.';
    }
    await app.changed();
    await AppDatabase.kept();
    return ImportResult(notes: notes, categories: categories, lostFiles: lost, stoppedBy: stoppedBy);
  }

  static const _stopped = 'You stopped it.';
  static const _closed = 'The category is no longer open to you.';

  /// [p], or its top category when it was deleted meanwhile. Throws when this person may not write there any more.
  Place _open(Place p) {
    if (!app.canWriteNotes(p)) throw const FileProblem(_closed);
    return app.tree.contains(p) ? p : Place.top(p.accountId!);
  }

  /// The notes the links in [plan] can point to: those it brings, and those that are here.
  Future<Set<String>> _linkable(ImportPlan plan) async {
    final asked = {
      for (final (_, _, note) in plan._fresh)
        for (final l in note.lines)
          for (final id in LinkRepository.idsIn(l.text, l.marks)) plan._ids[id] ?? id,
    };
    return {for (final (id, _, _) in plan._fresh) id, ...(await _repo.gone('notes', asked)).keys};
  }

  /// Links to other notes of the file point to where those are here. One to a note that is not [here] is left as the
  /// plain words the file has for it, which are nowhere else.
  static IncomingLine _linked(IncomingLine l, Map<String, String> ids, Set<String> here) {
    if (!LinkRepository.holds(l.marks)) return l;
    final m = LinkRepository.renamed(MarkedText.parse(l.text, l.marks), ids);
    bool stays(Mark x) =>
        x.kind != MarkKind.note ||
        here.contains(x.url) ||
        m.text.substring(m.utf16(x.start), m.utf16(x.end)) == LinkRepository.closedWords;
    return l.withMarks(MarkedText(m.text, m.marks.where(stays).toList()).json);
  }

  /// The note with its files kept on this device, and how many could not be read. Throws when there is no room.
  Future<(ReadyNote, int)> _ready(
    String id,
    Place place,
    IncomingNote note,
    Map<String, String> links,
    Set<String> here, {
    required bool exact,
    required Future<Uint8List> Function(String at) read,
  }) async {
    var lost = 0;
    final own = id == note.key;
    final ids = <String>[];
    final lines = <IncomingLine>[];
    final seen = <String>{};
    for (final (i, line) in note.lines.indexed) {
      final l = _linked(line, links, here);
      // A note that keeps its id keeps those of its lines: the same note from another device is then the same rows.
      final lineId = own && l.key.isNotEmpty && seen.add(l.key) ? l.key : idFor(id, 'line $i');
      final f = l.file;
      if (f == null) {
        ids.add(lineId);
        lines.add(l);
        continue;
      }
      final ReadyFile ready;
      try {
        final bytes = await read(f.at);
        if (bytes.isEmpty) throw ZipProblem.damaged;
        ready = !exact && l.kind == BlockKind.image
            ? await Files.prepareBytes(bytes, name: f.name, mime: f.mime)
            : (kind: l.kind, name: f.name, mime: f.mime, bytes: bytes, width: f.width, height: f.height);
      } on Exception catch (e) {
        // Damaged in the file. Anything else, such as a drive that was taken out, ends the import instead.
        if (e is! ZipProblem && e is! FileProblem) rethrow;
        lost++;
        // Its caption is the person's own words.
        if (l.text.isNotEmpty) {
          ids.add(lineId);
          lines.add(IncomingLine(l.text, marks: l.marks));
        }
        continue;
      }
      await files.keep(
        ready,
        accountId: place.accountId!,
        noteId: id,
        blockId: lineId,
        id: idFor(lineId, 'file'),
        durationMs: f.durationMs,
      );
      ids.add(lineId);
      lines.add(IncomingLine(l.text, kind: ready.kind, marks: l.marks, key: l.key));
    }
    return ((id: id, place: place, note: note, lineIds: ids, lines: lines), lost);
  }
}
