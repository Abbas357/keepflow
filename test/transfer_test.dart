import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart' show XFile;
import 'package:keepflow/data/db/app_database.dart';
import 'package:keepflow/data/files/file_store_io.dart';
import 'package:keepflow/data/models/models.dart';
import 'package:keepflow/data/repositories/app_repository.dart';
import 'package:keepflow/services/exporter.dart';
import 'package:keepflow/services/files.dart';
import 'package:keepflow/services/importer.dart';
import 'package:keepflow/services/note_pdf.dart';
import 'package:keepflow/services/picked_files.dart';
import 'package:keepflow/state/app_controller.dart';
import 'package:keepflow/state/marked_text.dart';
import 'package:keepflow/state/note_order.dart';
import 'package:keepflow/state/note_writers.dart';
import 'package:keepflow/state/settings_controller.dart';
import 'package:keepflow/state/transfer/file_names.dart';
import 'package:keepflow/state/transfer/incoming.dart';
import 'package:keepflow/state/transfer/keepflow_file.dart';
import 'package:keepflow/state/transfer/markdown_reader.dart';
import 'package:keepflow/state/transfer/takeout.dart';
import 'package:keepflow/state/transfer/text_notes.dart';
import 'package:keepflow/state/transfer/zip.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// A note as Takeout writes one. Every word in it is made up.
Map<String, Object?> _keep(
  int made, {
  String title = '',
  String? text,
  List<(String, bool)>? list,
  String color = 'DEFAULT',
  bool pinned = false,
  bool archived = false,
  bool trashed = false,
  List<String> labels = const [],
  List<Map<String, Object?>> more = const [],
  String? picture,
}) => {
  'color': color,
  'isTrashed': trashed,
  'isPinned': pinned,
  'isArchived': archived,
  'title': title,
  'textContent': ?text,
  if (list != null)
    'listContent': [
      for (final (t, on) in list) {'text': t, 'isChecked': on},
    ],
  'userEditedTimestampUsec': made + 60000000,
  'createdTimestampUsec': made,
  if (labels.isNotEmpty)
    'labels': [
      for (final l in labels) {'name': l},
    ],
  if (more.isNotEmpty) 'annotations': more,
  if (picture != null)
    'attachments': [
      {'filePath': picture, 'mimetype': 'image/jpeg'},
    ],
};

int _at(int year, int month) => DateTime.utc(year, month, 5, 9).microsecondsSinceEpoch;

Uint8List _jpg() => img.encodeJpg(img.fill(img.Image(width: 40, height: 30), color: img.ColorRgb8(30, 107, 63)));

Map<String, List<int>> _takeout() {
  List<int> j(Map<String, Object?> n) => utf8.encode(jsonEncode(n));
  return {
    'Takeout/Keep/Trip.json': j(
      _keep(_at(2019, 3), title: 'Trip', text: 'Bus at 9\n\nSee https://example.com/map', more: [
        {'source': 'WEBLINK', 'url': 'https://example.com/map', 'title': 'Map'},
        {'source': 'WEBLINK', 'url': 'https://example.com/hotel', 'title': 'The hotel'},
      ]),
    ),
    'Takeout/Keep/Shopping.json': j(
      _keep(_at(2020, 1), title: 'Shopping', list: [('Milk', true), ('Bread', false)], labels: ['Home']),
    ),
    'Takeout/Keep/Two.json': j(_keep(_at(2020, 2), title: 'Two', text: 'x', labels: ['Travel', 'Ideas'])),
    'Takeout/Keep/Yellow.json': j(_keep(_at(2021, 1), title: 'Yellow', text: 'y', color: 'YELLOW', pinned: true)),
    'Takeout/Keep/Old.json': j(_keep(_at(2018, 1), title: 'Old', text: 'o', archived: true)),
    'Takeout/Keep/Gone.json': j(_keep(_at(2018, 2), title: 'Gone', text: 'g', trashed: true)),
    'Takeout/Keep/Photo.json': j(_keep(_at(2022, 1), title: 'Photo', text: 'p', picture: 'one.jpeg')),
    'Takeout/Keep/one.jpg': _jpg(),
    'Takeout/Keep/Labels.txt': utf8.encode('Home\nIdeas\nTravel'),
    'Takeout/archive_browser.html': utf8.encode('<html></html>'),
  };
}

