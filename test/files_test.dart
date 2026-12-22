import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:keepflow/data/db/app_database.dart';
import 'package:keepflow/data/files/file_store_io.dart';
import 'package:keepflow/data/files/picture.dart';
import 'package:keepflow/data/models/models.dart';
import 'package:keepflow/data/repositories/app_repository.dart';
import 'package:keepflow/services/file_cloud.dart';
import 'package:keepflow/services/files.dart';
import 'package:keepflow/state/app_controller.dart';
import 'package:keepflow/state/file_rules.dart';
import 'package:keepflow/state/note_doc.dart';
import 'package:keepflow/state/note_writers.dart';
import 'package:keepflow/state/search.dart';
import 'package:keepflow/state/settings_controller.dart';
import 'package:keepflow/state/upload_queue.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'settle.dart';

/// Cloud storage in memory, which can be out of reach.
class _Storage implements FileCloud {
  final held = <String, Uint8List>{};
  final fetched = <String>[];
  bool reachable = true;

  void _reach() {
    if (!reachable) throw const SocketException('no connection');
  }

  @override
  Future<void> put(
    String path, {
    required int bytes,
    required String mime,
    required ReadPart read,
    String? session,
    void Function(String? session)? onSession,
    void Function(double part)? onProgress,
  }) async {
    _reach();
    held[path] = await read(0, bytes);
  }

  @override
  Future<Uint8List> get(String path, {required int bytes, void Function(double part)? onProgress}) async {
    _reach();
    fetched.add(path);
    return held[path] ?? (throw const NotThere());
  }

  @override
  Future<void> copy(String from, String to) async {
    _reach();
    held[to] = held[from] ?? (throw const NotThere());
  }

  @override
  Future<void> remove(List<String> paths) async {
    _reach();
    paths.forEach(held.remove);
  }
}

