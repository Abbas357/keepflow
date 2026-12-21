import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:keepflow/data/db/app_database.dart';
import 'package:keepflow/data/models/models.dart';
import 'package:keepflow/data/repositories/app_repository.dart';
import 'package:keepflow/data/repositories/note_repository.dart';
import 'package:keepflow/state/app_controller.dart';
import 'package:keepflow/state/note_doc.dart';
import 'package:keepflow/state/positions.dart';
import 'package:keepflow/state/settings_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();

  var ids = 0;
  String newId() => 'b${(++ids).toString().padLeft(5, '0')}';
  NoteDoc fresh() => NoteDoc.fresh(id: 'n1', accountId: 'a1', newId: newId);
  List<String> texts(NoteDoc d) => [for (final b in d.blocks) b.text];
  bool inOrder(NoteDoc d) =>
      [for (var i = 1; i < d.blocks.length; i++) d.blocks[i - 1].position < d.blocks[i].position].every((x) => x);

  group('the note as a document', () {
    test('Enter splits at the cursor and Backspace at the start joins again, the cursor between the words', () {
      final d = fresh();
      List<String> ids() => [for (final b in d.blocks) b.id];
      d.setText(0, 'Hello world');
      final id = d.blocks.single.id;
      expect(d.split(0, 6), const Caret(1, 0));
      expect(texts(d), ['Hello ', 'world']);
      expect(d.join(1), const Caret(0, 6));
      expect(texts(d), ['Hello world']);
      expect(d.join(0), isNull);
      // A line keeps its id, so a change to it on another device still finds it: Enter at its start puts the
      // new empty line above, and Backspace takes that one away again.
      expect(ids(), [id]);
      expect(d.split(0, 0), const Caret(1, 0));
      expect(texts(d), ['', 'Hello world']);
      expect(d.blocks.last.id, id);
      expect(d.join(1), const Caret(0, 0));
      expect(ids(), [id]);
    });

    test('a field holding a line break becomes blocks, and the caret follows it', () {
      final d = fresh();
      d.setText(0, 'one');
      d.insert(1, text: 'three');
      // Typed Enter in the middle of "one", as a phone's keyboard does it.
      expect(d.splitLines(0, 'o\nne', 2), const Caret(1, 0));
      expect(texts(d), ['o', 'ne', 'three']);
      expect(d.splitLines(2, 'th\r\nree', 4), const Caret(3, 0));
      expect(texts(d), ['o', 'ne', 'th', 'ree']);
      expect(inOrder(d), isTrue);
    });

    test('500 lines pasted become 500 blocks, in order, in one step and well under a second', () {
      final d = fresh();
      d.setText(0, 'before after');
      final lines = [for (var i = 1; i <= 500; i++) 'line $i'];
      final clock = Stopwatch()..start();
      final caret = d.paste(0, 7, 7, lines.join('\n'));
      clock.stop();
      expect(clock.elapsedMilliseconds, lessThan(1000));
      expect(d.blocks, hasLength(500));
      expect(d.blocks.first.text, 'before line 1');
      expect(d.blocks.last.text, 'line 500after');
      expect(caret, const Caret(499, 'line 500'.length));
      expect(inOrder(d), isTrue);
    });

    test('remove keeps one block to type in, and move changes only the moved block', () {
      final d = fresh();
      d.setText(0, 'a');
      d.insert(1, text: 'b');
      d.insert(2, text: 'c');
      final before = {for (final b in d.blocks) b.id: b.position};
      d.move(2, 0);
      expect(texts(d), ['c', 'a', 'b']);
      expect(
        [
          for (final b in d.blocks)
            if (before[b.id] != b.position) b.text,
        ],
        ['c'],
      );
      d.remove(0);
      d.remove(0);
      d.remove(0);
      expect(texts(d), ['']);
    });

    test('limits are told, never cut', () {
      final d = fresh();
      expect(() => d.setText(0, 'x' * 10001), throwsA(isA<LimitProblem>()));
      expect(texts(d), ['']);
      d.setText(0, 'x' * 6000);
      d.insert(1, text: 'y' * 6000);
      expect(() => d.join(1), throwsA(isA<LimitProblem>()));
      expect(texts(d), ['x' * 6000, 'y' * 6000]);
      expect(() => d.paste(1, 0, 0, List.filled(2000, 'z').join('\n')), throwsA(isA<LimitProblem>()));
      expect(d.blocks, hasLength(2));
    });

    test('Urdu and mixed lines keep every letter through a split and a join', () {
      final d = fresh();
      const line = 'کل ملاقات ہے meeting at 10';
      d.setText(0, line);
      d.split(0, 12);
      expect(texts(d), ['کل ملاقات ہے', ' meeting at 10']);
      d.join(1);
      expect(texts(d), [line]);
    });
  });

  group('two devices', () {
    Note note(String stamp) =>
        Note(id: 'n1', accountId: 'a1', editedAt: DateTime.now(), createdAt: DateTime.now(), updatedAt: stamp);
    Block row(String id, String text, double position, String stamp, {String? deleted}) => Block(
      id: id,
      accountId: 'a1',
      noteId: 'n1',
      text: text,
      position: position,
      createdAt: 's0',
      updatedAt: stamp,
      deletedAt: deleted,
    );
    final s0 = toIso(DateTime.now().subtract(const Duration(hours: 1)));
    final start = [row('b1', 'one', 1, s0), row('b2', 'two', 2, s0), row('b3', 'three', 3, s0)];
    String later([int ms = 1000]) => toIso(DateTime.now().add(Duration(milliseconds: ms)));

    test('line 1 changed here, line 3 there, a line added on each: all of it is kept', () {
      final here = NoteDoc.load(note(s0), start, newId: newId);
      here.setText(0, 'one, changed here');
      here.insert(3, text: 'added here');
      final (:fresh, moved: _) = Positions.insert(3, const [], 1);
      final s = here.takeSave()!;
      final now = toIso(DateTime.now());
      here.saved({for (final b in s.blocks) b['id'] as String: now}, now);

      final merged = here.merge(note(later()), [
        row('b3', 'three, changed there', 3, later()),
        row('b5', 'added there', fresh.single, later()),
      ]);
      expect(merged.texts, {'b3'});
      expect(texts(here), [
        'one, changed here',
        'two',
        'three, changed there',
        ...(['added here', 'added there']..sort()),
      ]);
      expect(here.dirty, isFalse);
    });

    test('a line changed on both: the later change is kept, and the line being typed in waits', () {
      final here = NoteDoc.load(note(s0), start, newId: newId);
      here.setText(0, 'one, typed here');
      here.merge(null, [row('b1', 'one, older there', 1, toIso(DateTime.now().subtract(const Duration(minutes: 1))))]);
      expect(texts(here)[0], 'one, typed here');
      here.merge(null, [row('b1', 'one, later there', 1, later())]);
      expect(texts(here)[0], 'one, later there');

      here.merge(null, [row('b2', 'two, there', 2, later())], focused: 'b2');
      expect(texts(here)[1], 'two');
      expect(here.leave('b2').texts, {'b2'});
      expect(texts(here)[1], 'two, there');

      here.merge(null, [row('b3', '', 3, later(), deleted: later())]);
      expect(texts(here), ['one, later there', 'two, there']);

      // This device's own older change, coming back while the line is typed in, never rolls it back.
      here.setText(1, 'two, there and here');
      final mine = later(2000);
      here.saved({for (final b in here.takeSave()!.blocks) b['id'] as String: mine}, mine);
      here.merge(null, [row('b2', 'two, there', 2, later(1500))], focused: 'b2');
      expect(here.leave('b2').any, isFalse);
      expect(texts(here)[1], 'two, there and here');
    });
  });

  group('positions', () {
    test('new blocks go between their neighbours, and only the run after them moves when there is no room', () {
      expect(Positions.insert(1, [('b', 2)], 3).fresh, [1.25, 1.5, 1.75]);
      expect(Positions.insert(null, [('b', 2)], 2).fresh, [0, 1]);
      expect(Positions.insert(4, const [], 2).fresh, [5, 6]);
      final crowded = Positions.insert(1, [('b', 1 + 2.220446049250313e-16), ('c', 9), ('d', 10)], 1);
      expect(crowded.fresh, [2]);
      expect(crowded.moved, {'b': 3});
    });
  });

  group('on the device', () {
    late AppController app;
    late SettingsController settings;
    const home = Place.home();

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      settings = SettingsController(await SharedPreferences.getInstance());
      final db = await AppDatabase.openWith(databaseFactoryFfi, inMemoryDatabasePath);
      app = AppController(AppRepository(db, Actor(settings.userId, 'Ali')), settings);
      await app.load();
    });

    tearDown(() => app.repo.db.close());

    Place myNotes() => Place.top(app.accounts.first.id);

    /// A note with [title] and a block per line, saved as the editor saves it.
    Future<NoteDoc> write(Place p, String title, [List<String> lines = const []]) async {
      final d = NoteDoc.fresh(
        id: AppRepository.newId(),
        accountId: p.accountId!,
        categoryId: p.categoryId,
        newId: AppRepository.newId,
      );
      d.setTitle(title);
      if (lines.isNotEmpty) d.paste(0, 0, 0, lines.join('\n'));
      final (stamps, stamp) = await app.saveDoc(d.takeSave()!);
      d.saved(stamps, stamp);
      return d;
    }

    Future<Note> note(NoteDoc d) async => (await app.notes.note(d.id))!;

    test('a title and three lines, written and read back: one note, three blocks, in order', () async {
      final d = await write(myNotes(), 'Shopping', ['milk', 'bread', 'eggs']);
      final rows = await app.notes.blocks(d.id);
      expect([for (final b in rows) b.text], ['milk', 'bread', 'eggs']);
      final page = await app.notes.inPlace(myNotes());
      expect(page.total, 1);
      expect(page.items.single.note.title, 'Shopping');
      expect([for (final l in page.items.single.lines) l.text], ['milk', 'bread', 'eggs']);
      // An empty note is never kept.
      expect(NoteDoc.fresh(id: 'x', accountId: myNotes().accountId!, newId: newId).takeSave(), isNull);
    });

    test(
      'a note in Work > Meetings is there and nowhere else, moved it is only in Ideas, and Work counts it both times',
      () async {
        final work = await app.addCategory(home, name: 'Work');
        final meetings = await app.addCategory(work, name: 'Meetings');
        final ideas = await app.addCategory(work, name: 'Ideas');
        final d = await write(meetings, 'Agenda');

        expect((await app.notes.inPlace(meetings)).total, 1);
        expect((await app.notes.inPlace(work)).total, 0);
        expect(app.noteCount(work), 1);
        expect(app.noteCount(meetings), 1);
        expect(app.noteCount(ideas), 0);

        await app.moveNote(await note(d), ideas);
        expect((await app.notes.inPlace(meetings)).total, 0);
        expect((await app.notes.inPlace(ideas)).total, 1);
        expect(app.noteCount(work), 1);
        expect(app.noteCount(meetings), 0);
      },
    );

    test('250 notes are three pages, pinned ones on page 1, and 5,000 open as fast as 50', () async {
      final big = await app.addCategory(home, name: 'Big');
      final small = await app.addCategory(home, name: 'Small');
      final db = app.repo.db;
      Future<void> many(Place p, int n, {int pinned = 0}) async {
        final batch = db.batch();
        final now = isoNow();
        for (var i = 0; i < n; i++) {
          final id = AppRepository.newId();
          batch.insert('notes', {
            'id': id,
            'account_id': p.accountId,
            'category_id': p.categoryId,
            'title': 'Note $i',
            'pinned': i >= n - pinned ? 1 : 0,
            'position': i.toDouble(),
            'edited_at': now,
            'created_at': now,
            'updated_at': now,
          });
          batch.insert('note_blocks', {
            'id': AppRepository.newId(),
            'account_id': p.accountId,
            'note_id': id,
            'text': 'line of $i',
            'position': 1,
            'created_at': now,
            'updated_at': now,
          });
        }
        await batch.commit(noResult: true);
      }

      final mid = await app.addCategory(big, name: 'Mid');
      await many(mid, 250, pinned: 3);
      final first = await app.notes.inPlace(mid);
      expect(first.pages, 3);
      expect(first.items.take(3).every((i) => i.note.pinned), isTrue);
      final second = await app.notes.inPlace(mid, page: 2);
      expect((second.first, second.last, second.total), (101, 200, 250));
      expect(second.items.any((i) => i.note.pinned), isFalse);
      expect((await app.notes.inPlace(mid, page: 3)).items, hasLength(50));
      // A page past the end is the last page.
      expect((await app.notes.inPlace(mid, page: 9)).page, 3);

      await many(big, 5000);
      await many(small, 50);
      await app.notesChanged();
      expect(app.noteCount(big), 5250);

      Future<int> time(Place p) async {
        final clock = Stopwatch()..start();
        for (var i = 0; i < 5; i++) {
          await app.notes.inPlace(p);
        }
        return clock.elapsedMicroseconds;
      }

      await time(big);
      await time(small);
      final bigTime = await time(big);
      final smallTime = await time(small);
      expect(bigTime, lessThan(smallTime * 3 + 20000), reason: 'big $bigTime us, small $smallTime us');
    });

    test('the search box looks where it is, or everywhere, and finds Urdu', () async {
      final work = await app.addCategory(home, name: 'Work');
      final meetings = await app.addCategory(work, name: 'Meetings');
      await write(meetings, 'Budget review', ['Bring the numbers']);
      await write(myNotes(), 'Budget at home', ['numbers for the house']);
      await write(myNotes(), 'کل ملاقات', ['بجٹ پر بات ہوگی']);

      List<String> found(NotePage p) => [for (final i in p.items) i.note.title]..sort();
      expect(found(await app.notes.search(work, 'budget numbers')), ['Budget review']);
      expect(found(await app.notes.search(home, 'BUDGET numbers')), ['Budget at home', 'Budget review']);
      expect(found(await app.notes.search(work, 'budget house')), isEmpty);
      expect(found(await app.notes.search(home, 'بجٹ')), ['کل ملاقات']);

      // What is in the trash is found nowhere, and comes back when restored.
      await app.trash(meetings);
      expect(found(await app.notes.search(home, 'budget')), ['Budget at home']);
      expect(app.noteCount(work), 0);
      await app.restore(meetings);
      expect(found(await app.notes.search(home, 'budget')), ['Budget at home', 'Budget review']);
    });

    test('a deleted note has 30 days, restores with every block, and after them is gone with its words', () async {
      final work = await app.addCategory(home, name: 'Work');
      final meetings = await app.addCategory(work, name: 'Meetings');
      final d = await write(meetings, 'Minutes', ['one', 'two']);
      await app.trashNote(await note(d));
      final trashed = await app.notes.trashed();
      expect(trashed.items.single.note.id, d.id);
      expect(NoteRepository.daysLeft(trashed.items.single.note.trashedAt!), 30);
      expect((await app.notes.inPlace(meetings)).total, 0);

      // Its category went meanwhile: it comes back to the nearest one above.
      await app.trash(meetings);
      await app.restoreNote(await note(d));
      expect((await note(d)).categoryId, isNull);
      expect([for (final b in await app.notes.blocks(d.id)) b.text], ['one', 'two']);
      await app.restore(meetings);

      final db = app.repo.db;
      final long = DateTime.now().subtract(const Duration(days: 30));
      await app.trashNote(await note(d));
      await db.update('notes', {'trashed_at': toIso(long)}, where: 'id = ?', whereArgs: [d.id]);
      await app.purgeExpired();
      final gone = await note(d);
      expect(gone.deletedAt, isNotNull);
      expect(gone.title, '');
      final blocks = await app.notes.blocks(d.id, removed: true);
      expect(blocks.every((b) => b.text.isEmpty && b.deletedAt != null), isTrue);
      expect((await app.notes.trashed()).total, 0);
      // The empty rows wait to tell the other devices.
      final queued = await db.query('sync_outbox', where: 'row_id = ?', whereArgs: [d.id]);
      expect(queued, hasLength(1));
    });

    test(
      'a category deleted with notes is one entry, hides them all, restores whole, and its days run out whole',
      () async {
        final work = await app.addCategory(home, name: 'Work');
        final meetings = await app.addCategory(work, name: 'Meetings');
        final weekly = await app.addCategory(meetings, name: 'Weekly');
        for (var i = 0; i < 11; i++) {
          await write(meetings, 'Meeting $i');
        }
        await write(weekly, 'Monday');
        expect(await app.notesGoingWith(meetings), 12);

        await app.trash(meetings);
        final entries = await app.trashedCategories();
        expect(entries.single.name, 'Meetings');
        expect((entries.single.subCategories, entries.single.notes), (1, 12));
        expect(entries.single.from, 'Work');
        expect((await app.notes.search(home, 'meeting')).total, 0);
        expect(app.noteCount(work), 0);

        await app.restoreCategory(meetings);
        expect((await app.notes.inPlace(meetings)).total, 11);
        expect((await app.notes.inPlace(weekly)).total, 1);
        expect(await app.trashedCategories(), isEmpty);

        await app.trash(meetings);
        final db = app.repo.db;
        await db.update(
          'categories',
          {'trashed_at': toIso(DateTime.now().subtract(const Duration(days: 31)))},
          where: 'id = ?',
          whereArgs: [meetings.categoryId],
        );
        await app.load();
        final left = await db.query('notes', where: "deleted_at IS NULL AND title LIKE 'Meeting%'");
        expect(left, isEmpty);
        final rows = await db.query(
          'categories',
          where: 'id IN (?, ?)',
          whereArgs: [meetings.categoryId, weekly.categoryId],
        );
        expect(rows.every((r) => r['deleted_at'] != null && r['name'] == ''), isTrue);
        expect(app.tree.contains(work), isTrue);
      },
    );

    test('a sub-category restored after its parent went for good sits in the top category', () async {
      final work = await app.addCategory(home, name: 'Work');
      final meetings = await app.addCategory(work, name: 'Meetings');
      final weekly = await app.addCategory(meetings, name: 'Weekly');
      await app.trash(weekly);
      await app.trash(meetings);
      await app.deleteCategoryForever(meetings);
      // Weekly was under Meetings, so it went with it.
      expect(await app.trashedCategories(), isEmpty);

      final ideas = await app.addCategory(work, name: 'Ideas');
      final later = await app.addCategory(ideas, name: 'Later');
      await app.trash(later);
      await app.repo.db.update('categories', {'deleted_at': isoNow()}, where: 'id = ?', whereArgs: [ideas.categoryId]);
      await app.reload();
      await app.restoreCategory(later);
      expect(app.tree.parentOf(later), work);
      expect(app.tree.contains(weekly), isFalse);
    });
  });

  test('a version 1 database, and a backup made from it, come through the upgrade unchanged', () async {
    final folder = Directory.systemTemp.createTempSync('keepflow_upgrade');
    addTearDown(() => folder.delete(recursive: true));
    final path = '${folder.path}/keepflow.db';
    SharedPreferences.setMockInitialValues({});
    final settings = SettingsController(await SharedPreferences.getInstance());

    var db = await AppDatabase.openWith(databaseFactoryFfi, path, upTo: 1);
    var app = AppController(AppRepository(db, Actor(settings.userId, 'Ali')), settings);
    await app.repo.createAccount('My notes');
    final work = await app.repo.createAccount('Work');
    await app.repo.createCategory(Place.top(work.id), name: 'کام', position: 1);
    // What a backup from version 1 held: the shell's tables, no notes.
    final before = {
      for (final t in ['accounts', 'account_members', 'categories']) t: await db.query(t),
    };
    final backup = {...before};
    await db.close();

    db = await AppDatabase.openWith(databaseFactoryFfi, path);
    expect(await db.getVersion(), AppDatabase.version);
    for (final t in before.keys) {
      expect(await db.query(t), before[t], reason: t);
    }
    app = AppController(AppRepository(db, Actor(settings.userId, 'Ali')), settings);
    await app.load();
    expect([for (final a in app.accounts) a.name], ['My notes', 'Work']);
    expect(app.tree.children(Place.top(work.id)).single.name, 'کام');

    // Notes are written and queued like everything else.
    final d = NoteDoc.fresh(id: AppRepository.newId(), accountId: work.id, newId: AppRepository.newId)
      ..setTitle('First');
    await app.saveDoc(d.takeSave()!);
    expect(await db.query('sync_outbox', where: "tbl = 'notes'"), hasLength(1));
    expect(await db.query('sync_outbox', where: "tbl = 'note_blocks'"), hasLength(1));

    // The old backup has no notes in it and still restores.
    await app.repo.restore(backup);
    await app.reload();
    expect([for (final a in app.accounts) a.name], ['My notes', 'Work']);
    expect(await db.query('notes'), isEmpty);
    await db.close();
  });
}
