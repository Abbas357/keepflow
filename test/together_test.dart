import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_test/flutter_test.dart';
import 'package:keepflow/data/db/app_database.dart';
import 'package:keepflow/data/models/models.dart';
import 'package:keepflow/data/repositories/app_repository.dart';
import 'package:keepflow/state/app_controller.dart';
import 'package:keepflow/services/files.dart';
import 'package:keepflow/state/note_doc.dart';
import 'package:keepflow/state/note_order.dart';
import 'package:keepflow/state/reminder_times.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'fake_cloud.dart';
import 'settle.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;
  sqfliteFfiInit();

  late FakeCloud cloud;
  setUpAll(() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) => cloud.answer(req));
    addTearDown(() => server.close(force: true));
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://127.0.0.1:${server.port}',
      publishableKey: 'test',
      authOptions: const FlutterAuthClientOptions(localStorage: EmptyLocalStorage(), detectSessionInUri: false),
    );
  });
  setUp(() => cloud = FakeCloud());

  Future<void> until(Future<bool> Function() done) async {
    for (var i = 0; i < 300 && !await done(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 25));
    }
    expect(await done(), isTrue);
  }

  /// The seconds of a move's Undo go by.
  Future<void> later(Device d) => d.app.repo.db.update('moves', {'moved_at': '2026-01-01T00:00:00.000Z'});

  Future<String> write(Device d, Place p, String title, String body) async {
    final doc = NoteDoc.fresh(
      id: AppRepository.newId(),
      accountId: p.accountId!,
      categoryId: p.categoryId,
      newId: AppRepository.newId,
    )..setTitle(title);
    doc.paste(0, 0, 0, body);
    await d.app.saveDoc(doc.takeSave()!);
    return doc.id;
  }

  Future<List<Note>> all(Device d, Place p) async => [for (final i in (await d.app.notes.inPlace(p)).items) i.note];

  Future<int> left(Device d, String table) async =>
      (await d.app.repo.db.rawQuery('SELECT COUNT(*) AS n FROM $table')).first['n']! as int;

  Future<void> invite(Device d, Place top, AccountRole role) =>
      d.app.repo.inviteByEmail(accountId: top.accountId!, email: 'sara@example.com', role: role);

  final picture = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
  );

  Future<NoteFile> attach(Device d, String note, String name, Uint8List bytes) async {
    final n = (await d.app.notes.note(note))!;
    final block = AppRepository.newId();
    final f = await d.files.keep(
      await Files.prepareBytes(bytes, name: name),
      accountId: n.accountId,
      noteId: note,
      blockId: block,
    );
    await d.edit(note, (doc) => doc.insertAttached(0, NoteDoc.below, id: block, kind: f.kind));
    return f;
  }

  test('a note with a list, a picture, a file, a history and reminders moves whole: the first members lose it, the '
      'second get it, and nobody ever sees two or none', () async {
    final phone = await Device.open();
    var sync = await phone.signIn(ali);
    final work = await phone.app.addCategory(const Place.home(), name: 'Work');
    final family = await phone.app.addCategory(const Place.home(), name: 'Family');
    await invite(phone, work, AccountRole.editor);
    final id = await write(phone, work, 'Party', 'cake\ncandles\nlast line');
    await phone.edit(
      id,
      (d) => d
        ..everyLineToItem()
        ..tick(1)
        ..setText(2, 'the last line'),
      sitting: true,
    );
    await attach(phone, id, 'cake.png', picture);
    final sheet = Uint8List.fromList(List.generate(4000, (i) => i % 251));
    await attach(phone, id, 'Costs.xlsx', sheet);
    final item = (await phone.app.notes.blocks(id)).firstWhere((b) => b.text == 'cake').id;
    final at = DateTime.now().add(const Duration(days: 1));
    for (final everyone in [false, true]) {
      await phone.app.addReminder(
        accountId: work.accountId!,
        noteId: id,
        blockId: item,
        time: ReminderTime(at),
        everyone: everyone,
      );
    }
    await sync.sync();
    await until(() async => phone.files.waiting == 0);
    await sync.sync();
    sync.dispose();

    final laptop = await Device.open();
    sync = await laptop.signIn(sara);
    await sync.acceptInvitation(sync.invitations.single);
    expect((await all(laptop, work)).single.title, 'Party');
    sync.dispose();

    final linesWere = [for (final b in await phone.app.notes.blocks(id)) (b.kind, b.text, b.checked)];
    final versionsWere = await phone.app.repo.db.query('note_versions', where: 'note_id = ?', whereArgs: [id]);
    expect(versionsWere, isNotEmpty);
    expect(await phone.app.remindersLeft(family, notes: [id]), 1);
    await phone.app.moveNote((await phone.app.notes.note(id))!, family);

    // On this device at once, under new ids.
    expect(await all(phone, work), isEmpty);
    final moved = (await all(phone, family)).single;
    expect(moved.id, isNot(id));
    expect([for (final b in await phone.app.notes.blocks(moved.id)) (b.kind, b.text, b.checked)], linesWere);
    final now = {for (final b in await phone.app.notes.blocks(moved.id)) b.text: b.id};
    final mine = (await phone.app.reminders.ofNotes([moved.id]))[moved.id]!.single;
    expect((mine.userId, mine.blockId, mine.at.isAtSameMomentAs(at)), (ali, now['cake'], true));
    expect(
      await phone.app.repo.db.query('note_versions', where: 'note_id = ?', whereArgs: [moved.id]),
      hasLength(versionsWere.length),
    );

    cloud.noteWrites.clear();
    sync = await phone.signIn(ali);
    await until(() async => await left(phone, 'file_copies') == 0);
    await sync.sync();
    // The undo's seconds are not over: the cloud still has the note where it was.
    expect(cloud.tables['notes']![id]!['deleted_at'], isNull);
    expect(cloud.tables['notes'], isNot(contains(moved.id)));
    await later(phone);
    await sync.sync();
    expect((sync.error, sync.rejected, sync.pending), (null, 0, 0));
    // The one statement that wrote the new note took the old one.
    expect(cloud.noteWrites.first, {id: true, moved.id: false});
    expect(await left(phone, 'moves'), 0);
    final old = cloud.tables['notes']![id]!;
    expect((old['title'], old['deleted_at'] == null), ('', false));
    expect(cloud.tables['note_blocks']!.values.where((b) => b['note_id'] == id).map((b) => b['text']).toSet(), {''});
    expect(
      cloud.tables['reminders']!.values.where((r) => r['deleted_at'] == null).single['note_id'],
      moved.id,
    );
    sync.dispose();

    // Sara, of the first only, loses it; once in the second, she gets it whole.
    sync = await laptop.signIn(sara);
    expect(await all(laptop, work), isEmpty);
    expect(await laptop.app.notes.blocks(id), isEmpty);
    sync.dispose();
    sync = await phone.signIn(ali);
    await invite(phone, family, AccountRole.viewer);
    await phone.app.changed();
    await sync.sync();
    sync.dispose();
    sync = await laptop.signIn(sara);
    await sync.acceptInvitation(sync.invitations.single);
    final hers = (await all(laptop, family)).single;
    expect([for (final b in await laptop.app.notes.blocks(hers.id)) (b.kind, b.text, b.checked)], linesWere);
    final files = await laptop.app.notes.files.ofNote(hers.id);
    expect(files, hasLength(2));
    final costs = files.values.firstWhere((f) => f.kind == BlockKind.file);
    await laptop.files.fetch(costs);
    expect(listEquals(await laptop.files.read(costs.id), sheet), isTrue);
    expect((await laptop.app.reminders.ofNotes([hers.id]))[hers.id] ?? const [], isEmpty);
    // New to her as a whole, so nothing in it is news.
    expect(laptop.app.newsIn(family), 0);
    sync.dispose();
  });

  test('a sub-category with two levels under it and 40 notes arrives with the same tree and notes, and can be taken '
      'back', () async {
    final phone = await Device.open();
    final work = await phone.app.addCategory(const Place.home(), name: 'Work');
    final family = await phone.app.addCategory(const Place.home(), name: 'Family');
    final trips = await phone.app.addCategory(work, name: 'Trips');
    final italy = await phone.app.addCategory(trips, name: 'Italy');
    final spain = await phone.app.addCategory(trips, name: 'Spain');
    final rome = await phone.app.addCategory(italy, name: 'Rome');
    final places = [trips, italy, spain, rome];
    for (var i = 0; i < 40; i++) {
      await write(phone, places[i % 4], 'Note $i', 'line $i');
    }
    Map<String, List<String>> shape(List<(String, List<Note>)> all) => {
      for (final (path, notes) in all) path: [for (final n in notes) n.title],
    };
    Future<Map<String, List<String>>> under(Place top) async => shape([
      for (final c in phone.app.tree.under(top))
        (
          phone.app.tree.path(Place.sub(c.accountId, c.id)).skip(1).map((x) => x.name).join(' > '),
          await all(phone, Place.sub(c.accountId, c.id)),
        ),
    ]);
    final was = await under(work);
    expect(was.keys, ['Trips', 'Trips > Italy', 'Trips > Italy > Rome', 'Trips > Spain']);

    final undo = await phone.app.moveCategoryInto(trips, family);
    expect(await under(family), was);
    expect(await under(work), isEmpty);
    expect((phone.app.noteCount(work), phone.app.noteCount(family)), (0, 40));
    expect(await undo(), isTrue);
    expect(await under(work), was);
    expect(await under(family), isEmpty);
    expect((await all(phone, rome)).first.categoryId, rome.categoryId);

    // Again, and through the cloud.
    var sync = await phone.signIn(ali);
    final again = await phone.app.moveCategoryInto(trips, family);
    await later(phone);
    await sync.sync();
    expect((sync.error, sync.pending), (null, 0));
    expect(await again(), isFalse);
    sync.dispose();
    final laptop = await Device.open();
    sync = await laptop.signIn(ali);
    expect(laptop.paths(), containsAll(['Family > Trips > Italy > Rome', 'Family > Trips > Spain']));
    expect(laptop.paths().where((p) => p.startsWith('Work')), ['Work']);
    expect((laptop.app.noteCount(family), laptop.app.noteCount(work)), (40, 0));
    sync.dispose();
  });

  test('a move stopped half way ends at the next start; what others wrote meanwhile goes along', () async {
    var phone = await Device.open();
    var sync = await phone.signIn(ali);
    final work = await phone.app.addCategory(const Place.home(), name: 'Work');
    final family = await phone.app.addCategory(const Place.home(), name: 'Family');
    await invite(phone, work, AccountRole.editor);
    final id = await write(phone, work, 'Plan', 'one\ntwo');
    await attach(phone, id, 'a.pdf', Uint8List.fromList(List.filled(900, 7)));
    await sync.sync();
    await until(() async => phone.files.waiting == 0);
    await sync.sync();

    // The files cannot be copied now, and the app closes.
    cloud.copies = false;
    await phone.app.moveNote((await phone.app.notes.note(id))!, family);
    await later(phone);
    await sync.sync();
    await phone.edit((await all(phone, family)).single.id, (d) => d.setText(0, 'one, after the move'));
    await sync.sync();
    expect((await phone.app.notes.inPlace(family)).items.single.moving, isTrue);
    expect(cloud.tables['notes']![id]!['deleted_at'], isNull);
    expect(cloud.tables['notes']!.values.where((n) => n['account_id'] == family.accountId), isEmpty);
    sync.dispose();
    await phone.close();

    // Sara still has it where it was, and writes in it.
    final laptop = await Device.open();
    sync = await laptop.signIn(sara);
    await sync.acceptInvitation(sync.invitations.single);
    final hers = (await all(laptop, work)).single;
    expect(hers.title, 'Plan');
    await laptop.edit(id, (d) => d.setText(d.blocks.indexWhere((b) => b.text == 'two'), 'two, from Sara'));
    await sync.sync();
    sync.dispose();

    cloud.copies = true;
    phone = await Device.open(again: phone);
    expect(((await all(phone, work)).length, (await all(phone, family)).length), (0, 1));
    sync = await phone.signIn(ali);
    await until(() async => await left(phone, 'file_copies') == 0);
    await sync.sync();
    expect((sync.error, sync.pending, await left(phone, 'moves')), (null, 0, 0));
    final n = (await all(phone, family)).single;
    expect(
      [for (final b in await phone.app.notes.blocks(n.id)) if (b.kind == BlockKind.text && b.text.isNotEmpty) b.text],
      ['one, after the move', 'two, from Sara'],
    );
    expect(
      [for (final x in cloud.tables['notes']!.values) if (x['deleted_at'] == null) x['account_id']],
      [family.accountId],
    );
    sync.dispose();
    sync = await laptop.signIn(sara);
    expect(await all(laptop, work), isEmpty);
    sync.dispose();
  });

  test('a move the person may not finish any more goes back, with what was written in it', () async {
    final phone = await Device.open();
    var sync = await phone.signIn(ali);
    final shared = await phone.app.addCategory(const Place.home(), name: 'Club');
    await invite(phone, shared, AccountRole.editor);
    await phone.app.changed();
    await sync.sync();
    sync.dispose();

    final laptop = await Device.open();
    sync = await laptop.signIn(sara);
    await sync.acceptInvitation(sync.invitations.single);
    final own = await laptop.app.addCategory(const Place.home(), name: 'Own');
    final id = await write(laptop, own, 'Mine', 'one');
    await sync.sync();
    await laptop.app.moveNote((await laptop.app.notes.note(id))!, shared);
    await laptop.edit((await all(laptop, shared)).single.id, (d) => d.setText(0, 'one and more'));
    // Ali makes her a viewer before it is through.
    final m = cloud.tables['account_members']!.entries.firstWhere(
      (e) => e.value['user_id'] == sara && e.value['account_id'] == shared.accountId,
    );
    cloud.tables['account_members']![m.key] = {...m.value, 'role': 'viewer', 'updated_at': '2030-01-01T00:00:00Z'};
    await later(laptop);
    await sync.sync();
    await sync.sync();
    expect(laptop.app.moveFailed.value, contains('back where it was'));
    // An editor on it stays open, and nothing of it was left where it was going.
    expect(laptop.app.movedTo, isNot(contains(id)));
    expect(cloud.tables['note_blocks']!.values.where((b) => b['account_id'] == shared.accountId), isEmpty);
    expect(await all(laptop, shared), isEmpty);
    expect((await all(laptop, own)).single.id, id);
    expect(await laptop.lines(id), ['one and more']);
    expect((sync.pending, await left(laptop, 'moves')), (0, 0));
    expect(cloud.tables['notes']![id]!['deleted_at'], isNull);
    expect(cloud.tables['notes']!.values.where((n) => n['account_id'] == shared.accountId), isEmpty);
    sync.dispose();
  });

  test('a move is safe from what is done around it: its category deleted for good, a second move, a backup', () async {
    final phone = await Device.open();
    var sync = await phone.signIn(ali);
    final work = await phone.app.addCategory(const Place.home(), name: 'Work');
    final family = await phone.app.addCategory(const Place.home(), name: 'Family');
    final club = await phone.app.addCategory(const Place.home(), name: 'Club');
    final sub = await phone.app.addCategory(work, name: 'Old');
    final id = await write(phone, sub, 'Kept', 'one\ntwo');
    await attach(phone, id, 'a.pdf', Uint8List.fromList(List.filled(900, 7)));
    await sync.sync();
    await until(() async => phone.files.waiting == 0);
    await sync.sync();
    final original = cloud.stored.keys.single;
    cloud.copies = false;
    await phone.app.moveNote((await phone.app.notes.note(id))!, family);
    // The note's category goes for good before the move is through.
    await phone.app.deleteCategoryForever(sub);
    await sync.sync();
    await phone.app.moveNote((await all(phone, family)).single, club);

    // A backup made now, restored on a new device: the file is still copied, and only then taken away.
    final backup = await phone.app.repo.dump();
    cloud.copies = true;
    await later(phone);
    sync.dispose();
    final other = await Device.open();
    await other.app.repo.restore(backup);
    await other.app.reload();
    // The file of the note between the two moves, and that of the last.
    expect(await left(other, 'file_copies'), 2);
    expect((await other.app.notes.files.toSweep(DateTime.now())).map((f) => f.path), isNot(contains(original)));

    sync = await phone.signIn(ali);
    await until(() async => await left(phone, 'file_copies') == 0);
    await sync.sync();
    expect((sync.error, sync.pending, await left(phone, 'moves')), (null, 0, 0));
    final n = (await all(phone, club)).single;
    expect((await phone.lines(n.id)).where((l) => l.isNotEmpty), ['one', 'two']);
    expect([await all(phone, work), await all(phone, family)], everyElement(isEmpty));
    expect(
      [for (final x in cloud.tables['notes']!.values) if (x['deleted_at'] == null) x['account_id']],
      [club.accountId],
    );
    sync.dispose();
  });

  test('moved twice out of a category that then closes: there and at the end, nowhere between', () async {
    final phone = await Device.open();
    final [a, b, c] = [
      for (final n in ['A', 'B', 'C']) await phone.app.addCategory(const Place.home(), name: n),
    ];
    final id = await write(phone, a, 'Plan', 'words');
    await phone.app.moveNote((await phone.app.notes.note(id))!, b);
    await phone.app.moveNote((await all(phone, b)).single, c);
    final back = await phone.app.notes.moves.takeBack(shut: {a.accountId!});
    expect((back.notes, back.copies), (0, 1));
    expect([for (final p in [a, b, c]) (await all(phone, p)).length], [1, 0, 1]);
    expect(await phone.lines(id), ['words']);
    expect(await phone.app.repo.db.query('notes', where: 'account_id = ?', whereArgs: [b.accountId]), isEmpty);
  });

  test('two wrote in the same lines and one of them moved the note: the words of both are kept', () async {
    final phone = await Device.open();
    var sync = await phone.signIn(ali);
    final work = await phone.app.addCategory(const Place.home(), name: 'Work');
    final family = await phone.app.addCategory(const Place.home(), name: 'Family');
    await invite(phone, work, AccountRole.editor);
    final id = await write(phone, work, 'Plan', 'one\ntwo');
    await sync.sync();
    sync.dispose();

    final laptop = await Device.open();
    sync = await laptop.signIn(sara);
    await sync.acceptInvitation(sync.invitations.single);
    await laptop.edit(id, (d) => d.setText(1, 'two, Sara'));
    await sync.sync();
    // Offline, after her second line and before her first.
    await phone.edit(id, (d) => d..setText(0, 'one, Ali')..setText(1, 'two, Ali'));
    await phone.app.moveNote((await phone.app.notes.note(id))!, family);
    await laptop.edit(id, (d) => d.setText(0, 'one, Sara'));
    await sync.sync();
    expect(sync.pending, 0);
    sync.dispose();

    await later(phone);
    sync = await phone.signIn(ali);
    await sync.sync();
    expect((sync.error, sync.pending, await left(phone, 'moves')), (null, 0, 0));
    final n = (await all(phone, family)).single;
    expect(await phone.lines(n.id), ['one, Sara', 'two, Ali']);
    final kept = await phone.app.repo.db.query(
      'note_versions',
      where: "note_id = ? AND reason = 'conflict'",
      whereArgs: [n.id],
    );
    expect(kept.map((v) => v['content']).join(), allOf(contains('one, Ali'), contains('two, Sara')));
    expect(kept.map((v) => v['account_id']).toSet(), {family.accountId});
    sync.dispose();
  });

  test('no file holds a move up for ever: one taken out before it went up, one on another device only', () async {
    final phone = await Device.open();
    var sync = await phone.signIn(ali);
    final work = await phone.app.addCategory(const Place.home(), name: 'Work');
    final family = await phone.app.addCategory(const Place.home(), name: 'Family');
    await sync.sync();
    sync.dispose();
    final id = await write(phone, work, 'Plan', 'words');
    final f = await attach(phone, id, 'a.pdf', Uint8List.fromList(List.filled(900, 7)));
    await phone.edit(id, (d) => d.remove(d.blocks.indexWhere((b) => b.id == f.blockId)));
    await phone.app.moveNote((await phone.app.notes.note(id))!, family);
    await later(phone);
    sync = await phone.signIn(ali);
    await until(() async => await left(phone, 'file_copies') == 0);
    await sync.sync();
    expect((sync.error, sync.pending, await left(phone, 'moves')), (null, 0, 0));

    final other = await write(phone, work, 'From afar', 'words');
    final far = await attach(phone, other, 'b.pdf', Uint8List.fromList(List.filled(900, 8)));
    await phone.app.repo.db.update('note_files', {'uploaded_at': null, 'path': ''}, where: 'id = ?', whereArgs: [far.id]);
    phone.app.fileIsHere = (_) => false;
    await expectLater(
      phone.app.moveNote((await phone.app.notes.note(other))!, family),
      throwsA(isA<MoveProblem>()),
    );
    expect([for (final n in await all(phone, work)) n.id], [other]);
    sync.dispose();
  });

  test('a sub-category whose move is refused leaves nothing where it was going, and is as the cloud has it', () async {
    final phone = await Device.open();
    var sync = await phone.signIn(ali);
    final club = await phone.app.addCategory(const Place.home(), name: 'Club');
    final work = await phone.app.addCategory(const Place.home(), name: 'Work');
    final sub = await phone.app.addCategory(work, name: 'Medical');
    await phone.app.addCategory(sub, name: 'Letters');
    final id = await write(phone, sub, 'Plan', 'words');
    await attach(phone, id, 'a.pdf', Uint8List.fromList(List.filled(900, 7)));
    await sync.sync();
    await until(() async => phone.files.waiting == 0);
    await sync.sync();

    cloud.copies = false;
    await phone.app.moveCategoryInto(sub, club);
    await later(phone);
    await sync.sync();
    expect(cloud.tables['categories']!.values.where((c) => c['account_id'] == club.accountId), isEmpty);
    // Gone on this device only: what others put in it stays in it, however long the files take.
    expect(await phone.app.repo.bringHome([work.accountId!], DateTime.now().add(const Duration(days: 1))), isFalse);

    // Someone else renames the note meanwhile, and the place it was going to closes.
    final now = DateTime.now().toUtc().add(const Duration(minutes: 5)).toIso8601String();
    cloud.tables['notes']![id] = {...cloud.tables['notes']![id]!, 'title': 'Renamed', 'updated_at': now, 'changed_at': now};
    final m = cloud.tables['account_members']!.entries.firstWhere((e) => e.value['account_id'] == club.accountId);
    cloud.tables['account_members']![m.key] = {...m.value, 'role': 'viewer', 'updated_at': '2030-01-01T00:00:00Z'};
    await sync.sync();
    await sync.sync();
    expect(cloud.tables['categories']!.values.where((c) => c['account_id'] == club.accountId), isEmpty);
    expect((await all(phone, sub)).single.title, 'Renamed');
    expect((await left(phone, 'moves'), sync.pending), (0, 0));
    sync.dispose();
  });

  test('what came shows though the connection goes right after', () async {
    final phone = await Device.open();
    var sync = await phone.signIn(ali);
    final work = await phone.app.addCategory(const Place.home(), name: 'Work');
    await sync.sync();
    sync.dispose();
    final laptop = await Device.open();
    sync = await laptop.signIn(ali);
    await laptop.app.addCategory(work, name: 'New');
    await sync.sync();
    sync.dispose();
    cloud.drops = 'notice_mutes';
    sync = await phone.signIn(ali);
    expect(cloud.drops, isNull);
    expect([for (final c in phone.app.tree.under(work)) c.name], ['New']);
    sync.dispose();
  });

  test('a cloud without 0007 takes every note and every move, and only does not know who edited', () async {
    cloud.lacking['notes'] = {'edited_by'};
    cloud.tables.remove('notice_mutes');
    final phone = await Device.open();
    final sync = await phone.signIn(ali);
    final work = await phone.app.addCategory(const Place.home(), name: 'Work');
    final family = await phone.app.addCategory(const Place.home(), name: 'Family');
    final id = await write(phone, work, 'Plan', 'words');
    await sync.sync();
    expect([for (final n in cloud.tables['notes']!.values) n['title']], ['Plan']);
    await phone.app.moveNote((await phone.app.notes.note(id))!, family);
    await later(phone);
    await sync.sync();
    expect((sync.error, sync.pending), (null, 0));
    final there = cloud.tables['notes']!.values.where((n) => n['deleted_at'] == null).single;
    expect((there['account_id'], there['title']), (family.accountId, 'Plan'));
    sync.dispose();
  });

  test('copies are new notes in the order they were, with their files, and no reminder; the notes stay', () async {
    final phone = await Device.open();
    final work = await phone.app.addCategory(const Place.home(), name: 'Work');
    final family = await phone.app.addCategory(const Place.home(), name: 'Family');
    await write(phone, family, 'There already', 'x');
    final ids = [for (final t in ['c', 'b', 'a']) await write(phone, work, t, 'line of $t')];
    final f = await attach(phone, ids.last, 'a.pdf', Uint8List.fromList([1, 2, 3, 4]));
    await phone.app.addReminder(
      accountId: work.accountId!,
      noteId: ids.last,
      time: ReminderTime(DateTime.now().add(const Duration(days: 1))),
    );
    final before = [for (final n in await all(phone, work)) n.id];
    final made = await phone.app.copyNotes(ids, family);
    expect([for (final n in await all(phone, work)) n.id], before);
    expect([for (final n in await all(phone, family)) n.title], ['a', 'b', 'c', 'There already']);
    expect({...made}.intersection({...ids}), isEmpty);
    final copy = (await all(phone, family)).first;
    expect((await phone.app.reminders.ofNotes([copy.id]))[copy.id] ?? const [], isEmpty);
    final files = await phone.app.notes.files.ofNote(copy.id);
    await until(() async => await left(phone, 'file_copies') == 0);
    expect(files.values.single.id, isNot(f.id));
    expect(await phone.files.read(files.values.single.id), [1, 2, 3, 4]);
    // The first gone for good, the copy keeps its file.
    await phone.app.deleteNoteForever((await phone.app.notes.note(ids.last))!);
    expect(await phone.files.read(files.values.single.id), [1, 2, 3, 4]);
  });

  test('a push names categories by id only, once in a while; muted is remembered on every device', () async {
    final phone = await Device.open();
    var sync = await phone.signIn(ali);
    final work = await phone.app.addCategory(const Place.home(), name: 'Work');
    await invite(phone, work, AccountRole.editor);
    await phone.app.changed();
    await sync.sync();
    sync.dispose();
    final laptop = await Device.open();
    sync = await laptop.signIn(sara);
    await sync.acceptInvitation(sync.invitations.single);
    // One for a category that is not theirs any more does not take the other with it.
    await sync.setMuted('gone', true);
    await sync.setMuted(work.accountId!, true);
    await sync.sync();
    expect(cloud.tables['notice_mutes']!.values.single, containsPair('muted', true));
    sync.dispose();

    cloud.pushes.clear();
    sync = await phone.signIn(ali);
    final id = await write(phone, work, 'A secret title', 'secret words');
    await sync.sync();
    await phone.edit(id, (d) => d.setText(0, 'more secret words'));
    await sync.sync();
    expect(cloud.pushes.map(jsonDecode), [
      {
        'account_ids': [work.accountId],
        'note_account_ids': [work.accountId],
      },
    ]);
    sync.dispose();

    // To Sara it is news until she opens it, up to the tile on Home; to Ali it is not.
    expect(phone.app.newsIn(work), 0);
    sync = await laptop.signIn(sara);
    final item = (await laptop.app.notes.inPlace(work)).items.single;
    expect((item.isNew, laptop.app.newsIn(work), laptop.app.editorOf(item.note)?.name), (true, 1, 'Ali'));
    await laptop.app.sawNote(id);
    expect((laptop.app.newsIn(work), (await laptop.app.notes.inPlace(work)).items.single.isNew), (0, false));

    final tablet = await Device.open();
    sync.dispose();
    sync = await tablet.signIn(sara);
    expect(tablet.app.settings.isMuted(work.accountId), isTrue);

    // Out of it, nothing of it stays on her device.
    await sync.leaveCategory(work.accountId!);
    expect(tablet.paths(), isNot(contains('Work')));
    expect(await left(tablet, 'notes'), 0);
    sync.dispose();
  });

  test('All notes lists every category by the chosen order, in pages; only what may be changed is chosen', () async {
    final phone = await Device.open();
    final tops = [
      for (final n in ['Work', 'Family', 'Club']) await phone.app.addCategory(const Place.home(), name: n),
    ];
    final deep = await phone.app.addCategory(tops[0], name: 'Deep');
    final batch = phone.app.repo.db.batch();
    for (var i = 0; i < 150; i++) {
      final p = [...tops, deep][i % 4];
      batch.insert('notes', {
        'id': 'n$i',
        'account_id': p.accountId,
        'category_id': p.categoryId,
        'title': 'Note $i',
        'position': i.toDouble(),
        'edited_at': toIso(DateTime(2026, 1, 1).add(Duration(minutes: i))),
        'created_at': toIso(DateTime(2026, 1, 1)),
        'updated_at': toIso(DateTime(2026, 1, 1)),
      });
    }
    await batch.commit(noResult: true);
    await phone.app.repo.db.update('accounts', {'role': 'viewer'}, where: 'id = ?', whereArgs: [tops[2].accountId]);
    await phone.app.reload();
    final first = await phone.app.notes.everywhere();
    expect((first.total, first.items.length, first.items.first.note.id), (150, 100, 'n149'));
    final last = await phone.app.notes.everywhere(page: 2, sort: NoteSort.title);
    expect((last.items.length, last.items.last.note.title), (50, 'Note 149'));
    final may = await phone.app.notes.idsEverywhere([tops[0].accountId!, tops[1].accountId!]);
    expect(may, hasLength(113));
  });

  test('made private stays private when another device edits the note without knowing, whoever syncs last', () async {
    for (final editsLater in [true, false]) {
      cloud = FakeCloud();
      final phone = await Device.open();
      var sync = await phone.signIn(ali);
      final id = await write(phone, Place.top(phone.app.accounts.single.id), 'Plan', 'secret words');
      await sync.sync();
      sync.dispose();
      final laptop = await Device.open();
      sync = await laptop.signIn(ali);
      sync.dispose();

      Future<void> edit() => laptop.edit(id, (d) => d.setTitle('Plan B'));
      Future<void> hide() async => phone.app.setPrivate((await phone.app.notes.note(id))!, true);
      if (editsLater) await hide();
      await edit();
      if (!editsLater) await hide();
      // The one whose change is the later goes first, then the other's comes in as the older one.
      for (final d in [phone, laptop, phone, laptop]) {
        sync = await d.signIn(ali);
        await sync.sync();
        sync.dispose();
      }
      for (final d in [phone, laptop]) {
        expect((await d.app.notes.note(id))!.private, isTrue, reason: 'edited later: $editsLater');
      }
      // Taken back on the other device, it is taken back on both.
      await laptop.app.setPrivate((await laptop.app.notes.note(id))!, false);
      for (final d in [laptop, phone]) {
        sync = await d.signIn(ali);
        await sync.sync();
        sync.dispose();
      }
      expect((await phone.app.notes.note(id))!.private, isFalse);
    }
  });

  test('made private around a move, before or after it, while another device edits the note: private where it goes', () async {
    for (final after in [true, false]) {
      cloud = FakeCloud();
      final phone = await Device.open();
      var sync = await phone.signIn(ali);
      final work = await phone.app.addCategory(const Place.home(), name: 'Work');
      final family = await phone.app.addCategory(const Place.home(), name: 'Family');
      final id = await write(phone, work, 'Plan', 'secret words');
      await sync.sync();
      sync.dispose();
      final laptop = await Device.open();
      sync = await laptop.signIn(ali);
      sync.dispose();

      await phone.app.moveNote((await phone.app.notes.note(id))!, family);
      Future<Note> moved() async => Note.fromRow(
        (await phone.app.repo.db.query('notes', where: 'account_id = ? AND deleted_at IS NULL', whereArgs: [family.accountId])).single,
      );
      if (after) {
        await phone.app.setPrivate(await moved(), true);
      } else {
        await laptop.app.setPrivate((await laptop.app.notes.note(id))!, true);
        await phone.app.pinNote(await moved(), true);
      }
      await laptop.edit(id, (d) => d.setTitle('Plan B'));
      sync = await laptop.signIn(ali);
      sync.dispose();
      await later(phone);
      sync = await phone.signIn(ali);
      await sync.sync();
      final n = await moved();
      expect((n.private, n.title), (true, 'Plan B'), reason: 'after the move: $after');
      expect(cloud.tables['notes']![n.id]!['private'], 1);
      sync.dispose();
    }
  });

  test('a cloud without the private columns keeps syncing; only a private note waits', () async {
    cloud.lacking['notes'] = {'private', 'private_at'};
    final phone = await Device.open();
    var sync = await phone.signIn(ali);
    final place = Place.top(phone.app.accounts.single.id);
    final plain = await write(phone, place, 'Plain', 'a');
    final undone = await write(phone, place, 'Private for a moment', 'b');
    final hidden = await write(phone, place, 'Private', 'c');
    for (final id in [undone, hidden]) {
      await phone.app.setPrivate((await phone.app.notes.note(id))!, true);
    }
    await phone.app.setPrivate((await phone.app.notes.note(undone))!, false);
    await sync.sync();
    expect(cloud.tables['notes']!.keys, unorderedEquals([plain, undone]));
    expect(await sync.unsaved(), greaterThan(0));
    sync.dispose();
    cloud.lacking.clear();
    sync = await phone.signIn(ali);
    expect(cloud.tables['notes']![hidden]!['private'], 1);
    sync.dispose();
  });

  test('a version 8 database comes through the upgrade as it was, and its backup restores', () async {
    final folder = Directory.systemTemp.createTempSync('keepflow_eight');
    addTearDown(() => folder.delete(recursive: true));
    final path = '${folder.path}/keepflow.db';
    var db = await AppDatabase.openWith(databaseFactoryFfi, path, upTo: 8);
    final account = await AppRepository(db, const Actor('me', 'Ali')).createAccount('Work');
    final now = isoNow();
    await db.insert('notes', {
      'id': 'n',
      'account_id': account.id,
      'title': 'پرانا',
      'edited_at': now,
      'created_at': now,
      'updated_at': now,
    });
    await db.insert('note_blocks', {
      'id': 'b',
      'account_id': account.id,
      'note_id': 'n',
      'text': 'words',
      'created_at': now,
      'updated_at': now,
    });
    final before = {for (final t in AppRepository.backupTables) t: await db.query(t)};
    await db.close();
    db = await AppDatabase.openWith(databaseFactoryFfi, path);
    addTearDown(db.close);
    expect(await db.getVersion(), AppDatabase.version);
    for (final t in AppRepository.backupTables) {
      expect(withoutLater(t, await db.query(t)), before[t], reason: t);
    }
    await AppRepository(db, const Actor('me', 'Ali')).restore(before);
    expect(withoutLater('notes', await db.query('notes')).single['title'], 'پرانا');
  });
}