Uint8List _noise(int length, int seed) {
  final r = Random(seed);
  return Uint8List.fromList(List.generate(length, (_) => r.nextInt(256)));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  group('the upload queue', () {
    final now = DateTime(2026, 12, 22, 9);

    test('sends one at a time, in order; one that fails waits longer each time and holds up nobody', () {
      final q = UploadQueue()..add('a')..add('b')..add('a');
      expect([for (final u in q.waiting) u.id], ['a', 'b']);
      expect(q.start(now)!.id, 'a');
      expect(q.start(now), isNull);
      q.moved('a', 0.4);
      expect(q.progress, 0.4);

      q.failed('a', now);
      expect(q.wakeAt(now), now);
      expect(q.start(now)!.id, 'b');
      q.done('b');
      expect(q.start(now), isNull);
      expect(q.wakeAt(now), now.add(const Duration(seconds: 5)));
      expect(q.start(now.add(const Duration(seconds: 5)))!.id, 'a');

      final waits = [for (var n = 1; n <= 7; n++) UploadQueue.waitAfter(n)];
      expect(waits.take(3), const [Duration(seconds: 5), Duration(seconds: 20), Duration(seconds: 80)]);
      expect(waits, [...waits]..sort());
      expect(waits.last, const Duration(minutes: 30));
    });

    test('goes on after a restart where it was, and at once when the connection is back', () {
      final later = now.add(const Duration(minutes: 5));
      final q = UploadQueue([Upload('a', tries: 3, notBefore: later, session: 'half')]);
      expect(q.start(now), isNull);
      q.wake();
      final u = q.start(now)!;
      expect((u.tries, u.session), (3, 'half'));
      q.session('a', null);
      expect(q.failed('a', now)!.tries, 4);
      expect(q.find('a')!.session, isNull);
    });

    test('one taken out of its note while it is sent is let go', () {
      final q = UploadQueue()..add('a')..add('b');
      q.start(now);
      q.remove('a');
      expect(q.failed('a', now), isNull);
      expect(q.start(now)!.id, 'b');
    });
  });

  test('the rules: where a file goes, how big it may be, what comes by itself', () {
    expect(FileRules.path('acc', 'note', 'file'), 'acc/note/file');
    final migration = File('supabase/migrations/0005_files.sql').readAsStringSync();
    expect(migration, contains("values ('${FileRules.bucket}', '${FileRules.bucket}', false, ${FileRules.maxBytes})"));

    const five = FileRules.autoBytes;
    expect(FileRules.comesByItself(BlockKind.image, five * 4), isTrue);
    expect(FileRules.comesByItself(BlockKind.file, five), isTrue);
    expect(FileRules.comesByItself(BlockKind.file, five + 1), isFalse);
    expect(FileRules.comesByItself(BlockKind.video, five + 1), isFalse);

    expect(FileRules.lookOf('Budget.XLSX', ''), FileLook.sheet);
    expect(FileRules.mimeOf('clip.mov'), 'video/quicktime');
    expect(FileRules.safeName('../../etc/pass"wd'), '_.._etc_pass_wd');
    expect(FileRules.safeName('..'), 'file');
    expect(FileRules.safeName('${'x' * 300}.pdf'), hasLength(120));
    for (final name in ['invoice.pdf.exe', 'invoice.exe.', 'invoice.exe ', 'a.msc']) {
      expect(FileRules.canRun(name), isTrue, reason: name);
    }
    expect(FileRules.canRun('invoice.pdf'), isFalse);
    expect(FileRules.withEnding('Makefile', ''), 'Makefile.bin');
    expect(FileRules.withEnding('scan', 'application/pdf'), 'scan.pdf');
  });

  test('a 12 megapixel photo taken on its side is stored upright, 2,048 px long, with no place data', () async {
    final photo = img.Image(width: 4000, height: 3000);
    img.fill(photo, color: img.ColorRgb8(30, 120, 60));
    // Red where the top left is once the picture is turned: a camera held upright writes this side first.
    img.fillRect(photo, x1: 0, y1: 2000, x2: 1000, y2: 2999, color: img.ColorRgb8(220, 20, 20));
    photo.exif.imageIfd.orientation = 6;
    photo.exif.gpsIfd.setGpsLocation(latitude: 31.5, longitude: 74.3);
    final taken = img.encodeJpg(photo);
    expect(img.decodeJpgExif(taken)!.gpsIfd.isEmpty, isFalse);

    final f = await Files.prepareBytes(taken, name: 'IMG_1.HEIC.jpeg', mime: 'image/jpeg');
    expect((f.kind, f.name, f.mime, f.width, f.height), (BlockKind.image, 'IMG_1.HEIC.jpg', 'image/jpeg', 1536, 2048));
    final stored = img.decodeJpg(f.bytes)!;
    expect((stored.width, stored.height), (1536, 2048));
    expect(stored.getPixel(100, 100).r, greaterThan(150));
    expect(stored.getPixel(1400, 1900).r, lessThan(80));
    expect(String.fromCharCodes(f.bytes), isNot(contains('Exif')));

    // See-through ones stay PNG, small ones keep their size.
    final clear = img.Image(width: 40, height: 20, numChannels: 4);
    final small = (await makePicture(img.encodePng(clear), FileRules.maxSide))!;
    expect((small.mime, small.width, small.height), ('image/png', 40, 20));
  });

  test('in the note a picture sits between lines, and is never lost to a key', () {
    var n = 0;
    final doc = NoteDoc.fresh(id: 'n', accountId: 'a', newId: () => 'b${n++}')..paste(0, 0, 0, 'one\ntwo\nthree');
    List<String> shape() => [for (final b in doc.blocks) b.isAttached ? '<${b.text}>' : b.text];

    expect(doc.insertAttached(1, 3, id: 'pic', kind: BlockKind.image), 2);
    expect(shape(), ['one', 'two', '<>', 'three']);

    // Inside a line it cuts it there; at the end there is a line to type in after it.
    doc.insertAttached(0, 1, id: 'clip', kind: BlockKind.video);
    doc.insertAttached(5, 5, id: 'doc', kind: BlockKind.file);
    expect(shape(), ['o', '<>', 'ne', 'two', '<>', 'three', '<>', '']);

    // Several at one place keep their order above another, and one dropped above the first line goes there.
    final two = NoteDoc.fresh(id: 'm', accountId: 'a', newId: () => 'c${n++}')..paste(0, 0, 0, 'one');
    two.insertAttached(0, 3, id: 'x', kind: BlockKind.image);
    var p = two.insertAttached(0, NoteDoc.below, id: 'a', kind: BlockKind.image);
    p = two.insertAttached(p, NoteDoc.below, id: 'b', kind: BlockKind.image);
    two.insertAttached(1, NoteDoc.above, id: 'top', kind: BlockKind.image);
    expect([for (final b in two.blocks) if (b.isAttached) b.id], ['top', 'a', 'b', 'x']);
    expect(two.blocks.last.kind, BlockKind.text);

    // Backspace after it, Delete before it, a kind and a tick leave it whole.
    final at = doc.indexOf('pic');
    doc
      ..joinTo(at, at + 1)
      ..joinTo(at - 1, at)
      ..setKind(at, BlockKind.check);
    expect(shape(), ['o', '<>', 'ne', 'two', '<>', 'three', '<>', '']);

    // Enter in a caption: the picture keeps its place and its id, and the rest is a line of text.
    doc.splitMarked(at, doc.blocks[at].marked.replace(0, 0, 'The harbour\nNext', on: const {}), 16);
    expect(shape().sublist(4, 6), ['<The harbour>', 'Next']);
    expect((doc.blocks[at].id, doc.blocks[at + 1].kind), ('pic', BlockKind.text));

    // A copied line is its words only; removed, it comes back with Undo.
    expect(DocLine.of(doc.blocks[at]).kind, BlockKind.text);
    final gone = doc.removeWhere({'pic'});
    expect(doc.indexOf('pic'), -1);
    doc.bringBack(gone);
    expect((doc.indexOf('pic'), doc.blocks[at].kind), (at, BlockKind.image));
    expect(doc.isEmpty, isFalse);
  });

  group('kept on the device', () {
    late Directory folder;
    late SettingsController settings;
    late AppController app;
    late Files files;

    Future<void> open({int upTo = AppDatabase.version}) async {
      final db = await AppDatabase.openWith(databaseFactoryFfi, '${folder.path}/keepflow.db', upTo: upTo);
      app = AppController(AppRepository(db, Actor(settings.userId, 'Ali')), settings);
      await app.load();
      files = Files(app, store: () async => FolderFileStore(Directory('${folder.path}/files')));
    }

    Future<void> restart() async {
      files.dispose();
      await app.repo.db.close();
      await open();
      await files.start();
    }

    setUp(() async {
      folder = Directory.systemTemp.createTempSync('keepflow_files');
      SharedPreferences.setMockInitialValues({'onboarded': true, 'cloud_user_id': 'someone'});
      settings = SettingsController(await SharedPreferences.getInstance());
      await open();
    });
    tearDown(() async {
      files.dispose();
      await app.repo.db.close();
      await folder.delete(recursive: true);
    });

    Future<Note> note(String title, List<String> lines) async {
      final doc = NoteDoc.fresh(id: AppRepository.newId(), accountId: app.accounts.single.id, newId: AppRepository.newId)
        ..setTitle(title)
        ..paste(0, 0, 0, lines.join('\n'));
      await app.saveDoc(doc.takeSave()!);
      return (await app.notes.note(doc.id))!;
    }

    /// As the editor does: the bytes, then the block.
    Future<NoteFile> add(Note n, String name, Uint8List bytes, {int after = 0, String caption = ''}) async {
      final block = AppRepository.newId();
      final f = await files.keep(
        await Files.prepareBytes(bytes, name: name),
        accountId: n.accountId,
        noteId: n.id,
        blockId: block,
      );
      await app.changeNote(n.id, (d) {
        final at = d.insertAttached(after, d.blocks[after].text.length, id: block, kind: f.kind);
        d.setText(at, caption);
      });
      return f;
    }

    /// Lets what was started in the background end.
    Future<void> until(bool Function() done) async {
      for (var i = 0; i < 100 && !done(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(done(), isTrue);
    }

    test('51 MB is refused in words that name the limit, and nothing of it is left', () async {
      final n = await note('Trip', ['one']);
      final big = Uint8List(51 * 1024 * 1024);
      await expectLater(
        add(n, 'film.mp4', big),
        throwsA(isA<FileProblem>().having((p) => p.message, 'message', contains('50 MB'))),
      );
      await files.start();
      expect(await app.repo.db.query('note_files'), isEmpty);
      expect(await app.repo.db.query('file_uploads'), isEmpty);
      expect(Directory('${folder.path}/files').existsSync(), isFalse);
      expect(await app.notes.blocks(n.id), hasLength(1));
      // At the limit it goes in.
      expect((await Files.prepareBytes(Uint8List(FileRules.maxBytes), name: 'a.bin')).kind, BlockKind.file);
    });

    test('added offline, the app closed, then uploaded; its bytes are in no row', () async {
      final storage = _Storage()..reachable = false;
      await files.start();
      final n = await note('Trip', ['one', 'two', 'three']);
      final bytes = _noise(300000, 1);
      final f = await add(n, 'Budget.xlsx', bytes, after: 1, caption: 'What it costs');
      expect(await files.read(f.id), bytes);
      await files.online(storage);
      await until(() => files.isWaiting(f.id) && !files.isSending(f.id));
      expect((await app.notes.files.uploads()).single.tries, 1);

      await restart();
      expect([for (final b in await app.notes.blocks(n.id)) b.text], ['one', 'two', 'What it costs', 'three']);
      expect(files.isWaiting(f.id), isTrue);
      expect(await files.read(f.id), bytes);
      storage.reachable = true;
      files.offline();
      await files.online(storage);
      await until(() => !files.isWaiting(f.id));
      expect(storage.held, {FileRules.path(n.accountId, n.id, f.id): bytes});
      expect((await app.notes.files.find(f.id))!.inCloud, isTrue);

      for (final t in ['note_files', 'note_blocks', 'sync_outbox', 'file_uploads']) {
        for (final row in await app.repo.db.query(t)) {
          expect(row.values.whereType<List<int>>(), isEmpty, reason: t);
          expect('$row'.length, lessThan(1500), reason: t);
        }
      }
      expect(await app.repo.db.query('sync_outbox', where: "tbl IN ('file_uploads', 'files_let_go')"), isEmpty);
    });

    test('what comes by itself and what waits to be opened; one removed from the device stays away', () async {
      final storage = _Storage();
      final n = await note('Trip', ['one']);
      final doc = _noise(1000, 2);
      final film = Uint8List(FileRules.autoBytes + 1);
      final small = await add(n, 'a.pdf', doc);
      final big = await add(n, 'b.mp4', film);
      await files.online(storage);
      await until(() => files.waiting == 0);

      // As another device: the rows are here, the bytes are not.
      await FolderFileStore(Directory('${folder.path}/files')).clear();
      await restart();
      expect((files.isHere(small.id), files.isHere(big.id)), (false, false));
      await files.online(storage);
      expect((files.isHere(small.id), files.isHere(big.id)), (true, false));
      await files.fetch((await app.notes.files.find(big.id))!);
      expect(files.isHere(big.id), isTrue);

      await files.letGo((await app.notes.files.find(small.id))!);
      await files.online(storage);
      expect(files.isHere(small.id), isFalse);
      final (rooms, biggest) = await files.room();
      expect((rooms.single.here, rooms.single.cloud), (film.length, film.length + doc.length));
      expect(biggest.first.file.id, big.id);
      storage.reachable = false;
      await expectLater(files.fetch((await app.notes.files.find(small.id))!), throwsA(isA<FileProblem>()));
      storage.reachable = true;
      await files.fetch((await app.notes.files.find(small.id))!);
      expect(await files.read(small.id), doc);
    });

    test('files the cloud lost do not keep the others away', () async {
      final storage = _Storage();
      final n = await note('Trip', ['one']);
      final good = await add(n, 'good.pdf', _noise(100, 8));
      final lost = [for (var k = 0; k < 4; k++) await add(n, 'lost$k.pdf', _noise(100, 9 + k))];
      await files.online(storage);
      await until(() => files.waiting == 0);
      for (final f in lost) {
        storage.held.remove(f.path);
      }
      await FolderFileStore(Directory('${folder.path}/files')).clear();
      await restart();
      await files.online(storage);
      expect(files.isHere(good.id), isTrue);
    });

    test('the sweep: a note gone for good, or a block removed 30 days ago, and nothing sooner', () async {
      final storage = _Storage();
      final n = await note('Trip', ['one']);
      final other = await note('Other', ['one']);
      final f = await add(n, 'a.pdf', _noise(100, 3));
      final g = await add(other, 'b.pdf', _noise(100, 4));
      await files.online(storage);
      await until(() => files.waiting == 0);
      expect(storage.held, hasLength(2));

      Future<void> removed(Duration ago) async {
        await app.changeNote(other.id, (d) => d.removeWhere({g.blockId}));
        final at = toIso(DateTime.now().subtract(ago));
        await app.repo.db.update('note_blocks', {'deleted_at': at}, where: 'id = ?', whereArgs: [g.blockId]);
        await files.online(storage);
      }

      await removed(const Duration(days: 29));
      expect(storage.held, hasLength(2));
      expect(files.isHere(g.id), isTrue);
      await removed(const Duration(days: 31));
      expect(storage.held.keys.single, f.path);
      expect(files.isHere(g.id), isFalse);

      // In the trash it stays; deleted forever it goes. Offline that waits.
      await app.trashNote(n);
      await files.online(storage);
      expect(storage.held, hasLength(1));
      await app.deleteNoteForever(n);
      storage.reachable = false;
      await files.online(storage);
      storage.reachable = true;
      await files.online(storage);
      expect(storage.held, isEmpty);
      for (final row in await app.repo.db.query('note_files')) {
        expect((row['name'], row['path'], row['deleted_at'] != null), ('', '', true));
      }
    });

    test('a viewer sweeps and uploads nothing', () async {
      final storage = _Storage();
      final n = await note('Trip', ['one']);
      await add(n, 'a.pdf', _noise(100, 5));
      await app.repo.db.update('accounts', {'role': AccountRole.viewer.name, 'owner_id': 'other'});
      await app.repo.db.update('notes', {'deleted_at': isoNow()});
      await app.reload();
      expect(await app.notes.files.toSweep(DateTime.now()), isEmpty);
      await files.online(storage);
      expect(files.waiting, 0);
      expect(storage.held, isEmpty);
    });

    test('cards and search know them: the cover, the counts, the captions and the names', () async {
      final n = await note('Trip', ['one', 'two']);
      final png = img.encodePng(img.Image(width: 30, height: 20));
      final second = await add(n, 'second.png', png, after: 1);
      final first = await add(n, 'first.png', png, caption: 'The harbour');
      await add(n, 'Quarterly plan.pdf', _noise(50, 6), after: 3);
      final plain = await note('Plain', ['nothing here']);
      final top = Place.top(n.accountId);

      final cards = {for (final i in (await app.notes.inPlace(top)).items) i.note.id: i};
      final card = cards[n.id]!;
      expect((card.cover!.id, card.pictures, card.attached), (first.id, 2, 1));
      expect(card.lines.map((l) => l.text).where((t) => t.isNotEmpty), ['one', 'two']);
      expect(cards[plain.id]!.cover, isNull);

      Future<List<String>> found(String q, [SearchFilter filter = SearchFilter.none]) async => [
        for (final i in (await app.search(const Place.home(), q, filter: filter)).items) i.note.title,
      ];
      expect(await found('harbour'), ['Trip']);
      final byName = (await app.search(const Place.home(), 'quarterly')).items.single;
      expect(byName.lines.map((l) => l.text).join(), contains('Quarterly plan.pdf'));
      for (final filter in [FileFilter.any, FileFilter.pictures, FileFilter.files]) {
        expect(await found('', SearchFilter.none.withFile(filter)), ['Trip'], reason: filter.name);
      }
      expect(await found('', SearchFilter.none.withFile(FileFilter.video)), isEmpty);

      final blocks = await app.notes.blocks(n.id);
      final words = noteToPlainText('Trip', blocks, await app.notes.files.ofNote(n.id));
      expect(words, contains('[Picture: The harbour]'));
      expect(words, contains('[File: Quarterly plan.pdf]'));
      await app.notes.files.remove(second.id);
      expect((await app.notes.inPlace(top)).items.firstWhere((i) => i.note.id == n.id).pictures, 1);
    });

    test('a version 6 database comes through the upgrade as it was, and its backup restores', () async {
      await app.repo.db.close();
      await File('${folder.path}/keepflow.db').delete();
      await AppDatabase.openWith(databaseFactoryFfi, '${folder.path}/keepflow.db', upTo: 6).then((db) async {
        final repo = AppRepository(db, Actor(settings.userId, 'Ali'));
        final a = await repo.createAccount('Work');
        final now = isoNow();
        await db.insert('notes', {'id': 'n', 'account_id': a.id, 'title': 'Old', 'position': 1, 'edited_at': now, 'created_at': now, 'updated_at': now});
        await db.insert('note_blocks', {'id': 'b', 'account_id': a.id, 'note_id': 'n', 'text': 'Written in Phase 7', 'position': 1, 'created_at': now, 'updated_at': now});
        await db.close();
      });
      final old = [...AppRepository.backupTables]..removeWhere(const {'note_files', 'note_versions', 'activity'}.contains);
      final raw = await databaseFactoryFfi.openDatabase('${folder.path}/keepflow.db');
      final before = {for (final t in old) t: await raw.query(t)};
      await raw.close();
      await open();
      expect(await app.repo.db.getVersion(), AppDatabase.version);
      for (final t in old) {
        expect(withoutLater(t, await app.repo.db.query(t)), withoutLater(t, before[t]!), reason: t);
      }
      final n = (await app.notes.note('n'))!;
      final f = await add(n, 'a.pdf', _noise(100, 7));
      final backup = await app.repo.dump();
      await app.repo.restore(backup);
      expect((await app.notes.files.find(f.id))!.name, 'a.pdf');
      // One made before there were files.
      await app.repo.restore(before);
      await app.reload();
      expect((await app.notes.blocks('n')).single.text, 'Written in Phase 7');
      expect(await app.repo.db.query('note_files'), isEmpty);
    });
  });
}
