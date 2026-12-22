import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:keepflow/data/db/app_database.dart';
import 'package:keepflow/data/models/models.dart';
import 'package:keepflow/data/repositories/activity_repository.dart';
import 'package:keepflow/data/repositories/app_repository.dart';
import 'package:keepflow/state/app_controller.dart';
import 'package:keepflow/state/note_doc.dart';
import 'package:keepflow/state/settings_controller.dart';
import 'package:keepflow/state/versions.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'settle.dart';

void main() {
  sqfliteFfiInit();

  late Directory folder;
  late SettingsController settings;
  late AppController app;
  late Place top;
  var ids = 0;
  String newId() => 'id-${++ids}';

  Future<AppController> open({int upTo = AppDatabase.version}) async {
    final db = await AppDatabase.openWith(databaseFactoryFfi, '${folder.path}/keepflow.db', upTo: upTo);
    final a = AppController(AppRepository(db, Actor(settings.userId, 'Ali')), settings);
    await a.load();
    return a;
  }

  setUp(() async {
    folder = Directory.systemTemp.createTempSync('keepflow_history');
    SharedPreferences.setMockInitialValues({});
    settings = SettingsController(await SharedPreferences.getInstance());
    app = await open();
    top = Place.top(app.accounts.first.id);
  });

  tearDown(() async {
    await app.repo.db.close();
    folder.deleteSync(recursive: true);
  });

  Future<NoteDoc> load(String id) async =>
      NoteDoc.load((await app.notes.note(id))!, await app.notes.blocks(id), newId: newId);

  /// A note of [lines], written as a new note is.
  Future<String> write(String title, List<String> lines, {String kind = BlockKind.text}) async {
    final id = app.startNote();
    final doc = NoteDoc.fresh(id: id, accountId: top.accountId!, newId: newId)..setTitle(title);
    doc.setText(0, lines.first);
    doc.setKind(0, kind);
    for (final l in lines.skip(1)) {
      doc.insert(doc.blocks.length, text: l, kind: kind);
    }
    final (stamps, stamp) = await app.saveDoc(doc.takeSave()!);
    doc.saved(stamps, stamp);
    return id;
  }

  /// One sitting: the note is opened, [change] is made in it, and it is closed.
  Future<void> sit(String id, void Function(NoteDoc doc) change, {bool sitting = true}) async {
    final doc = await load(id);
    change(doc);
    final save = doc.takeSave();
    if (save != null) await app.saveDoc(save, sitting: sitting);
  }

  Future<List<String>> lines(String id) async => [for (final b in await app.notes.blocks(id)) b.text];

  Future<List<NoteVersion>> history(String id) async => [
    for (final h in await app.notes.versions.ofNote(id)) (await app.notes.versions.find(h.id))!,
  ];

  /// As if every version of the note had been kept [ago] earlier.
  Future<void> age(String id, Duration ago) async {
    for (final r in await app.repo.db.query('note_versions', where: 'note_id = ?', whereArgs: [id])) {
      await app.repo.db.update(
        'note_versions',
        {'made_at': toIso(DateTime.parse(r['made_at'] as String).subtract(ago))},
        where: 'id = ?',
        whereArgs: [r['id']],
      );
    }
    await app.repo.db.rawUpdate('UPDATE notes SET created_at = ? WHERE id = ?', [
      toIso(DateTime.now().subtract(ago + const Duration(days: 1))),
      id,
    ]);
  }

  group('when a version is kept', () {
    test('a note changed on Monday and on Tuesday shows both earlier versions; Monday\'s is put back, and '
        'putting back is undone from History', () async {
      final id = await write('Plan', ['First draft']);
      await age(id, Duration.zero);
      expect(await history(id), isEmpty, reason: 'a new note has said nothing before');

      await sit(id, (d) => d.setText(0, 'Monday words'));
      await age(id, const Duration(days: 1));
      await sit(id, (d) {
        d.setText(0, 'Tuesday words');
        d.setTitle('Plan B');
      });

      final versions = await history(id);
      expect([for (final v in versions) v.lines.single.text], ['Monday words', 'First draft']);
      expect([for (final v in versions) v.title], ['Plan', 'Plan']);
      expect(versions.every((v) => v.madeBy == settings.userId && v.reason == VersionReason.edit), isTrue);

      expect(await app.putVersionBack(versions.first.id), isTrue);
      expect(await lines(id), ['Monday words']);
      expect((await app.notes.note(id))!.title, 'Plan');

      final after = await history(id);
      expect(after.first.reason, VersionReason.restore);
      expect(after.first.lines.single.text, 'Tuesday words');
      expect(await app.putVersionBack(after.first.id), isTrue);
      expect(await lines(id), ['Tuesday words']);
      expect((await app.notes.note(id))!.title, 'Plan B');
    });

    test('one person who keeps writing gets one version every ten minutes at most; a tick on a card counts too', () async {
      final id = await write('List', ['Milk', 'Tea'], kind: BlockKind.check);
      // Begun a moment ago by this person: its first words are no version.
      await sit(id, (d) => d.setText(0, 'Milk, 2 l'), sitting: false);
      expect(await history(id), isEmpty);

      await age(id, Duration.zero);
      await sit(id, (d) => d.setText(0, 'Oat milk'));
      for (var i = 0; i < 5; i++) {
        await sit(id, (d) => d.setText(1, 'Tea $i'), sitting: false);
      }
      final block = (await app.notes.blocks(id)).first.id;
      await app.tickItem(id, block);
      expect((await history(id)).map((v) => v.lines.first.text), ['Milk, 2 l']);

      await age(id, const Duration(minutes: 11));
      await app.tickItem(id, block);
      final versions = await history(id);
      expect(versions, hasLength(2));
      expect(versions.first.lines.first.checked, isTrue, reason: 'as it was before the second tick');
      expect(versions.first.lines.map((l) => l.text), ['Oat milk', 'Tea 4']);
    });

    test('putting back keeps a line\'s row, brings back lines taken out, and leaves out a file that is gone', () async {
      final id = await write('Trip', ['Passport', 'Tickets', 'Camera']);
      await age(id, Duration.zero);
      final rows = await app.notes.blocks(id);
      await app.repo.db.insert('note_files', {
        'id': 'gone-file',
        'account_id': top.accountId,
        'note_id': id,
        'block_id': 'picture',
        'kind': BlockKind.image,
        'created_at': isoNow(),
        'updated_at': isoNow(),
      });
      await sit(id, (d) => d.insertAttached(2, NoteDoc.below, id: 'picture', kind: BlockKind.image));
      await age(id, const Duration(hours: 1));
      await sit(id, (d) {
        d.removeWhere({rows[1].id, 'picture'});
        d.setText(0, 'Passport and visa');
        d.move(1, 0);
      });
      expect((await lines(id)).where((l) => l.isNotEmpty), ['Camera', 'Passport and visa']);
      await app.notes.files.remove('gone-file');

      final withPicture = (await history(id)).first;
      expect(withPicture.lines.map((l) => l.kind), contains(BlockKind.image));
      expect(withPicture.lines.firstWhere((l) => l.isAttached).file, 'gone-file');
      expect(await app.filesOf(withPicture), isEmpty);
      expect(await app.putVersionBack(withPicture.id), isTrue);

      final back = await app.notes.blocks(id);
      expect(back.where((b) => b.text.isNotEmpty).map((b) => b.text), ['Passport', 'Tickets', 'Camera']);
      expect(back.take(3).map((b) => b.id), rows.map((b) => b.id), reason: 'each line is the row it was');
      expect(back.any((b) => b.kind == BlockKind.image), isFalse);
    });

    test('a note deleted forever takes its versions with it, and a viewer reads History but puts nothing back', () async {
      final id = await write('Secret', ['The words']);
      await age(id, Duration.zero);
      await sit(id, (d) => d.setText(0, 'Other words'));
      final version = (await history(id)).single;

      await app.repo.db.update('accounts', {'role': 'viewer'});
      await app.reload();
      expect((await history(id)).single.lines.single.text, 'The words');
      expect(await app.putVersionBack(version.id), isFalse);
      expect(await lines(id), ['Other words']);

      await app.repo.db.update('accounts', {'role': 'owner'});
      await app.reload();
      await app.deleteNoteForever((await app.notes.note(id))!);
      expect(await history(id), isEmpty);
      final row = (await app.repo.db.query('note_versions')).single;
      expect([row['title'], row['content']], ['', '']);
      expect(row['deleted_at'], isNotNull);
    });
  });

  group('how long', () {
    test('sixty versions over two years thin to the schedule, and never more than fifty', () {
      final now = DateTime.utc(2026, 12, 22, 12);
      final versions = <(String, DateTime, bool)>[
        // Today: all stay.
        for (var i = 0; i < 6; i++) ('today-$i', now.subtract(Duration(hours: i * 3)), false),
        // Three a day for five days last week: one a day stays.
        for (var d = 2; d < 7; d++)
          for (var i = 0; i < 3; i++) ('day-$d-$i', now.subtract(Duration(days: d, hours: i * 2)), false),
        // Two in each of twelve weeks of the spring: one a week stays.
        for (var w = 0; w < 12; w++)
          for (var i = 0; i < 2; i++) ('week-$w-$i', DateTime.utc(2026, 3, 2 + w * 7 + i, 9), false),
        // The year before: none stays.
        for (var i = 0; i < 15; i++) ('old-$i', DateTime.utc(2025, 1 + i % 11, 3), false),
      ];
      expect(versions, hasLength(60));
      final gone = Keeping.thin(versions, now);
      final kept = [for (final v in versions) if (!gone.contains(v.$1)) v.$1];
      expect(kept.where((id) => id.startsWith('today')), hasLength(6));
      expect(kept.where((id) => id.startsWith('day')), ['day-2-0', 'day-3-0', 'day-4-0', 'day-5-0', 'day-6-0']);
      expect(kept.where((id) => id.startsWith('week')), [for (var w = 0; w < 12; w++) 'week-$w-1']);
      expect(kept.where((id) => id.startsWith('old')), isEmpty);

      // The words that lost a conflict are not thinned out by an edit of the same day.
      final day = now.subtract(const Duration(days: 3));
      expect(Keeping.thin([('edit', day, false), ('conflict', day.subtract(const Duration(hours: 1)), true)], now), isEmpty);

      // A year of writing every day: the oldest go first, and fifty stay.
      final busy = [for (var i = 0; i < 3000; i++) ('v$i', now.subtract(Duration(hours: 3 * i)), false)];
      final thinned = Keeping.thin(busy, now);
      final left = busy.where((v) => !thinned.contains(v.$1)).toList();
      expect(left, hasLength(Keeping.most));
      expect(left.first.$1, 'v0');
      // Thinning again changes nothing: what stays today is what another device keeps too.
      expect(Keeping.thin(left, now), isEmpty);
    });

    test('a version thinned out is gone for good: only its empty row stays', () async {
      final id = await write('Old', ['One']);
      await age(id, Duration.zero);
      await sit(id, (d) => d.setText(0, 'Two'));
      await age(id, const Duration(days: 3));
      await sit(id, (d) => d.setText(0, 'Three'));
      await age(id, const Duration(days: 3, hours: 1));
      expect((await history(id)).map((v) => v.lines.single.text), ['Two', 'One']);

      // Both are of one day of last week now, so the later one stays.
      final at = DateTime.parse((await app.repo.db.query('note_versions', orderBy: 'made_at')).first['made_at'] as String);
      await app.repo.db.update('note_versions', {'made_at': toIso(DateTime.utc(at.year, at.month, at.day, 10))});
      await app.repo.db.rawUpdate(
        "UPDATE note_versions SET made_at = ? WHERE content LIKE '%Two%'",
        [toIso(DateTime.utc(at.year, at.month, at.day, 11))],
      );
      await app.thinHistory();
      expect((await history(id)).map((v) => v.lines.single.text), ['Two']);
      final gone = (await app.repo.db.query('note_versions', where: 'deleted_at IS NOT NULL')).single;
      expect([gone['title'], gone['content']], ['', '']);
    });
  });

  group('what changed', () {
    test('a line added, a line removed and two words changed, in any script', () {
      VersionLine l(String id, String text) => VersionLine(id: id, text: text);
      final was = [l('a', 'Buy milk and bread today'), l('b', 'Call the bank'), l('c', 'پہلی سطر یہاں ہے')];
      final now = [l('a', 'Buy oat milk and rolls today'), l('c', 'پہلی سطر وہاں ہے'), l('d', 'Book the flight')];
      final changes = lineChanges(was, now);
      expect(changes.map((c) => c.change), [Change.changed, Change.removed, Change.changed, Change.added]);
      expect(changes[0].words.map((w) => '$w'), [
        'same:Buy ',
        'added:oat ',
        'same:milk and ',
        'removed:bread',
        'added:rolls',
        'same: today',
      ]);
      expect(changes[1].was!.text, 'Call the bank');
      expect(changes[2].words.where((w) => w.change != Change.same).map((w) => '$w'), ['removed:یہاں', 'added:وہاں']);
      expect(changes[3].now!.text, 'Book the flight');

      // Lines with no id (an import) are matched by their words.
      final plain = lineChanges(
        const [VersionLine(text: 'One'), VersionLine(text: 'Two apples'), VersionLine(text: 'Three')],
        const [VersionLine(text: 'One'), VersionLine(text: 'Two pears'), VersionLine(text: 'Three'), VersionLine(text: 'Four')],
      );
      expect(plain.map((c) => c.change), [Change.same, Change.changed, Change.same, Change.added]);
      expect(lineChanges(was, was).every((c) => c.change == Change.same), isTrue);
      // A tick, a kind or a depth that differs is a change too, though no word did.
      final ticked = lineChanges(
        const [VersionLine(id: 'a', kind: BlockKind.check, text: 'Milk'), VersionLine(id: 'b', text: 'Tea')],
        const [VersionLine(id: 'a', kind: BlockKind.check, text: 'Milk', checked: true), VersionLine(id: 'b', text: 'Tea')],
      );
      expect(ticked.map((c) => (c.change, c.since)), [(Change.changed, 'ticked since'), (Change.same, '')]);
      // What cannot be read holds no line, and never throws.
      expect(VersionLine.decode('not json'), isEmpty);
      final round = VersionLine.decode(VersionLine.encode([
        const VersionLine(id: 'x', kind: BlockKind.check, text: 'تیار 😀', marks: '[]', checked: true, indent: 2),
        const VersionLine(id: 'y', kind: BlockKind.image, text: 'A caption', file: 'f1'),
      ]));
      expect([round[0].text, round[0].checked, round[0].indent, round[1].file], ['تیار 😀', true, 2, 'f1']);
    });
  });

  group('undo while writing', () {
    late NoteDoc doc;
    late UndoStack steps;
    late DocState base;
    var clock = DateTime(2026, 12, 22, 9);

    /// One thing the person did, as the editor records it.
    void did(void Function() change, {String tag = '', Duration after = const Duration(seconds: 5)}) {
      change();
      clock = clock.add(after);
      final step = doc.since(base, tag: tag, at: clock);
      if (step != null) steps.add(step);
      base = doc.state;
    }

    /// Ctrl+Z and Ctrl+Y, as the editor makes them: what they change is no step of its own.
    Undone? undo() {
      final done = steps.undo(doc);
      base = doc.state;
      return done;
    }

    Undone? redo() {
      final done = steps.redo(doc);
      base = doc.state;
      return done;
    }

    List<String> shown() => [for (final b in doc.blocks) '${b.isItem ? (b.checked ? '[x] ' : '[ ] ') : ''}${b.text}'];

    setUp(() async {
      final id = await write('Shop', ['Milk', 'Tea', 'Rice', 'Salt'], kind: BlockKind.check);
      doc = await load(id);
      steps = UndoStack();
      base = doc.state;
    });

    test('Delete ticked comes back in place and goes again; a split, a join, a move, a tick and a format each '
        'are one step', () {
      did(() => doc.tick(1));
      did(() => doc.tick(3));
      did(() => doc.removeTicked());
      expect(shown(), ['[ ] Milk', '[ ] Rice']);

      expect(undo(), isNotNull);
      expect(shown(), ['[ ] Milk', '[x] Tea', '[ ] Rice', '[x] Salt']);
      expect(redo(), isNotNull);
      expect(shown(), ['[ ] Milk', '[ ] Rice']);
      undo();
      undo();
      expect(shown(), ['[ ] Milk', '[x] Tea', '[ ] Rice', '[ ] Salt']);

      did(() => doc.split(0, 2));
      expect(shown().take(2), ['[ ] Mi', '[ ] lk']);
      expect(undo()!.caret, const Caret(0, 2));
      expect(shown().first, '[ ] Milk');
      expect(redo()!.caret, const Caret(1, 0));
      did(() => doc.join(1));
      expect(shown().first, '[ ] Milk');
      expect(undo()!.caret, const Caret(1, 0));
      undo();

      did(() => doc.moveUnit(2, up: true));
      expect(shown(), ['[ ] Milk', '[ ] Rice', '[x] Tea', '[ ] Salt']);
      undo();
      expect(shown(), ['[ ] Milk', '[x] Tea', '[ ] Rice', '[ ] Salt']);

      did(() => doc.setMarked(0, doc.blocks[0].marked.add('bold', 0, 4)));
      expect(doc.blocks[0].marks, isNotNull);
      undo();
      expect(doc.blocks[0].marks, isNull);
      redo();
      expect(doc.blocks[0].marks, isNotNull);
    });

    test('a run of typing is one step, a pause starts another, and the title is undone too', () {
      for (final text in ['Milk ', 'Milk 2', 'Milk 2 ', 'Milk 2 l']) {
        did(() => doc.setText(0, text), tag: UndoStep.typing, after: const Duration(milliseconds: 200));
      }
      did(() => doc.setText(0, 'Milk 2 litres'), tag: UndoStep.typing, after: const Duration(seconds: 3));
      did(() => doc.setTitle('Shopping'), tag: UndoStep.typing);

      expect(undo()!.titleAt, 4);
      expect(doc.title, 'Shop');
      expect(undo()!.caret, const Caret(0, 8));
      expect(doc.blocks[0].text, 'Milk 2 l');
      expect(undo()!.caret, const Caret(0, 4));
      expect(doc.blocks[0].text, 'Milk');
      expect(steps.canUndo, isFalse);
      expect(redo()!.caret, const Caret(0, 8));
      // Something new after an undo: what was taken back cannot be made again.
      did(() => doc.setText(1, 'Green tea'), tag: UndoStep.typing);
      expect(steps.canRedo, isFalse);
    });

    test('undo does not undo what another person changed in the meantime', () async {
      did(() => doc.setText(0, 'Oat milk'), tag: UndoStep.typing);
      did(() => doc.tick(2));

      // Sara rewrites the line Ali ticked, takes one out and adds one; it comes by sync.
      final rows = await app.notes.blocks(doc.id);
      final later = toIso(DateTime.now().add(const Duration(minutes: 1)));
      Block theirs(Block b, {String? text, String? deletedAt}) => Block(
        id: b.id,
        accountId: b.accountId,
        noteId: b.noteId,
        kind: b.kind,
        text: text ?? b.text,
        checked: b.checked,
        indent: b.indent,
        position: b.position,
        createdAt: b.createdAt,
        updatedAt: later,
        deletedAt: deletedAt,
      );
      final added = Block(
        id: 'saras',
        accountId: rows[0].accountId,
        noteId: doc.id,
        kind: BlockKind.check,
        text: 'Sugar',
        position: 9,
        createdAt: later,
        updatedAt: later,
      );
      doc.merge(null, [theirs(rows[2], text: 'Brown rice'), theirs(rows[3], deletedAt: later), added]);
      base = doc.state;
      expect(shown(), ['[ ] Oat milk', '[ ] Tea', '[ ] Brown rice', '[ ] Sugar']);

      // The tick came back unticked from Sara; Ali's undo of his tick has nothing left to take back.
      expect(undo(), isNotNull);
      expect(shown(), ['[ ] Milk', '[ ] Tea', '[ ] Brown rice', '[ ] Sugar']);
      expect(undo(), isNull);
      expect(redo(), isNotNull);
      expect(shown(), ['[ ] Oat milk', '[ ] Tea', '[ ] Brown rice', '[ ] Sugar']);
    });
  });

  group('who did what', () {
    test('a shared category tells what was done, with titles and never a note\'s words', () async {
      final quiet = await write('Mine alone', ['Nothing to tell']);
      await app.trashNote((await app.notes.note(quiet))!);
      expect(await app.activity(top.accountId!), isEmpty, reason: 'a category of one person keeps no log');

      await app.repo.db.update('accounts', {'is_shared': 1});
      await app.reload();
      final sub = await app.addCategory(top, name: 'Meetings');
      final id = await write('Budget', ['The secret number is 42']);
      await age(id, Duration.zero);
      await sit(id, (d) => d.setText(0, 'The secret number is 43'));
      final note = (await app.notes.note(id))!;
      await app.moveNote(note, sub);
      await app.archiveNote(note, true);
      final undo = await app.trashNotes([id]);
      await app.undoMany(undo);
      await app.deleteNoteForever(note);

      final entries = await app.activity(top.accountId!);
      expect(entries.map((e) => e.verb).toList().reversed, [
        Verb.made,
        Verb.made,
        Verb.changed,
        Verb.moved,
        Verb.archived,
        Verb.deleted,
        Verb.restored,
        Verb.purged,
      ]);
      expect(entries.last.name, 'Meetings');
      expect(entries.first.gone, isTrue);
      expect(entries.every((e) => e.madeBy == settings.userId), isTrue);
      expect((await app.namesIn(top.accountId!))[settings.userId], 'You');
      final stored = (await app.repo.db.query('activity')).map((r) => r.values.join(' ')).join('\n');
      expect(stored, isNot(contains('secret')));
      expect(stored, isNot(contains('Budget')));
    });
  });

  group('the upgrade', () {
    test('a version 7 database comes through as it was, its backup restores, and a line keeps the stamp it '
        'started from', () async {
      await app.repo.db.close();
      folder.deleteSync(recursive: true);
      folder = Directory.systemTemp.createTempSync('keepflow_history');
      final db = await AppDatabase.openWith(databaseFactoryFfi, '${folder.path}/keepflow.db', upTo: 7);
      final repo = AppRepository(db, Actor(settings.userId, 'Ali'));
      final account = await repo.createAccount('Work');
      await db.insert('notes', {
        'id': 'n1',
        'account_id': account.id,
        'title': 'Written in Phase 8',
        'edited_at': isoNow(),
        'created_at': '2026-12-01T10:00:00.000Z',
        'updated_at': '2026-12-01T10:00:00.000Z',
      });
      await db.insert('note_blocks', {
        'id': 'b1',
        'account_id': account.id,
        'note_id': 'n1',
        'text': 'پہلی سطر',
        'created_at': '2026-12-01T10:00:00.000Z',
        'updated_at': '2026-12-01T10:00:00.000Z',
      });
      final old = [...AppRepository.backupTables]..removeWhere(const {'note_versions', 'activity'}.contains);
      final before = {for (final t in old) t: await db.query(t)};
      await db.delete('sync_outbox');
      await db.close();

      app = await open();
      top = Place.top(account.id);
      expect(await app.repo.db.getVersion(), AppDatabase.version);
      for (final t in old) {
        expect(withoutLater(t, await app.repo.db.query(t)), withoutLater(t, before[t]!), reason: t);
      }
      await sit('n1', (d) => d.setText(0, 'دوسری سطر'));
      await sit('n1', (d) => d.setText(0, 'تیسری سطر'));
      final queued = (await app.repo.db.query('sync_outbox', where: "tbl = 'note_blocks'")).single;
      expect(queued['base'], '2026-12-01T10:00:00.000Z', reason: 'what the cloud had when this device began');
      expect((await history('n1')).last.lines.single.text, 'پہلی سطر');

      final backup = await app.repo.dump();
      expect(backup['note_versions'], hasLength(2));
      await app.repo.restore(before);
      expect(await app.repo.db.query('note_versions'), isEmpty);
      expect(await lines('n1'), ['پہلی سطر']);
      await app.repo.restore(backup);
      await app.reload();
      expect(await lines('n1'), ['تیسری سطر']);
      expect((await history('n1')).map((v) => v.lines.single.text), ['دوسری سطر', 'پہلی سطر']);
    });
  });
}
