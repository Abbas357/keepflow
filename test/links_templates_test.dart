import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart' show XFile;
import 'package:keepflow/core/routing/app_router.dart';
import 'package:keepflow/data/db/app_database.dart';
import 'package:keepflow/data/files/file_store_io.dart';
import 'package:keepflow/data/models/models.dart';
import 'package:keepflow/data/repositories/app_repository.dart';
import 'package:keepflow/data/repositories/link_repository.dart';
import 'package:keepflow/data/repositories/version_repository.dart';
import 'package:keepflow/services/capture.dart';
import 'package:keepflow/services/exporter.dart';
import 'package:keepflow/services/files.dart';
import 'package:keepflow/services/importer.dart';
import 'package:keepflow/services/picked_files.dart';
import 'package:keepflow/state/app_controller.dart';
import 'package:keepflow/state/marked_text.dart';
import 'package:keepflow/state/note_counts.dart';
import 'package:keepflow/state/note_doc.dart';
import 'package:keepflow/state/search.dart';
import 'package:keepflow/state/settings_controller.dart';
import 'package:keepflow/state/shared_words.dart';
import 'package:keepflow/state/starter_templates.dart';
import 'package:keepflow/ui/notes/link_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// A link to note [id] under [words], in a line.
MarkedText linkTo(String before, String words, String id, [String after = '']) {
  final a = MarkedText(before).length;
  return MarkedText('$before$words$after').add(MarkKind.note, a, a + MarkedText(words).length, id);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  late Directory folder;
  late SettingsController settings;
  late AppController app;
  late Files files;
  late Place top;

  setUp(() async {
    folder = Directory.systemTemp.createTempSync('keepflow_links');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => folder.path,
    );
    SharedPreferences.setMockInitialValues({'onboarded': true, 'profile_name': 'Ali'});
    settings = SettingsController(await SharedPreferences.getInstance());
    final db = await AppDatabase.openWith(databaseFactoryFfi, '${folder.path}/keepflow.db');
    app = AppController(AppRepository(db, Actor(settings.userId, 'Ali')), settings);
    await app.load();
    files = Files(app, store: () async => FolderFileStore(Directory('${folder.path}/files')));
    await files.open();
    top = Place.top(app.accounts.single.id);
  });
  tearDown(() async {
    files.dispose();
    await app.repo.db.close();
    await folder.delete(recursive: true);
  });

  Future<Note> write(String title, List<Object> lines, {Place? at}) async {
    final p = at ?? top;
    final doc = NoteDoc.fresh(
      id: AppRepository.newId(),
      accountId: p.accountId!,
      categoryId: p.categoryId,
      newId: AppRepository.newId,
    )..setTitle(title);
    for (final (i, l) in lines.indexed) {
      if (i > 0) doc.insert(i);
      l is MarkedText ? doc.setMarked(i, l) : doc.setText(i, l as String);
    }
    await app.saveDoc(doc.takeSave()!);
    return (await app.notes.note(doc.id))!;
  }

  Future<List<String>> texts(String id) async => [for (final b in await app.notes.blocks(id)) b.text];
  Future<Mark> link(String id) async => [
    for (final b in await app.notes.blocks(id)) ...MarkedText.parse(b.text, b.marks).noteLinks,
  ].single;
  Future<List<String>> from(String id) async => [for (final n in await app.notes.links.to(id)) n.title];

  group('links', () {
    test('a link shows the title its note has now, in the note, on its card and in a search', () async {
      final trip = await write('Trip plan', ['Boat at nine']);
      final a = await write('Packing', [linkTo('see ', 'Trip plan', trip.id, ' first')]);
      final b = await write('Money', ['words', linkTo('', 'Trip plan', trip.id)]);
      expect(await texts(a.id), ['see Trip plan first']);
      expect(await from(trip.id), ['Money', 'Packing']);

      final edited = (await app.notes.note(a.id))!.updatedAt;
      await app.changeNote(trip.id, (d) => d.setTitle('سفر 🏔️'));
      expect(await texts(a.id), ['see سفر 🏔️ first']);
      expect((await link(b.id)).url, trip.id);
      expect((await app.notes.note(a.id))!.updatedAt, edited, reason: 'nothing is written where the link is');
      final card = (await app.notes.inPlace(top)).items.firstWhere((i) => i.note.id == a.id);
      expect(card.lines.single.text, 'see سفر 🏔️ first');
      final found = await app.notes.search(const Place.home(), 'سفر');
      expect({for (final i in found.items) i.note.id}, {trip.id, a.id, b.id});
    });

    test('taken out, archived, in the trash, gone: "Linked from" and the link itself follow', () async {
      final trip = await write('Trip plan', ['Boat']);
      final a = await write('Packing', [linkTo('see ', 'Trip plan', trip.id)]);
      final b = await write('Money', [linkTo('', 'Trip plan', trip.id)]);
      await app.changeNote(b.id, (d) => d.setText(0, 'nothing'));
      expect(await from(trip.id), ['Packing']);
      await app.trashNote(a);
      expect(await from(trip.id), isEmpty);
      await app.untrashNote(a);

      await app.trashNote(trip);
      expect((await link(a.id)).state, LinkState.trashed);
      await app.untrashNote(trip);
      expect((await link(a.id)).state, isNull);
      await app.notes.purge(notes: [trip.id]);
      expect(((await texts(a.id)).single, (await link(a.id)).state), ('see Trip plan', LinkState.gone));
    });

    test('a note that is not here shows as one that cannot be opened, whatever words came with the link', () async {
      final a = await write('Packing', ['x']);
      await app.repo.db.update(
        'note_blocks',
        {'text': 'see Secret', 'marks': linkTo('see ', 'Secret', 'elsewhere').json},
        where: 'note_id = ?',
        whereArgs: [a.id],
      );
      expect(((await texts(a.id)).single, (await link(a.id)).state), ('see ${LinkRepository.closedWords}', LinkState.closed));
      final (_, now) = await app.noteNow(a.id);
      expect(now.single.text, 'see ${LinkRepository.closedWords}');
    });

    test('a link into another top category is kept with no title, and a moved note is still linked to', () async {
      final family = await app.addCategory(const Place.home(), name: 'Family');
      final trip = await write('Trip plan', ['Boat']);
      final a = await write('Packing', [linkTo('see ', 'Trip plan', trip.id)]);
      await app.moveNote(trip, family);
      final now = (await link(a.id)).url!;
      expect(now, isNot(trip.id));
      expect(await texts(a.id), ['see Trip plan']);
      expect(await from(now), ['Packing']);
      final row = (await app.repo.db.query('note_blocks', where: 'note_id = ?', whereArgs: [a.id])).single;
      expect(row['text'], 'see ${LinkRepository.closedWords}', reason: 'the people of the first category may not have the second');
    });

    test('a version from before a move still leads to the note, and back once the move is undone', () async {
      final family = await app.addCategory(const Place.home(), name: 'Family');
      final trip = await write('Trip plan', ['Boat']);
      final a = await write('Packing', [linkTo('see ', 'Trip plan', trip.id)]);
      final v = await app.repo.db.transaction(
        (txn) => VersionRepository.keep(txn, accountId: a.accountId, noteId: a.id, by: 'me'),
      );
      Future<Mark> old() async {
        final l = (await app.notes.versions.find(v))!.lines.single;
        return MarkedText.parse(l.text, l.marks).noteLinks.single;
      }

      final undo = await app.moveNote(trip, family);
      final now = (await link(a.id)).url;
      expect(((await old()).url, (await old()).state), (now, null));
      await undo();
      expect(((await old()).url, (await old()).state), (trip.id, null));
    });

    test('a note with no title goes by its first words as they show now, in a link, in title order and in a search', () async {
      final trip = await write('Trip plan', ['Boat']);
      final bare = await write('', [linkTo('For the ', 'Trip plan', trip.id)]);
      final a = await write('Packing', [linkTo('see ', 'x', bare.id)]);
      expect(await texts(a.id), ['see For the Trip plan']);
      Future<List<String>> find(String s) async => [
        for (final i in (await app.notes.search(const Place.home(), s)).items) i.note.id,
      ];
      expect(await find('trip'), unorderedEquals([trip.id, bare.id, a.id]));
      await app.notes.ensureTitleKeys();
      await app.changeNote(trip.id, (d) => d.setTitle('Zebra'));
      expect(await texts(a.id), ['see For the Zebra']);
      expect(await from(trip.id), ['For the Zebra']);
      final keys = await app.repo.db.query('note_keys', where: 'note_id = ?', whereArgs: [bare.id]);
      expect(keys, isEmpty, reason: 'read anew for title order');
      await app.changeNote(bare.id, (d) => d.setText(0, 'Train at ten'));
      expect(await find('train'), unorderedEquals([bare.id, a.id]));
      expect(await find('zebra'), [trip.id]);
      // Two that name each other come to an end.
      await app.changeNote(bare.id, (d) => d.setMarked(0, linkTo('go ', 'x', a.id)));
      await app.changeNote(a.id, (d) => d.setTitle(''));
      expect((await texts(a.id)).single, startsWith('see go '));
    });

    test('Undo still takes back what was typed after a link whose note got another title', () {
      final doc = NoteDoc.fresh(id: 'n', accountId: 'a', newId: AppRepository.newId)..setText(0, 'one');
      doc
        ..insert(1)
        ..setMarked(1, linkTo('see ', 'Trip', 'id'));
      final steps = UndoStack();
      final was = doc.state;
      doc.setMarked(1, doc.blocks[1].marked.replace(8, 8, ' and boots', on: const {}));
      steps.add(doc.since(was)!);
      MarkedText shown(MarkedText m) => m.named((_) => ('Journey', LinkState.trashed));
      steps.retitle(doc.retitle(shown), shown);
      expect(doc.blocks[1].text, 'see Journey and boots');
      expect(steps.undo(doc), isNotNull);
      expect(doc.blocks[1].text, 'see Journey');
      steps.redo(doc);
      expect(doc.blocks[1].text, 'see Journey and boots');
    });

    test('an export keeps links exact, and the words of one whose note is not in it', () async {
      final trip = await write('Trip plan', ['Boat']);
      final a = await write('Packing', [linkTo('see ', 'Trip plan', trip.id, ' first')]);
      Future<void> into(String name, List<String>? ids, void Function(String title, Mark? link, bool there) check) async {
        final ex = Exporter(app, files);
        final plan = await ex.plan(ids: ids, place: ids == null ? const Place.home() : null);
        final made = await ex.zip(plan, name: 'x', onProgress: (_) {}, stopped: () => false) as ExportResult;
        final f = File('${folder.path}/$name.zip')..writeAsBytesSync(await made.file.bytes());
        final db = await AppDatabase.openWith(databaseFactoryFfi, '${folder.path}/$name.db');
        final app2 = AppController(AppRepository(db, Actor(name, name)), settings);
        await app2.load();
        final files2 = Files(app2, store: () async => FolderFileStore(Directory('${folder.path}/$name')));
        await files2.open();
        final from = await PickedFiles.open([XFile(f.path)]);
        final md = utf8.decode(await from.read(from.sizes.keys.firstWhere((k) => k.endsWith('Packing.md'))));
        expect(md, contains('see Trip plan first'));
        final im = Importer(app2, files2);
        final into = await im.plan((await from.look() as FoundExport).notes);
        await im.run(into, read: from.read, onProgress: (_) {}, stopped: () => false);
        final got = (await app2.notes.everywhere()).items;
        final line = (await app2.notes.blocks(got.firstWhere((i) => i.note.title == 'Packing').note.id)).single;
        final link = MarkedText.parse(line.text, line.marks).noteLinks.firstOrNull;
        check(line.text, link, got.any((i) => i.note.id == link?.url));
        files2.dispose();
        await db.close();
      }

      await into('all', null, (text, link, there) => expect((text, link?.state, there), ('see Trip plan first', null, true)));
      await into('one', [a.id], (text, link, _) => expect((text, link), ('see Trip plan first', null)));
    });

    test('typing keeps a link whole: around it, into it, and out of it', () {
      final m = linkTo('see ', 'Trip plan', 'id', ' now');
      expect(m.replace(0, 0, 'go ').noteLinks.single.start, 7);
      expect(m.replace(13, 13, 's').noteLinks.single, m.noteLinks.single);
      expect(m.replace(6, 6, 'x').noteLinks, isEmpty);
      expect(m.linkAround(12, 13), m.noteLinks.single);
      expect(m.linkAround(4, 13), isNull);
      expect(m.linkAround(3, 5), isNull);
      expect(m.slice(0, 8).noteLinks, isEmpty);
      expect(MarkedText.parse(m.text, m.json).noteLinks.single.url, 'id');
    });

    test('what [[ asks for, and the notes it offers', () {
      expect(linkAsked('go [[tri', 8), (start: 3, typed: 'tri'));
      expect(linkAsked('[[a]] b', 7), isNull);
      expect(linkAsked('[ [a', 4), isNull);
      expect(linkAsked('[[', 2), (start: 0, typed: ''));
      LinkedNote n(String t) => (id: t, title: t, place: const Place.top('a'), private: false);
      final picks = LinkPicks([n('My trip'), n('Trip plan'), n('Strip'), n('Café list'), n('خریداری')]);
      List<String> of(String s) => [for (final x in picks.of(s)) x.title];
      expect(of('trip'), ['Trip plan', 'My trip']);
      expect(of('LIST cafe'), ['Café list']);
      expect(of('خرید'), ['خریداری']);
      expect(of('').length, 5);
    });

    test('Back goes through the notes that were opened from one another', () {
      var at = Uri.parse(Routes.withNotes(Routes.notes, page: 2, note: 'a'));
      expect(Routes.before(at), isNull);
      at = Uri.parse(Routes.linked(at, 'b'));
      at = Uri.parse(Routes.linked(at, 'c'));
      expect((Routes.noteIn(at), Routes.pageIn(at), at.path), ('c', 2, Routes.notes));
      at = Uri.parse(Routes.before(at)!);
      expect(Routes.noteIn(at), 'b');
      at = Uri.parse(Routes.before(at)!);
      expect((Routes.noteIn(at), Routes.before(at)), ('a', null));
    });
  });

  group('templates', () {
    test('a template is in no list but its own, and a search has it only when asked', () async {
      final n = await write('Weekly shop', ['Milk']);
      await write('Shop hours', ['Nine to five']);
      await app.setTemplate(n, true);
      List<String> titles(NotePage p) => [for (final i in p.items) i.note.title];
      expect(titles(await app.notes.inPlace(top)), ['Shop hours']);
      expect(titles(await app.notes.everywhere()), ['Shop hours']);
      expect(app.noteCount(top), 1);
      expect(titles(await app.notes.templates()), ['Weekly shop']);
      const q = 'shop';
      expect(titles(await app.notes.search(const Place.home(), q)), ['Shop hours']);
      final only = SearchFilter.none.withTemplate(true);
      expect(only == SearchFilter.none, isFalse);
      expect(titles(await app.notes.search(const Place.home(), q, filter: only)), ['Weekly shop']);
      expect([for (final l in await app.notes.links.all()) l.title], ['Shop hours']);
      await app.setTemplate((await app.notes.note(n.id))!, false);
      expect(titles(await app.notes.inPlace(top)), unorderedEquals(['Shop hours', 'Weekly shop']));
    });

    test('a new note from one has every item unticked and today as its date; the template stays as it was', () async {
      expect(await app.addStarterTemplates(), isTrue);
      final all = (await app.notes.templates()).items;
      expect([for (final i in all) i.note.title], [for (final t in starterTemplates) t.title]);
      final shop = all.first.note;
      await app.changeNote(shop.id, (d) {
        for (var i = 0; i < d.blocks.length; i++) {
          if (d.blocks[i].isItem) d.tick(i, to: true);
        }
      });
      await app.repo.db.update('notes', {'edited_at': '2026-01-01T00:00:00.000Z'}, where: 'id = ?', whereArgs: [shop.id]);
      final before = await app.repo.db.query('note_blocks', where: 'note_id = ?', whereArgs: [shop.id]);

      final work = await app.addCategory(top, name: 'Work');
      final id = (await app.fromTemplate(shop.id, to: work))!;
      final made = (await app.notes.note(id))!;
      final lines = await app.notes.blocks(id);
      expect((made.title, made.template, made.place), ('Shopping list', false, work));
      expect(DateTime.now().difference(made.editedAt).inMinutes, 0);
      expect(lines.where((b) => b.kind == BlockKind.check), isNotEmpty);
      expect(lines.any((b) => b.checked), isFalse);
      expect([for (final b in lines) (b.kind, b.text)], starterTemplates.first.lines);
      expect(await app.repo.db.query('note_blocks', where: 'note_id = ?', whereArgs: [shop.id]), before);
      expect((await app.notes.note(shop.id))!.template, isTrue);
    });

    test('a duplicate keeps its ticks and is a note of its own', () async {
      final n = await write('List', ['a', 'b']);
      await app.changeNote(n.id, (d) => d
        ..toggleItems([0, 1])
        ..tick(1));
      final id = (await app.duplicateNote((await app.notes.note(n.id))!))!;
      expect([for (final b in await app.notes.blocks(id)) (b.text, b.checked)], [('a', false), ('b', true)]);
      await app.changeNote(id, (d) => d.setTitle('Other'));
      expect((await app.notes.note(n.id))!.title, 'List');
    });
  });

  group('shared in', () {
    test('what shared text becomes', () {
      SharedWords of(String text, {String subject = '', String address = ''}) =>
          sharedWords(text, subject: subject, address: address);
      void same(SharedWords w, String title, List<String> lines) => expect((w.title, w.lines.join('|')), (title, lines.join('|')));

      same(of('Bread\r\nMilk\n\nEggs\n'), 'Bread', ['Milk', '', 'Eggs']);
      same(of('Buy milk'), 'Buy milk', []);
      same(of('خریداری\nدودھ'), 'خریداری', ['دودھ']);
      final long = 'A first line that is far too long to be the title of anything, ${'and goes on, ' * 6}';
      same(of('$long\nsecond'), '', [long.trimRight(), 'second']);
      same(of('https://example.com/a'), '', ['https://example.com/a']);
      same(of('https://example.com/a', subject: 'A page'), 'A page', ['https://example.com/a']);
      same(of('A page\nhttps://example.com/a', subject: 'A page'), 'A page', ['https://example.com/a']);
      same(of('', subject: 'A page', address: 'https://example.com/a'), 'A page', ['https://example.com/a']);
      same(of('see https://example.com/a', address: 'https://example.com/a'), 'see https://example.com/a', []);
      same(of('  \n '), '', []);
      final huge = of('Title\n${'x' * 25000}');
      expect(huge.title, 'Title');
      expect([for (final l in huge.lines) l.length], [10000, 10000, 5000]);
    });

    test('it is a note on this device at once, with its picture, or goes to the end of one', () async {
      final png = Uint8List.fromList(img.encodePng(img.Image(width: 8, height: 6)));
      final f = File('${folder.path}/boat.png')..writeAsBytesSync(png);
      final empty = File('${folder.path}/empty.png')..writeAsBytesSync(const []);
      final work = await app.addCategory(top, name: 'Work');
      final (id, lost) = await saveShared(
        app,
        files,
        Shared(text: 'Trip\nBoat at nine', files: [XFile(f.path), XFile(empty.path)]),
        to: work,
      );
      final n = (await app.notes.note(id))!;
      expect((n.title, n.place, lost, app.newNotePlace), ('Trip', work, 1, work));
      final lines = await app.notes.blocks(id);
      expect([for (final b in lines) (b.kind, b.text)].take(2), [(BlockKind.text, 'Boat at nine'), (BlockKind.image, '')]);
      expect((await app.notes.files.ofNote(id)).keys, [lines[1].id]);

      final list = await write('Links', ['one', '']);
      await saveShared(app, files, const Shared(subject: 'A page', text: 'https://example.com'), noteId: list.id);
      expect(await texts(list.id), ['one', 'A page', 'https://example.com']);
      expect((await app.notes.note(list.id))!.title, 'Links');

      await app.trashNote(list);
      await expectLater(saveShared(app, files, const Shared(text: 'x'), noteId: list.id), throwsA(isA<FileProblem>()));
      await expectLater(saveShared(app, files, const Shared(), to: work), throwsA(isA<FileProblem>()));
    });
  });

  test('the counts of Note details', () {
    Block b(String kind, String text, {bool checked = false}) => Block(
      id: text,
      accountId: 'a',
      noteId: 'n',
      kind: kind,
      text: text,
      checked: checked,
      position: 1,
      createdAt: '',
      updatedAt: '',
    );
    final c = NoteCounts.of('My list', [b(BlockKind.check, 'دودھ', checked: true), b(BlockKind.check, 'two 👩‍👧 x')], const []);
    expect((c.words, c.letters, c.items, c.ticked), (6, 15, 2, 1));
  });

  test('a version 10 database comes through the upgrade as it was, and its backup restores', () async {
    final path = '${folder.path}/ten.db';
    var db = await AppDatabase.openWith(databaseFactoryFfi, path, upTo: 10);
    const me = Actor('me', 'Ali');
    final account = await AppRepository(db, me).createAccount('Work');
    final at = isoNow();
    final own = {'account_id': account.id, 'created_at': at, 'updated_at': at};
    await db.insert('notes', {'id': 'n', 'title': 'پرانا', 'edited_at': at, ...own});
    final bold = jsonEncode([
      {'kind': 'bold', 'start': 0, 'end': 5},
    ]);
    await db.insert('note_blocks', {'id': 'b', 'note_id': 'n', 'text': 'words', 'marks': bold, ...own});
    final before = {for (final t in AppRepository.backupTables) t: await db.query(t)};
    await db.insert('sync_meta', {'key': 'cursor:notes', 'value': at});
    await db.close();

    db = await AppDatabase.openWith(databaseFactoryFfi, path);
    addTearDown(db.close);
    expect(await db.getVersion(), AppDatabase.version);
    expect(await db.query('sync_meta', where: "key = 'cursor:notes'"), isEmpty, reason: 'a template came without saying so');
    for (final t in AppRepository.backupTables) {
      final rows = [for (final r in await db.query(t)) {...r}..remove(t == 'notes' ? 'template' : '')];
      expect(rows, before[t], reason: t);
    }
    final repo = AppRepository(db, me);
    await repo.restore(before);
    expect((await db.query('notes')).single, containsPair('template', 0));
    expect((await db.query('note_blocks')).single, containsPair('marks', bold));
  });
}