Future<Uint8List> _zip(Map<String, List<int>> files) async {
  final out = BytesBuilder();
  final zip = ZipWriter((b) async => out.add(b));
  for (final MapEntry(key: name, value: bytes) in files.entries) {
    await zip.add(name, [Uint8List.fromList(bytes)], pack: !name.endsWith('.jpg'));
  }
  await zip.finish();
  return out.takeBytes();
}

String _look(IncomingLine l) => '${l.kind}${l.indent > 0 ? l.indent : ''}${l.checked ? '+' : ''} ${l.text}'.trim();

Block _block(int i, String kind, String text, {List<Mark> marks = const [], bool checked = false, int indent = 0}) =>
    Block(
      id: 'b$i',
      accountId: 'a',
      noteId: 'n',
      kind: kind,
      text: text,
      marks: MarkedText(text, marks).json,
      checked: checked,
      indent: indent,
      position: i + 1,
      createdAt: '2026-01-01T00:00:00.000Z',
      updatedAt: '2026-01-01T00:00:00.000Z',
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  group('Markdown', () {
    final blocks = [
      _block(0, BlockKind.h1, 'Day #1 #'),
      _block(1, BlockKind.text, 'bold, both, code_with_signs *not* <u> 1. #', marks: const [
        Mark(MarkKind.bold, 0, 10),
        Mark(MarkKind.italic, 6, 10),
        Mark(MarkKind.underline, 12, 16),
        Mark(MarkKind.strike, 14, 20),
      ]),
      _block(2, BlockKind.text, ''),
      _block(3, BlockKind.text, '  indented, and a link  ', marks: const [Mark(MarkKind.link, 18, 22, 'https://a.b/(c)')]),
      _block(4, BlockKind.text, '- not a bullet'),
      _block(5, BlockKind.h2, 'سفر کی فہرست'),
      _block(6, BlockKind.check, 'Passport', checked: true),
      _block(7, BlockKind.check, 'Copies', indent: 1),
      _block(8, BlockKind.bullet, 'one'),
      _block(9, BlockKind.number, 'first', indent: 1),
      _block(10, BlockKind.number, 'second', indent: 1),
      _block(11, BlockKind.number, 'again'),
      _block(12, BlockKind.image, 'The [old] harbour'),
      _block(13, BlockKind.file, 'say "hi"'),
      _block(14, BlockKind.text, '---'),
    ];
    NoteFile file(int i, String kind, String name) => NoteFile(
      id: 'f$i', accountId: 'a', noteId: 'n', blockId: 'b$i', kind: kind, name: name, path: '', mime: '', bytes: 5, //
    );
    final its = {'b12': file(12, BlockKind.image, 'one.jpg'), 'b13': file(13, BlockKind.file, 'plan (2).pdf')};

    test('a note with every kind of line, written and read back, is the same note', () {
      const paths = {'b12': 'Trip 100% files/one #1.jpg', 'b13': 'Trip 100% files/plan (2).pdf'};
      final note = Note(
        id: 'n',
        accountId: 'a',
        title: 'Trip: "100%" *now*',
        color: 'amber',
        pinned: true,
        archivedAt: DateTime.utc(2024, 5, 6),
        createdAt: DateTime.utc(2019, 3, 4),
        editedAt: DateTime.utc(2020, 1, 2, 3, 4, 5),
        updatedAt: '',
      );
      final written = noteFacts(note) + noteToMarkdown(note.title, blocks, its, paths);
      final sizes = {for (final p in paths.values) 'x/$p': 5};
      final back = textsIn({'x/Trip.md': written}, sizes, const {}).notes.single;
      expect(
        (back.title, back.color, back.pinned, back.private, back.createdAt, back.editedAt, back.archivedAt),
        (note.title, 'amber', true, false, note.createdAt, note.editedAt, note.archivedAt),
      );
      expect(back.lines.map(_look), [
        for (final b in blocks) '${b.kind}${b.indent > 0 ? b.indent : ''}${b.checked ? '+' : ''} ${b.text}'.trim(),
      ]);
      expect([for (final l in back.lines) l.text], [for (final b in blocks) b.text]);
      expect(MarkedText.parse(back.lines[1].text, back.lines[1].marks), MarkedText.parse(blocks[1].text, blocks[1].marks));
      expect(MarkedText.parse(back.lines[3].text, back.lines[3].marks), MarkedText.parse(blocks[3].text, blocks[3].marks));
      expect([for (final f in back.files) (f.at, f.name)], [
        ('x/Trip 100% files/one #1.jpg', 'one #1.jpg'),
        ('x/Trip 100% files/plan (2).pdf', 'plan (2).pdf'),
      ]);
    });

    test('Markdown from elsewhere is read, and what is not known here stays as text', () {
      final n = readMarkdown('''
---
title: Notes
tags: [a, b]
---
Setext
======
#### Deep
* one
    + two **bold** and __bold__ and _it_ and snake_case_name
1) first
1) second
* [X] done
> a quote
| a | b |
```dart
  if (a * b) {}
```
![gone](pic.png)
2026. A year
a \\* b &amp; c <https://example.com>''');
      expect(n.title, 'Notes');
      expect(n.lines.map(_look), [
        'text tags: [a, b]',
        'text Setext',
        'text ======',
        'h2 Deep',
        'bullet one',
        'bullet1 two bold and bold and it and snake_case_name',
        'number first',
        'number second',
        'check+ done',
        'text > a quote',
        'text | a | b |',
        'text ```dart',
        'text   if (a * b) {}',
        'text ```',
        'text ![gone](pic.png)',
        'text 2026. A year',
        'text a * b & c https://example.com',
      ]);
      expect(MarkedText.parse(n.lines[5].text, n.lines[5].marks).marks, const [
        Mark(MarkKind.bold, 4, 8),
        Mark(MarkKind.bold, 13, 17),
        Mark(MarkKind.italic, 22, 24),
      ]);
      expect(readMarkdown('# Top\n\nwords').title, 'Top');
      final own = readMarkdown('---\nmade: with love\nprivate: ask first\ntitle: One\npinned: yes\n---\n# Two');
      expect((own.title, own.facts['pinned'], own.facts['private']), ('One', 'yes', null));
      expect(own.lines.map((l) => l.text), ['made: with love', 'private: ask first', 'Two']);
      expect(textsIn({'My list.txt': 'a\n\nb\n'}, const {}, const {}).notes.single.title, 'My list');
    });

    test('any words with any marks come back the same', () {
      const bits = [
        'a', 'word', ' ', '  ', '*', '**', '_', '~~', '`', '[', ']', '(', '<u>', '<', '&amp;', '&#32;', r'\', '#', //
        '- ', '1. ', '![x](y)', 'https://x.org/p_q?x=1', 'a_b@c.com', 'بازار', '👨‍👩‍👧', '---', '[ ] ', '<br>', 'x*y',
      ];
      for (var seed = 0; seed < 3000; seed++) {
        final r = Random(seed);
        String words() => [for (var i = r.nextInt(7); i >= 0; i--) bits[r.nextInt(bits.length)]].join();
        final all = [
          for (var i = 0; i < 3; i++)
            () {
              final text = words();
              final n = MarkedText(text).length;
              final from = r.nextInt(n);
              return _block(
                i,
                [BlockKind.text, BlockKind.h1, BlockKind.check, BlockKind.bullet][r.nextInt(4)],
                text,
                marks: [Mark(MarkKind.styles[r.nextInt(4)], from, from + 1 + r.nextInt(n - from))],
              );
            }(),
        ];
        final back = readMarkdown('---\ntitle: ""\n---\n${noteToMarkdown('', all, const {}, const {})}');
        expect([for (final l in back.lines) (l.kind, l.text)], [for (final b in all) (b.kind, b.text)], reason: '$seed');
      }
    });
  });

  test('names of files open everywhere, and no two are the same', () {
    final names = FileNames();
    expect(names.note('', 'Trip'), 'Trip');
    expect(names.note('', 'trip'), 'trip (2)');
    expect(names.note('', 'a/b:c?'), 'a_b_c_');
    expect(names.note('', 'CON'), '_CON');
    expect(names.note('', 'nul.txt'), '_nul.txt');
    expect(names.note('', ' . '), 'Untitled');
    // A category called as the folder of a note's files is.
    expect(names.folder('', 'Trip files'), 'Trip files (2)/');
    expect(names.note('Other/', 'Trip'), 'Trip');
    expect(names.file('Trip files/', 'photo.JPG', mime: 'image/jpeg'), 'Trip files/photo.jpg');
    expect(names.file('Trip files/', 'PHOTO.jpg', mime: 'image/jpeg'), 'Trip files/PHOTO (2).jpg');
    expect(names.file('Trip files/', 'voice', mime: 'audio/mpeg'), 'Trip files/voice.mp3');
    final long = names.note('', 'اردو کا لمبا عنوان ' * 20);
    expect(utf8.encode('$long files').length, lessThan(255));
    expect(long.endsWith(' '), isFalse);
  });

  test('a zip is read back as it was written, and a damaged one says so', () async {
    final bytes = await _zip({'a/ü ف.txt': utf8.encode('hello ' * 500), 'b.jpg': _jpg(), 'empty.txt': const []});
    Future<Uint8List> read(int from, int to) async => Uint8List.sublistView(bytes, from, min(to, bytes.length));
    final zip = await ZipReader.open(bytes.length, read);
    expect([for (final e in zip.entries) (e.name, e.size)], [('a/ü ف.txt', 3000), ('b.jpg', _jpg().length), ('empty.txt', 0)]);
    expect(utf8.decode(await zip.entries.first.read()), 'hello ' * 500);
    expect(await zip.entries[1].read(), _jpg());
    bytes[60] ^= 0xff;
    await expectLater(zip.entries.first.read(), throwsA(isA<ZipProblem>()));
    await expectLater(ZipReader.open(bytes.length - 30, read), throwsA(isA<ZipProblem>()));
  });

  test('a Takeout file, note by note', () {
    final all = _takeout();
    final t = readTakeout(
      {for (final e in all.entries) if (e.key.endsWith('.json')) e.key: e.value},
      {for (final e in all.entries) if (!e.key.endsWith('.json')) e.key: e.value.length},
    );
    final into = takeoutIn(t);
    expect([for (final c in into.categories) c.name], ['Home', 'Ideas']);
    expect(into.severalLabels, 1);
    expect(into.skipped, {'in the trash there': 1});
    expect([for (final n in into.notes) n.title], ['Photo', 'Yellow', 'Two', 'Shopping', 'Trip', 'Old']);
    final by = {for (final n in into.notes) n.title: n};
    expect(by['Trip']!.lines.map(_look), ['text Bus at 9', 'text', 'text See https://example.com/map', 'text The hotel']);
    expect(by['Trip']!.lines.last.marks, contains('https://example.com/hotel'));
    expect(by['Shopping']!.lines.map(_look), ['check+ Milk', 'check Bread']);
    expect(by['Two']!.lines.last.text, 'Also labelled: Travel');
    expect((by['Yellow']!.color, by['Yellow']!.pinned), ('amber', true));
    expect(by['Old']!.archivedAt, DateTime.utc(2018, 1, 5, 9, 1));
    expect(by['Photo']!.files.single.at, 'Takeout/Keep/one.jpg');
    expect(by['Trip']!.createdAt, DateTime.utc(2019, 3, 5, 9));

    final flat = takeoutIn(t, subs: false, trash: true);
    expect(flat.categories, isEmpty);
    expect(flat.notes.firstWhere((n) => n.title == 'Two').lines.last.text, 'Labelled: Ideas, Travel');
    expect(flat.notes.where((n) => n.trashed).single.title, 'Gone');
  });

  test('a note too long for one is several, and nothing is cut off', () {
    final parts = IncomingNote(
      key: 'k',
      title: 'Long',
      lines: [IncomingLine('x' * 25000), for (var i = 0; i < 2100; i++) IncomingLine('$i')],
    ).fitted();
    expect([for (final p in parts) (p.key, p.title, p.lines.length)], [('k', 'Long', 2000), ('k part 2', 'Long (2)', 103)]);
    expect(parts.expand((p) => p.lines).map((l) => l.text).join().length, 25000 + [for (var i = 0; i < 2100; i++) '$i'].join().length);
  });

  group('in the app', () {
    late Directory folder;
    final open = <(AppController, Files)>[];

    setUp(() async {
      folder = Directory.systemTemp.createTempSync('keepflow_transfer');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (_) async => folder.path,
      );
    });
    tearDown(() async {
      for (final (app, files) in open) {
        files.dispose();
        await app.repo.db.close();
      }
      open.clear();
      await folder.delete(recursive: true);
    });

    Future<(AppController, Files)> start(String name) async {
      SharedPreferences.setMockInitialValues({'onboarded': true});
      final settings = SettingsController(await SharedPreferences.getInstance());
      final db = await AppDatabase.openWith(databaseFactoryFfi, '${folder.path}/$name.db');
      final app = AppController(AppRepository(db, Actor(name, name)), settings);
      await app.load();
      final files = Files(app, store: () async => FolderFileStore(Directory('${folder.path}/$name')));
      await files.open();
      open.add((app, files));
      return (app, files);
    }

    Future<XFile> put(String name, List<int> bytes) async =>
        XFile((await File('${folder.path}/$name').writeAsBytes(bytes)).path);

    Future<ImportResult> bring(Importer im, ImportPlan plan, PickedFiles from, {String folder = '', int? stopAt}) {
      var done = 0;
      return im.run(
        plan,
        read: (at) => from.read('$folder$at'),
        onProgress: (n) => done = n,
        stopped: () => stopAt != null && done >= stopAt,
      );
    }

    test('a Takeout file comes in as the preview said, and a second time adds nothing', () async {
      final (app, files) = await start('one');
      final im = Importer(app, files);
      final top = Place.top(app.accounts.single.id);
      final from = await PickedFiles.open([await put('takeout.zip', await _zip(_takeout()))]);
      final found = await from.look() as FoundTakeout;
      final plan = await im.plan(takeoutIn(found.notes), into: top);
      expect(
        (plan.count, plan.lists, plan.newCategories, plan.pictures, plan.files, plan.archived, plan.here),
        (6, 1, 2, 1, 0, 1, 0),
      );
      final got = await bring(im, plan, from);
      expect((got.notes, got.categories, got.lostFiles, got.stoppedBy), (6, 2, 0, null));

      final subs = {for (final c in app.tree.children(top)) c.name: Place.sub(top.accountId!, c.id)};
      expect(subs.keys, ['Home', 'Ideas']);
      List<String> titles(NotePage p) => [for (final i in p.items) i.note.title];
      expect(titles(await app.notes.inPlace(top)), ['Yellow', 'Photo', 'Trip']);
      expect(titles(await app.notes.inPlace(top, sort: NoteSort.created)), ['Yellow', 'Photo', 'Trip']);
      expect(titles(await app.notes.inPlace(subs['Home']!)), ['Shopping']);
      expect(titles(await app.notes.archived()), ['Old']);
      final trip = (await app.notes.inPlace(top)).items.last.note;
      expect((trip.createdAt.toUtc(), trip.editedAt.toUtc()), (DateTime.utc(2019, 3, 5, 9), DateTime.utc(2019, 3, 5, 9, 1)));
      final photo = (await app.notes.inPlace(top)).items[1].note;
      final picture = (await app.notes.files.ofNote(photo.id)).values.single;
      expect((picture.width, picture.height, await files.read(picture.id) != null), (40, 30, true));
      expect([for (final b in await app.notes.blocks(photo.id)) b.kind], [BlockKind.image, BlockKind.text]);

      // Again, into another place, after one was moved, one renamed, and one deleted for good.
      await app.notes.setTrashed(trip.id, DateTime.now());
      await app.notes.purge(notes: [photo.id]);
      final again = takeoutIn((await from.look() as FoundTakeout).notes);
      final second = await im.plan(again, into: subs['Home']);
      expect((second.count, second.newCategories, second.here, second.gone, second.isEmpty), (0, 0, 5, 1, true));
      final back = await im.plan(again, into: top, again: true);
      expect((back.count, back.notes.single.title), (1, 'Photo'));
      await bring(im, back, from);
      expect((await im.plan(again, into: top)).here, 6);
    });

    test('an import that was stopped goes on from there', () async {
      final (app, files) = await start('one');
      final im = Importer(app, files);
      final top = Place.top(app.accounts.single.id);
      final from = await PickedFiles.open([
        await put('many.zip', await _zip({for (var i = 0; i < 120; i++) 'n$i.md': utf8.encode('# Note $i\n\nwords $i')})),
      ]);
      final what = (await from.look() as FoundTexts).notes;
      final half = await bring(im, await im.plan(what, into: top), from, stopAt: 1);
      expect((half.notes, half.stoppedBy), (50, 'You stopped it.'));
      final rest = await im.plan(what, into: top);
      expect((rest.here, rest.count), (50, 70));
      expect((await bring(im, rest, from)).notes, 70);
      expect((await app.notes.inPlace(top)).total, 120);
    });

    test('nothing is written after a sign-out has ended the import', () async {
      final (app, files) = await start('one');
      final im = Importer(app, files);
      final from = await PickedFiles.open([
        await put('many.zip', await _zip({for (var i = 0; i < 120; i++) 'n$i.md': utf8.encode('words $i')})),
      ]);
      final plan = await im.plan((await from.look() as FoundTexts).notes, into: Place.top(app.accounts.single.id));
      final running = app.transfer.start(
        'Import',
        plan.count,
        (step, stopped) => im.run(plan, read: from.read, onProgress: step, stopped: stopped),
      );
      await app.transfer.end();
      final left = await app.repo.db.rawQuery('SELECT COUNT(*) AS n FROM notes');
      await running;
      expect(await app.repo.db.rawQuery('SELECT COUNT(*) AS n FROM notes'), left);
      expect((app.transfer.label, app.transfer.result), (null, null));
    });

    test('what a Mac adds to a zip is left alone, and parts of a download may repeat what is not a note', () async {
      final mac = await PickedFiles.open([
        await put('mac.zip', await _zip({'T/Trip.md': utf8.encode('# Trip'), '__MACOSX/T/._Trip.md': [0, 5, 22, 7]})),
      ]);
      expect([for (final n in (await mac.look() as FoundTexts).notes.notes) n.title], ['Trip']);
      Future<Found> two(String name) async => (await PickedFiles.open([
        await put('a.zip', await _zip({..._takeout(), name: utf8.encode('one')})),
        await put('b.zip', await _zip({name: utf8.encode('two')})),
      ])).look();
      expect(await two('Takeout/archive_browser.html'), isA<FoundTakeout>());
      await expectLater(two('Takeout/Keep/two.jpg'), throwsA(isA<ZipProblem>()));
    });

    test('an export brings every line of a note that is too long, and no empty copy of a category in the trash', () async {
      final (app, files) = await start('one');
      final im = Importer(app, files);
      final top = await app.addCategory(const Place.home(), name: 'Long');
      final id = AppRepository.newId();
      final json = {
        'format': 'keepflow_export',
        'version': 1,
        'tops': [
          {'id': top.accountId, 'name': 'Long'},
        ],
        'categories': <Object>[],
        'notes': [
          {
            'id': id,
            'top': top.accountId,
            'title': 'Long',
            'lines': [for (var i = 0; i < 2100; i++) {'id': AppRepository.newId(), 'kind': 'text', 'text': '$i'}],
          },
        ],
      };
      final what = KeepFlowFile.read(jsonEncode(json), const {});
      final plan = await im.plan(what);
      await im.run(plan, read: (_) async => Uint8List(0), onProgress: (_) {}, stopped: () => false);
      final got = (await app.notes.inPlace(top)).items.map((i) => i.note).toList();
      expect({for (final n in got) n.title: (await app.notes.blocks(n.id)).length}, {'Long': 2000, 'Long (2)': 100});
      expect([for (final n in got) n.id.length], [36, 36]);
      await app.repo.trashAccount(top.accountId!, DateTime.now());
      await app.changed();
      final again = await im.plan(what);
      expect((again.count, again.newTops, again.here, again.isEmpty), (0, 0, 2, true));
    });

    test('everything exported and read into an empty app is the same again', () async {
      final (app, files) = await start('one');
      final im = Importer(app, files);
      final mine = Place.top(app.accounts.single.id);
      final work = await app.addCategory(const Place.home(), name: 'Work', icon: 'work', color: 'iris');
      final deep = await app.addCategory(
        await app.addCategory(await app.addCategory(work, name: 'A/B'), name: 'a/b', color: 'plum'),
        name: 'Empty: 3',
      );
      final from = await PickedFiles.open([
        await put('1.md', utf8.encode('---\ntitle: "Same"\ncolour: berry\npinned: yes\n---\n- [x] done\n\n![view](p.jpg)\n\n[v.mp4](v.mp4 "clip")')),
        await put('2.md', utf8.encode('# Same\n\nکل *صبح*')),
        await put('3.md', utf8.encode('---\ntitle: "a/b:c?"\nprivate: yes\narchived: 2024-01-01T00:00:00.000Z\n---\nsecret')),
        await put('p.jpg', _jpg()),
        await put('v.mp4', List.generate(5000, (i) => i % 251)),
      ]);
      final what = (await from.look() as FoundTexts).notes;
      await bring(im, await im.plan(what, into: mine), from);
      final sub = app.tree.parentOf(deep);
      final (ids, _) = ((await app.notes.toExport(place: const Place.home())).ids, 0);
      await app.notes.moveTo(ids[1], null);
      final other = await PickedFiles.open([await put('4.md', utf8.encode('# Deep\n\n1. one\n2. two'))]);
      await bring(im, await im.plan((await other.look() as FoundTexts).notes, into: sub), other);
      final deepNote = (await app.notes.inPlace(sub)).items.single.note;
      final line = (await app.notes.blocks(deepNote.id)).last;
      await app.repo.db.insert('reminders', {
        'id': AppRepository.newId(),
        'account_id': deepNote.accountId,
        'note_id': deepNote.id,
        'block_id': line.id,
        'user_id': 'one',
        'at': '2030-01-01T09:00:00.000Z',
        'repeat': 'day',
        'clock': '09:00',
        'zone': 'Asia/Karachi',
        'created_by': 'one',
        'created_at': isoNow(),
        'updated_at': isoNow(),
      });

      final ex = Exporter(app, files);
      final plan = await ex.plan(place: const Place.home());
      expect((plan.ids.length, plan.categories.length, plan.private, plan.files, plan.missing), (4, 3, 1, 2, 0));
      final made = await ex.zip(plan, name: 'KeepFlow', onProgress: (_) {}, stopped: () => false) as ExportResult;
      expect((made.notes, made.missing), (4, 0));
      expect(plan.bytes / made.file.length, inInclusiveRange(0.6, 1.7));
      final bytes = await made.file.bytes();
      final zipped = await put('export.zip', bytes);

      final (app2, files2) = await start('two');
      final im2 = Importer(app2, files2);
      final back = await PickedFiles.open([zipped]);
      expect(back.sizes.keys, containsAll(['My notes/Same.md', 'My notes/Same (2).md', 'My notes/a_b_c_.md', 'keepflow.json']));
      final found = await back.look() as FoundExport;
      final in2 = await im2.plan(found.notes);
      expect((in2.count, in2.newTops, in2.newCategories, in2.private), (4, 1, 3, 1));
      expect((await bring(im2, in2, back)).stoppedBy, isNull);

      /// Everything a person would see, by path.
      Future<List<String>> all(AppController a, Files f) async {
        final out = <String>[];
        final places = [
          for (final t in a.tree.tops) Place.top(t.id),
          for (final c in a.tree.under(const Place.home())) Place.sub(c.accountId, c.id),
        ];
        for (final p in places) {
          final last = a.tree.path(p).last;
          final path = '${a.tree.path(p).map((c) => c.name).join(' > ')} (${last.icon}, ${last.color})';
          out.add(path);
          for (final id in (await a.notes.toExport(place: p)).ids) {
            final n = (await a.notes.note(id))!;
            if (n.place != p) continue;
            final its = await a.notes.files.ofNote(id);
            final reminders = await a.reminders.toExport(id);
            final blocks = await a.notes.blocks(id);
            out.add(
              '$path: ${n.title} ${n.color} ${n.pinned} ${n.private} ${n.archivedAt} ${n.createdAt} ${n.editedAt} '
              '${[for (final b in blocks) '${b.kind} ${b.text} ${b.marks} ${b.checked} ${b.indent}']} '
              '${[for (final b in blocks) if (its[b.id] case final x?) '${x.name} ${x.mime} ${x.width} ${(await f.read(x.id)).hashCode == 0} ${base64Encode((await f.read(x.id))!).hashCode}']} '
              '${[for (final r in reminders) '${r['at']} ${r['repeat']} ${r['clock']} ${r['zone']} ${blocks.indexWhere((b) => b.id == r['line'])}']}',
            );
          }
        }
        return out;
      }

      final want = await all(app, files);
      expect(want.length, 9);
      expect(await all(app2, files2), want);

      // Again it adds nothing, there and where it came from; and one category goes back alone, at its depth.
      expect((await im2.plan(found.notes)).isEmpty, isTrue);
      expect((await im.plan(found.notes)).isEmpty, isTrue);
      final part = await ex.plan(place: sub);
      expect((part.ids.length, part.categories.length, part.tops.single.name), (1, 3, 'Work'));

      // A category deleted for good can come back from its export, with new ids.
      await app.repo.trashAccount(work.accountId!, DateTime.now());
      await app.notes.purge(account: work.accountId);
      await app.changed();
      final third = await im.plan(found.notes, again: true);
      expect((third.count, third.newTops, third.newCategories, third.here), (1, 1, 3, 3));
      await bring(im, third, back);
      expect((await all(app, files)).toSet(), want.toSet());
    });

    test('a note in Urdu and English is a PDF, its English as text', () async {
      final (_, files) = await start('one');
      final note = Note(id: 'n', accountId: 'a', title: 'خریداری', editedAt: DateTime(2026), createdAt: DateTime(2026), updatedAt: '');
      final pdf = await notePdf(note, [
        _block(0, BlockKind.check, 'دودھ اور روٹی', checked: true),
        for (var i = 1; i < 60; i++) _block(i, BlockKind.bullet, 'Line $i of many', indent: i % 3),
      ], const {}, files);
      final text = latin1.decode(pdf);
      expect(text, startsWith('%PDF'));
      expect(RegExp(r'/Type\s*/Page\b').allMatches(text).length, 2);
      expect('/Image'.allMatches(text).length, greaterThanOrEqualTo(2));
    });
  });
}
