import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:keepflow/data/db/app_database.dart';
import 'package:keepflow/data/models/models.dart';
import 'package:keepflow/data/repositories/app_repository.dart';
import 'package:keepflow/state/app_controller.dart';
import 'package:keepflow/state/category_tree.dart';
import 'package:keepflow/state/note_doc.dart';
import 'package:keepflow/state/note_order.dart';
import 'package:keepflow/state/note_selection.dart';
import 'package:keepflow/state/settings_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'settle.dart';

void main() {
  sqfliteFfiInit();

  late Directory folder;
  late SettingsController settings;
  late AppController app;
  const home = Place.home();

  Future<AppController> open({int upTo = AppDatabase.version}) async {
    final db = await AppDatabase.openWith(databaseFactoryFfi, '${folder.path}/keepflow.db', upTo: upTo);
    final a = AppController(AppRepository(db, Actor(settings.userId, 'Ali')), settings);
    await (upTo < AppDatabase.version ? writingOld(db, a.load) : a.load());
    return a;
  }

  setUp(() async {
    folder = Directory.systemTemp.createTempSync('keepflow_order');
    SharedPreferences.setMockInitialValues({});
    settings = SettingsController(await SharedPreferences.getInstance());
    app = await open();
  });

  tearDown(() async {
    await app.repo.db.close();
    folder.deleteSync(recursive: true);
  });

  /// [count] notes put straight into [p]: note i is titled [title] (i), was edited i minutes and made i hours
  /// after a fixed day, and sits at [position] (i). Each holds one line. Gives their ids, in i order.
  Future<List<String>> fill(
    Place p,
    int count, {
    String Function(int i)? title,
    double Function(int i)? position,
    Set<int> pinned = const {},
  }) async {
    final day = DateTime.utc(2026, 11, 1);
    final ids = [for (var i = 0; i < count; i++) 'n${i.toString().padLeft(4, '0')}'];
    final batch = app.repo.db.batch();
    for (var i = 0; i < count; i++) {
      batch.insert('notes', {
        'id': ids[i],
        'account_id': p.accountId,
        'category_id': p.categoryId,
        'title': title?.call(i) ?? 'Note $i',
        'pinned': pinned.contains(i) ? 1 : 0,
        'position': position?.call(i) ?? i.toDouble(),
        'edited_at': toIso(day.add(Duration(minutes: (i * 37) % count))),
        'created_at': toIso(day.add(Duration(hours: (i * 53) % count))),
        'updated_at': isoNow(),
      });
      batch.insert('note_blocks', {
        'id': 'b${ids[i]}',
        'account_id': p.accountId,
        'note_id': ids[i],
        'text': 'Line of note $i',
        'position': 1,
        'created_at': isoNow(),
        'updated_at': isoNow(),
      });
    }
    await batch.commit(noResult: true);
    await app.notesChanged();
    return ids;
  }

  /// Every page of [p] in [sort], one after the other.
  Future<List<Note>> allPages(Place p, NoteSort sort, {(String?,)? colour}) async {
    final first = await app.notes.inPlace(p, sort: sort, colour: colour);
    return [
      for (var n = 1; n <= first.pages; n++)
        for (final i in (await app.notes.inPlace(p, page: n, sort: sort, colour: colour)).items) i.note,
    ];
  }

  List<String> idsOf(Iterable<Note> notes) => [for (final n in notes) n.id];

  group('the title key', () {
    test('capitals are ignored and numbers go by their value, Urdu figures too; no title goes last', () {
      final names = ['Note 10', 'note 2', 'Note 1', 'apple', 'Note 02b', 'Banana', 'نوٹ ۱۰', 'نوٹ ۹', 'Note 2a'];
      final sorted = [...names]..sort((a, b) => titleKey(a, '').compareTo(titleKey(b, '')));
      expect(sorted, ['apple', 'Banana', 'Note 1', 'note 2', 'Note 2a', 'Note 02b', 'Note 10', 'نوٹ ۹', 'نوٹ ۱۰']);

      final keys = [('Zebra', ''), ('', 'apples to buy'), ('', ''), ('', 'Bread'), ('apple', 'zzz')];
      final order = [...keys]..sort((a, b) => titleKey(a.$1, a.$2).compareTo(titleKey(b.$1, b.$2)));
      expect(order, [('apple', 'zzz'), ('Zebra', ''), ('', 'apples to buy'), ('', 'Bread'), ('', '')]);
      expect(compareNatural('Item 9', 'item 10'), lessThan(0));
    });
  });

  group('orders', () {
    test('every order runs across three pages with pinned notes on top, and each category keeps its own', () async {
      final work = await app.addCategory(home, name: 'Work');
      final other = await app.addCategory(home, name: 'Home life');
      // Titles that sort differently as text and as numbers, some with no title, read by their line.
      final ids = await fill(
        work,
        250,
        title: (i) => i % 10 == 3 ? '' : 'Note ${(i * 7) % 250}',
        position: (i) => ((i * 11) % 250).toDouble(),
        pinned: {5, 120, 249},
      );
      final rows = {for (final n in await allPages(work, NoteSort.hand)) n.id: n};
      expect(rows.length, 250);

      int byPin(Note a, Note b) => (b.pinned ? 1 : 0) - (a.pinned ? 1 : 0);
      final expected = {
        NoteSort.hand: (Note a, Note b) {
          final c = byPin(a, b);
          if (c != 0) return c;
          final p = a.position.compareTo(b.position);
          return p != 0 ? p : a.id.compareTo(b.id);
        },
        NoteSort.edited: (Note a, Note b) {
          final c = byPin(a, b);
          if (c != 0) return c;
          final e = b.editedAt.compareTo(a.editedAt);
          return e != 0 ? e : a.id.compareTo(b.id);
        },
        NoteSort.created: (Note a, Note b) {
          final c = byPin(a, b);
          if (c != 0) return c;
          final e = b.createdAt.compareTo(a.createdAt);
          return e != 0 ? e : a.id.compareTo(b.id);
        },
        NoteSort.title: (Note a, Note b) {
          final c = byPin(a, b);
          if (c != 0) return c;
          String key(Note n) => titleKey(n.title, 'Line of note ${ids.indexOf(n.id)}');
          final t = key(a).compareTo(key(b));
          return t != 0 ? t : a.id.compareTo(b.id);
        },
      };
      for (final MapEntry(key: sort, value: compare) in expected.entries) {
        final pages = [for (var n = 1; n <= 3; n++) await app.notes.inPlace(work, page: n, sort: sort)];
        expect([for (final p in pages) p.items.length], [100, 100, 50], reason: sort.name);
        final shown = [for (final p in pages) ...p.items.map((i) => i.note.id)];
        expect(shown, idsOf([...rows.values]..sort(compare)), reason: sort.name);
        expect(shown.take(3).toSet(), {ids[5], ids[120], ids[249]}, reason: sort.name);
      }
      // Untitled notes come after every titled one, by their first line.
      final byTitle = await allPages(work, NoteSort.title);
      final titled = byTitle.skip(3).takeWhile((n) => n.title.isNotEmpty).length;
      expect(byTitle.skip(3 + titled).every((n) => n.title.isEmpty), isTrue);

      await settings.setNoteSort(work, NoteSort.title);
      await settings.setArchiveSort(NoteSort.created);
      expect(settings.noteSort(work), NoteSort.title);
      expect(settings.noteSort(other), NoteSort.hand);
      expect(settings.archiveSort, NoteSort.created);

      // A title changed later is sorted by its new words.
      final last = byTitle.last;
      final d = NoteDoc.load(last, await app.notes.blocks(last.id), newId: AppRepository.newId)..setTitle('Aardvark');
      await app.saveDoc(d.takeSave()!);
      expect((await app.notes.inPlace(work, sort: NoteSort.title)).items[3].note.id, last.id);
    });

    test('"Note 2" sorts before "Note 10", and a colour keeps only its notes, counted across pages', () async {
      final work = await app.addCategory(home, name: 'Work');
      final ids = await fill(work, 230, title: (i) => i == 0 ? 'Note 10' : (i == 1 ? 'Note 2' : 'Other $i'));
      expect(idsOf((await app.notes.inPlace(work, sort: NoteSort.title)).items.take(2).map((i) => i.note)), [
        ids[1],
        ids[0],
      ]);

      await app.notes.setMany([for (var i = 0; i < 150; i++) ids[i]], {'color': 'amber'});
      final page = await app.notes.inPlace(work, colour: ('amber',));
      expect((page.total, page.pages), (150, 2));
      expect(page.colours.toSet(), {'amber', null});
      final none = await app.notes.inPlace(work, colour: (null,));
      expect(none.total, 80);
      expect((await allPages(work, NoteSort.edited, colour: ('amber',))).every((n) => n.color == 'amber'), isTrue);
    });
  });

  group('by hand', () {
    test('a card dropped between two others stays there after a restart; at a page edge it lands across it', () async {
      final work = await app.addCategory(home, name: 'Work');
      final ids = await fill(work, 250);
      Future<List<String>> order() async => idsOf(await allPages(work, NoteSort.hand));

      final dragged = (await app.notes.note(ids[7]))!;
      await app.placeNote(dragged, (await app.notes.note(ids[2]))!, after: true);
      expect((await order()).sublist(0, 5), [ids[0], ids[1], ids[2], ids[7], ids[3]]);
      // Only the dragged note changed.
      expect(await app.repo.db.query('notes', where: 'position <> CAST(substr(id, 2) AS REAL)'), hasLength(1));

      await app.repo.db.close();
      app = await open();
      expect((await order()).sublist(0, 5), [ids[0], ids[1], ids[2], ids[7], ids[3]]);

      // Dropped before the first card of page 2: after the last of page 1.
      final page2 = await app.notes.inPlace(work, page: 2);
      final page1Last = (await app.notes.inPlace(work)).items.last.note;
      final moved = (await app.notes.note(ids[240]))!;
      await app.placeNote(moved, page2.items.first.note, after: false);
      final now = await order();
      expect(now.indexOf(moved.id), now.indexOf(page1Last.id) + 1);
      expect(now.indexOf(moved.id), 100);
    });

    test('with no room between equal positions, only the run that must move moves', () async {
      final work = await app.addCategory(home, name: 'Work');
      final ids = await fill(work, 6, position: (i) => i < 4 ? 1 : 5);
      await app.placeNote((await app.notes.note(ids[5]))!, (await app.notes.note(ids[1]))!, after: true);
      expect(idsOf(await allPages(work, NoteSort.hand)), [ids[0], ids[1], ids[5], ids[2], ids[3], ids[4]]);
      final positions = {for (final r in await app.repo.db.query('notes')) r['id']: r['position']};
      // Note 0 and 1 kept theirs; note 4 was far enough on not to move.
      expect([positions[ids[0]], positions[ids[1]], positions[ids[4]]], [1, 1, 5]);
    });

    test('"Move to top" on a note of page 3 puts it first on page 1, under the pinned ones', () async {
      final work = await app.addCategory(home, name: 'Work');
      final ids = await fill(work, 250, pinned: {10});
      final third = (await app.notes.inPlace(work, page: 3)).items[20].note;
      await app.noteToEdge(third, top: true);
      final first = (await app.notes.inPlace(work)).items;
      expect([first[0].note.id, first[1].note.id], [ids[10], third.id]);
      await app.noteToEdge((await app.notes.note(third.id))!, top: false);
      expect((await app.notes.inPlace(work, page: 3)).items.last.note.id, third.id);
    });
  });

  group('many at once', () {
    test('a choice made across pages; ten deleted come back with one Undo; all 340 move', () async {
      final work = await app.addCategory(home, name: 'Work');
      final archive = await app.addCategory(work, name: 'Old');
      final ids = await fill(work, 340, pinned: {0});
      final s = NoteSelection();
      List<(String, bool)> of(NotePage p) => [for (final i in p.items) (i.note.id, i.note.pinned)];

      final page1 = of(await app.notes.inPlace(work));
      final page2 = of(await app.notes.inPlace(work, page: 2));
      s.add(page1.take(5));
      s.toggle(page2[10].$1, pinned: false);
      s.range(page2, page2[14].$1);
      expect(s.count, 10);
      expect(s.allPinned, isFalse);
      expect(s.contains(page2[12].$1), isTrue);

      final chosen = s.ids;
      final undo = await app.trashNotes(chosen);
      expect((await app.notes.inPlace(work)).total, 330);
      expect(app.noteCount(work), 330);
      await app.undoMany(undo);
      expect((await app.notes.inPlace(work)).total, 340);
      expect([for (final r in await app.repo.db.query('notes', where: 'trashed_at IS NOT NULL')) r['id']], isEmpty);

      // Select all: the 340, not only the page on screen.
      s
        ..clear()
        ..add(page1)
        ..add(await app.notes.idsInPlace(work));
      expect(s.count, 340);
      final moving = await app.moveNotes(s.ids, archive);
      expect((await app.notes.inPlace(work)).total, 0);
      expect((await app.notes.inPlace(archive)).total, 340);
      expect(app.noteCount(work), 340);
      expect(await moving(), isTrue);
      expect((await app.notes.inPlace(work)).total, 340);

      // Pinned, coloured and archived as one.
      await app.pinNotes(ids.take(3).toList(), true);
      await app.colorNotes(ids.take(3).toList(), 'fern');
      await app.archiveNotes(ids.take(3).toList(), true);
      final archived = await app.notes.archived();
      expect(archived.total, 3);
      expect(archived.items.every((i) => i.note.pinned && i.note.color == 'fern'), isTrue);
      expect((await app.notes.idsArchived()).length, 3);
    });

    test('notes of two top categories move together, and a viewer changes nothing', () async {
      final work = await app.addCategory(home, name: 'Work');
      final family = await app.addCategory(home, name: 'Family');
      final w = await fill(work, 2);
      await app.repo.db.update(
        'notes',
        {'id': 'f1', 'account_id': family.accountId},
        where: 'id = ?',
        whereArgs: [w[1]],
      );
      await app.reload();
      final ideas = await app.addCategory(work, name: 'Ideas');
      final back = await app.moveNotes([w[0], 'f1'], ideas);
      expect((await app.notes.inPlace(ideas)).total, 2);
      expect((await app.notes.inPlace(family)).total, 0);
      expect(await back(), isTrue);
      expect((await app.notes.inPlace(ideas)).total, 0);
      expect((await app.notes.inPlace(family)).items.single.note.id, 'f1');

      await app.repo.db.update('accounts', {'role': 'viewer'}, where: 'id = ?', whereArgs: [family.accountId]);
      await app.reload();
      final undo = await app.trashNotes(['f1']);
      expect(undo, isEmpty);
      expect((await app.notes.note('f1'))!.trashedAt, isNull);
    });
  });

  group('categories', () {
    test('"Meetings" moved under "Projects" takes what is in it; "A" under "A > B" is refused', () async {
      final work = await app.addCategory(home, name: 'Work');
      final meetings = await app.addCategory(work, name: 'Meetings');
      final weekly = await app.addCategory(meetings, name: 'Weekly');
      final projects = await app.addCategory(work, name: 'Projects');
      await fill(meetings, 3);
      final d = NoteDoc.fresh(
        id: 'deep',
        accountId: weekly.accountId!,
        categoryId: weekly.categoryId,
        newId: AppRepository.newId,
      )..setTitle('Standup');
      await app.saveDoc(d.takeSave()!);

      expect(app.movesFor(meetings).take(2), [work, projects]);
      await app.moveCategoryInto(meetings, projects);
      expect([for (final c in app.tree.path(weekly)) c.name], ['Work', 'Projects', 'Meetings', 'Weekly']);
      expect(app.noteCount(projects), 4);
      expect(app.noteCount(meetings), 4);
      expect((await app.notes.inPlace(meetings)).total, 3);
      expect(app.tree.children(work).map((c) => c.name), ['Projects']);

      await expectLater(app.moveCategoryInto(meetings, weekly), throwsA(isA<MoveProblem>()));
      await expectLater(app.moveCategoryInto(meetings, meetings), throwsA(isA<MoveProblem>()));
      final again = await app.addCategory(work, name: 'meetings');
      await expectLater(app.moveCategoryInto(again, projects), throwsA(isA<MoveProblem>()));
      final family = await app.addCategory(home, name: 'Family');
      await expectLater(app.moveCategoryInto(family, work), throwsA(isA<MoveProblem>()));
      expect(app.movesFor(weekly), containsAll([work, projects, family]));

      // Back to the top category, last there, once the name is free.
      await expectLater(app.moveCategoryInto(meetings, work), throwsA(isA<MoveProblem>()));
      await app.trash(again);
      await app.moveCategoryInto(meetings, work);
      expect(app.tree.children(work).map((c) => c.name), ['Projects', 'Meetings']);
      final details = await app.details(meetings);
      expect([details.subCategories, details.allSubCategories, details.notes, details.allNotes], [1, 1, 3, 4]);
    });

    test('a loop of parents is broken at the later change, the same on every device, and nothing is lost', () {
      final t0 = DateTime.utc(2026, 12, 1);
      Category c(String id, String? parent, int minute) => Category(
        id: id,
        accountId: 'a',
        parentId: parent,
        name: id,
        position: 1,
        createdAt: t0,
        updatedAt: t0.add(Duration(minutes: minute)),
      );
      expect(CategoryTree.loopBreaks([c('A', 'B', 5), c('B', 'A', 9), c('C', 'A', 20)]), {'B'});
      expect(CategoryTree.loopBreaks([c('A', 'B', 5), c('B', 'C', 1), c('C', 'A', 3), c('D', null, 50)]), {'A'});
      // Ties by id, whatever order the rows come in.
      final tied = [c('A', 'B', 5), c('B', 'A', 5)];
      expect(CategoryTree.loopBreaks(tied), {'B'});
      expect(CategoryTree.loopBreaks(tied.reversed), {'B'});
      expect(CategoryTree.loopBreaks([c('A', 'A', 1)]), {'A'});

      final account = Account(id: 'a', name: 'Work', ownerId: 'me', createdAt: t0, updatedAt: t0);
      final tree = CategoryTree([account], [c('A', 'B', 5), c('B', 'A', 9), c('C', 'A', 20)]);
      expect(tree.under(Place.top('a')).map((x) => x.id), ['B', 'A', 'C']);
      // A viewer's device keeps the loop in its rows: its paths still end.
      expect(tree.path(Place.sub('a', 'C')).map((x) => x.name), ['Work', 'B', 'A', 'C']);
      expect(tree.parentOf(Place.sub('a', 'B')), Place.top('a'));
    });

    test('a loop that arrives in the database is broken there, so it syncs and its notes show', () async {
      final work = await app.addCategory(home, name: 'Work');
      final a = await app.addCategory(work, name: 'A');
      final b = await app.addCategory(work, name: 'B');
      await fill(a, 2);
      // As two devices' changes would leave it, arrived by sync: A under B, then B under A a minute later.
      await app.repo.db.update(
        'categories',
        {'parent_id': b.categoryId, 'updated_at': '2026-12-01T10:00:00.000Z'},
        where: 'id = ?',
        whereArgs: [a.categoryId],
      );
      await app.repo.db.update(
        'categories',
        {'parent_id': a.categoryId, 'updated_at': '2026-12-01T10:01:00.000Z'},
        where: 'id = ?',
        whereArgs: [b.categoryId],
      );
      await app.repo.db.delete('sync_outbox');
      await app.reload();
      expect([for (final x in app.tree.path(a)) x.name], ['Work', 'B', 'A']);
      expect(app.noteCount(work), 2);
      expect((await app.notes.search(work, 'note')).total, 2);
      expect([for (final r in await app.repo.db.query('sync_outbox')) r['row_id']], [b.categoryId]);
    });

    test('tiles by name: capitals ignored, numbers by value, and each place chooses apart', () async {
      for (final n in ['beta', 'Alpha 10', 'Alpha 9', 'Gamma']) {
        await app.addCategory(home, name: n);
      }
      await settings.setTileSort(home, TileSort.name);
      final tops = app.tilesInOrder(home, app.accounts, (a) => a.name, (a) => a.id);
      expect([for (final a in tops) a.name], ['Alpha 9', 'Alpha 10', 'beta', 'Gamma', 'My notes']);
      expect(settings.tileSort(Place.top(tops.first.id)), TileSort.hand);
    });
  });

  test('a version 3 database, and a backup made from it, come through the upgrade as they were', () async {
    await app.repo.db.close();
    folder.deleteSync(recursive: true);
    folder = Directory.systemTemp.createTempSync('keepflow_order');
    app = await open(upTo: 3);
    final place = Place.top(app.accounts.single.id);
    final d = NoteDoc.fresh(id: AppRepository.newId(), accountId: place.accountId!, newId: AppRepository.newId)
      ..setTitle('Written in Phase 4');
    d.paste(0, 0, 0, 'first\nلکھا ہوا');
    await writingOld(app.repo.db, () => app.saveDoc(d.takeSave()!));
    final before = {for (final t in AppRepository.backupTables) if (!const {'reminders', 'note_files', 'note_versions', 'activity'}.contains(t)) t: await app.repo.db.query(t)};
    await app.repo.db.close();

    app = await open();
    expect(await app.repo.db.getVersion(), AppDatabase.version);
    for (final t in before.keys) {
      expect(withoutLater(t, await app.repo.db.query(t)), withoutLater(t, before[t]!), reason: t);
    }
    expect((await app.notes.inPlace(place, sort: NoteSort.title)).items.single.note.title, 'Written in Phase 4');
    expect(await app.repo.db.query('note_keys'), hasLength(1));
    // Nothing of the device's own order goes to the cloud.
    expect(await app.repo.db.query('sync_outbox', where: "tbl = 'note_keys'"), isEmpty);

    await app.repo.restore(before);
    await app.reload();
    expect(await app.repo.db.query('note_keys'), isEmpty);
    final again = await app.notes.inPlace(place, sort: NoteSort.title);
    expect(again.items.single.note.title, 'Written in Phase 4');
    expect([for (final b in await app.notes.blocks(d.id)) b.text], ['first', 'لکھا ہوا']);
    expect(math.max(1, again.pages), 1);
  });
}
