import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_test/flutter_test.dart';
import 'package:keepflow/data/models/models.dart';
import 'package:keepflow/data/repositories/app_repository.dart';
import 'package:keepflow/services/cloud_sync.dart';
import 'package:keepflow/services/files.dart';
import 'package:keepflow/state/marked_text.dart';
import 'package:keepflow/state/note_doc.dart';
import 'package:keepflow/state/reminder_times.dart';
import 'package:keepflow/state/versions.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'fake_cloud.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // The test binding answers every request with 400; this suite talks to its own fake of the cloud.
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

  test('a shared category and its sub-categories reach a second person, who as a viewer cannot write', () async {
    // Ali, on his phone: a top category, sub-categories two deep, and an invitation for Sara to view.
    final phone = await Device.open();
    var sync = await phone.signIn(ali);
    final work = await phone.app.addCategory(const Place.home(), name: 'Work');
    final meetings = await phone.app.addCategory(work, name: 'Meetings');
    await phone.app.addCategory(meetings, name: 'Weekly');
    await phone.app.repo.inviteByEmail(accountId: work.accountId!, email: 'sara@example.com', role: AccountRole.viewer);
    await phone.app.changed();
    await sync.sync();

    expect(sync.status, SyncState.synced);
    expect(sync.error, isNull);
    expect(sync.pending, 0);
    expect(cloud.names('accounts'), ['My notes', 'Work']);
    expect(cloud.names('categories'), ['Meetings', 'Weekly']);
    expect(cloud.tables['account_members']!.values.where((m) => m['status'] == 'pending'), hasLength(1));
    // Nobody else is in Work yet, so nobody is told.
    expect(cloud.notified, isEmpty);
    sync.dispose();

    // Sara, on her laptop: the invitation waits; she accepts and the whole category comes down.
    final laptop = await Device.open();
    sync = await laptop.signIn(sara);
    expect(sync.invitations.single.accountName, 'Work');
    await sync.acceptInvitation(sync.invitations.single);

    expect(laptop.paths(), ['My notes', 'Work', 'Work > Meetings', 'Work > Meetings > Weekly']);
    final shared = laptop.app.tree.account(work.accountId)!;
    expect(shared.role, AccountRole.viewer);
    expect(laptop.app.canEdit(work), isFalse);

    // A viewer's write that slips past the screen is refused by the cloud, and the rest still goes.
    await laptop.app.repo.createCategory(work, name: 'Sneaky', position: 9);
    final own = laptop.app.accounts.firstWhere((a) => a.id != work.accountId);
    await laptop.app.addCategory(Place.top(own.id), name: 'Recipes');
    await sync.sync();
    expect(sync.rejected, 1);
    expect(cloud.names('categories'), ['Meetings', 'Recipes', 'Weekly']);
    sync.dispose();

    // Ali adds another; Sara is in Work now, so she is told, and it reaches her.
    sync = await phone.signIn(ali);
    expect(
      phone.app.repo.members(work.accountId!).then((m) => m.map((x) => x.status)),
      completion(everyElement(MemberStatus.active)),
    );
    await phone.app.addCategory(work, name: 'Ideas');
    await sync.sync();
    expect(cloud.notified.last, [work.accountId]);
    // Her own category stays hers: it never reached Ali.
    expect(phone.paths(), ['My notes', 'Work', 'Work > Meetings', 'Work > Meetings > Weekly', 'Work > Ideas']);
    sync.dispose();

    sync = await laptop.signIn(sara);
    expect(laptop.paths(), contains('Work > Ideas'));
    sync.dispose();
  });
  test('two devices offline, one note: every line kept, in one order; a move reaches both', () async {
    final phone = await Device.open();
    var sync = await phone.signIn(ali);
    final work = await phone.app.addCategory(const Place.home(), name: 'Work');
    final doc = NoteDoc.fresh(id: AppRepository.newId(), accountId: work.accountId!, newId: AppRepository.newId)
      ..setTitle('Plan');
    doc.paste(0, 0, 0, 'one\ntwo\nthree');
    await phone.app.saveDoc(doc.takeSave()!);
    await sync.sync();
    expect(cloud.tables['note_blocks'], hasLength(3));
    sync.dispose();

    final laptop = await Device.open();
    sync = await laptop.signIn(ali);
    expect(await laptop.lines(doc.id), ['one', 'two', 'three']);
    sync.dispose();

    // Both offline now.
    // Lines added with Enter at the end of "three", which stays the line it was.
    await phone.edit(
      doc.id,
      (d) => d
        ..setText(0, 'one, on the phone')
        ..split(2, 5)
        ..setText(3, 'added on the phone'),
    );
    await laptop.edit(
      doc.id,
      (d) => d
        ..setText(2, 'three, on the laptop')
        ..split(2, 20)
        ..setText(3, 'added on the laptop'),
    );

    for (final device in [phone, laptop, phone]) {
      sync = await device.signIn(ali);
      expect(sync.error, isNull);
      sync.dispose();
    }
    final both = [await phone.lines(doc.id), await laptop.lines(doc.id)];
    expect(both[0], both[1]);
    expect(both[0].take(3), ['one, on the phone', 'two', 'three, on the laptop']);
    expect(both[0].skip(3).toSet(), {'added on the phone', 'added on the laptop'});
    expect(phone.app.noteCount(work), 1);
    expect(laptop.app.noteCount(work), 1);

    // Moved on the phone into "Work > Ideas": only there on the laptop, still counted by "Work".
    final ideas = await phone.app.addCategory(work, name: 'Ideas');
    await phone.app.moveNote((await phone.app.notes.note(doc.id))!, ideas);
    for (final device in [phone, laptop]) {
      sync = await device.signIn(ali);
      sync.dispose();
    }
    expect((await laptop.app.notes.note(doc.id))!.categoryId, ideas.categoryId);
    expect(laptop.app.noteCount(ideas), 1);
    expect(laptop.app.noteCount(work), 1);
  });

  test('two devices offline change the same line: the later one shows, and the other is in History as a '
      'conflict with its words whole', () async {
    final phone = await Device.open();
    var sync = await phone.signIn(ali);
    final shop = Place.top(phone.app.accounts.single.id);
    final doc = NoteDoc.fresh(id: AppRepository.newId(), accountId: shop.accountId!, newId: AppRepository.newId)
      ..setTitle('Shop');
    doc.paste(0, 0, 0, 'Milk\nBread\nEggs');
    await phone.app.saveDoc(doc.takeSave()!);
    await sync.sync();
    sync.dispose();
    final laptop = await Device.open();
    sync = await laptop.signIn(ali);
    expect(await laptop.lines(doc.id), ['Milk', 'Bread', 'Eggs']);
    sync.dispose();

    Future<List<NoteVersion>> history(Device d) async => [
      for (final h in await d.app.notes.versions.ofNote(doc.id)) (await d.app.notes.versions.find(h.id))!,
    ];

    // Both offline. The phone first, then the laptop, on the same line and on the title; each also on a line
    // of its own. This cloud has not run 0006_history.sql yet.
    final versions = cloud.tables.remove('note_versions')!;
    final activity = cloud.tables.remove('activity')!;
    await phone.edit(
      doc.id,
      (d) => d
        ..setTitle('Shop on Friday')
        ..setText(0, 'Milk from the farm shop')
        ..setText(1, 'Brown bread'),
    );
    await laptop.edit(
      doc.id,
      (d) => d
        ..setTitle('Shop on Saturday')
        ..setText(0, 'Oat milk, two cartons')
        ..setText(2, 'Eggs, a dozen'),
    );
    for (final device in [phone, laptop]) {
      sync = await device.signIn(ali);
      expect(sync.error, isNull);
      expect(sync.status, SyncState.synced);
      sync.dispose();
    }
    expect(await laptop.lines(doc.id), ['Oat milk, two cartons', 'Brown bread', 'Eggs, a dozen']);
    var kept = (await history(laptop)).single;
    expect(kept.reason, VersionReason.conflict);
    expect(kept.title, 'Shop on Friday');
    expect(kept.lines.map((l) => l.text), ['Milk from the farm shop', 'Bread', 'Eggs, a dozen']);
    expect(kept.madeBy, '', reason: 'whose words they were is not known here');

    // The migration is run: what waited goes up, and the phone has the same note and the same History.
    cloud.tables['note_versions'] = versions;
    cloud.tables['activity'] = activity;
    for (final device in [laptop, phone]) {
      sync = await device.signIn(ali);
      expect(sync.pending, 0);
      sync.dispose();
    }
    expect(await phone.lines(doc.id), ['Oat milk, two cartons', 'Brown bread', 'Eggs, a dozen']);
    expect((await phone.app.notes.note(doc.id))!.title, 'Shop on Saturday');
    expect((await history(phone)).single.lines.first.text, 'Milk from the farm shop');
    // Syncing again finds nothing new to keep.
    sync = await laptop.signIn(ali);
    sync.dispose();
    expect(await history(laptop), hasLength(1));

    // The other way round: the laptop wrote first and syncs last, so its own words lose and are kept.
    await laptop.edit(doc.id, (d) => d.setText(1, 'Rye bread'));
    await phone.edit(doc.id, (d) => d.setText(1, 'White bread'));
    for (final device in [phone, laptop, phone]) {
      sync = await device.signIn(ali);
      expect(sync.error, isNull);
      sync.dispose();
    }
    for (final device in [phone, laptop]) {
      expect(await device.lines(doc.id), ['Oat milk, two cartons', 'White bread', 'Eggs, a dozen']);
      kept = (await history(device)).first;
      expect(kept.lines.map((l) => l.text), ['Oat milk, two cartons', 'Rye bread', 'Eggs, a dozen']);
      expect(kept.madeBy, ali);
      expect(await history(device), hasLength(2));
    }

    // A move on the phone, then new words on the laptop in the same line: the laptop's row shows, and nothing is
    // kept, for the phone wrote no words.
    final eggs = (await phone.app.notes.blocks(doc.id))[2].id;
    await phone.edit(doc.id, (d) => d.move(2, 0));
    await laptop.edit(doc.id, (d) => d.setText(d.indexOf(eggs), 'Eggs, two dozen'));
    for (final device in [phone, laptop, phone]) {
      sync = await device.signIn(ali);
      sync.dispose();
    }
    for (final device in [phone, laptop]) {
      expect(await device.lines(doc.id), ['Oat milk, two cartons', 'White bread', 'Eggs, two dozen']);
      expect(await history(device), hasLength(2));
    }
    // New words on the laptop, then a move on the phone: the phone's row shows, and the laptop's words are kept.
    await laptop.edit(doc.id, (d) => d.setText(d.indexOf(eggs), 'Eggs, three dozen'));
    await phone.edit(doc.id, (d) => d.move(2, 0));
    for (final device in [phone, laptop, phone]) {
      sync = await device.signIn(ali);
      sync.dispose();
    }
    for (final device in [phone, laptop]) {
      expect(await device.lines(doc.id), ['Eggs, two dozen', 'Oat milk, two cartons', 'White bread']);
      expect(await history(device), hasLength(3));
      expect((await history(device)).first.lines.map((l) => l.text), contains('Eggs, three dozen'));
    }

    // Deleted forever on the phone: its versions go there, in the cloud, and on the laptop when it hears of it.
    await phone.app.deleteNoteForever((await phone.app.notes.note(doc.id))!);
    for (final device in [phone, laptop]) {
      sync = await device.signIn(ali);
      expect(sync.error, isNull);
      sync.dispose();
      expect(await history(device), isEmpty);
      final rows = await device.app.repo.db.query('note_versions');
      expect(rows, hasLength(3));
      expect(rows.every((r) => r['content'] == '' && r['title'] == '' && r['deleted_at'] != null), isTrue);
    }
    expect(cloud.tables['note_versions']!.values.every((v) => v['content'] == '' && v['deleted_at'] != null), isTrue);
  });

  test('two devices offline tick different items of one list: after sync both ticks are there', () async {
    final phone = await Device.open();
    var sync = await phone.signIn(ali);
    final shop = Place.top(phone.app.accounts.single.id);
    final doc = NoteDoc.fresh(id: AppRepository.newId(), accountId: shop.accountId!, newId: AppRepository.newId)
      ..setTitle('Shopping');
    doc
      ..paste(0, 0, 0, 'Market\nmilk\nbread\neggs\nHardware\nnails\nglue')
      ..toggleItems([1, 2, 3, 5, 6]);
    await phone.app.saveDoc(doc.takeSave()!);
    await sync.sync();
    final noteChanged = cloud.tables['notes']![doc.id]!['changed_at'];
    sync.dispose();

    // On a second device the note holds its text and items in the same order.
    final laptop = await Device.open();
    sync = await laptop.signIn(ali);
    sync.dispose();
    expect(
      [for (final b in await laptop.app.notes.blocks(doc.id)) '${b.kind} ${b.text}'],
      [
        'text Market', 'check milk', 'check bread', 'check eggs', 'text Hardware', 'check nails', 'check glue', //
      ],
    );

    // Both offline: milk ticked on the phone's card, eggs in the note on the laptop.
    await phone.app.tickItem(doc.id, doc.blocks[1].id);
    await laptop.edit(doc.id, (d) => d.tick(3));
    for (final device in [phone, laptop, phone]) {
      sync = await device.signIn(ali);
      expect(sync.error, isNull);
      sync.dispose();
    }
    expect(await phone.ticked(doc.id), ['milk', 'eggs']);
    expect(await laptop.ticked(doc.id), ['milk', 'eggs']);
    // A tick changes the item's row only.
    expect(cloud.tables['notes']![doc.id]!['changed_at'], noteChanged);
  });

  test('formatting and line kinds reach a second device as they were written', () async {
    final phone = await Device.open();
    var sync = await phone.signIn(ali);
    final top = Place.top(phone.app.accounts.single.id);
    final doc = NoteDoc.fresh(id: AppRepository.newId(), accountId: top.accountId!, newId: AppRepository.newId)
      ..setTitle('Plan');
    doc.paste(0, 0, 0, 'Goals\nShip it bold\nfirst\nsecond');
    doc
      ..setKind(0, BlockKind.h1)
      ..setMarked(
        1,
        MarkedText('Ship it bold', [
          const Mark(MarkKind.bold, 8, 12),
          const Mark(MarkKind.link, 0, 4, 'https://a.example'),
        ]),
      )
      ..setKind(2, BlockKind.bullet)
      ..setKind(3, BlockKind.number);
    await phone.app.saveDoc(doc.takeSave()!);
    await sync.sync();
    sync.dispose();

    final laptop = await Device.open();
    sync = await laptop.signIn(ali);
    sync.dispose();
    final blocks = await laptop.app.notes.blocks(doc.id);
    expect(
      [for (final b in blocks) '${b.kind} ${b.text}'],
      ['h1 Goals', 'text Ship it bold', 'bullet first', 'number second'],
    );
    expect(MarkedText.parse(blocks[1].text, blocks[1].marks), doc.blocks[1].marked);
  });

  test('a cloud without the checked_mode column keeps syncing; a note that needs it waits for its migration', () async {
    cloud.lacking['notes'] = {'checked_mode'};
    final phone = await Device.open();
    var sync = await phone.signIn(ali);
    final home = Place.top(phone.app.accounts.single.id);
    Future<String> write(String title) async {
      final d = NoteDoc.fresh(id: AppRepository.newId(), accountId: home.accountId!, newId: AppRepository.newId)
        ..setTitle(title);
      await phone.app.saveDoc(d.takeSave()!);
      return d.id;
    }

    final plain = await write('Plain');
    final list = await write('Ticked at the bottom');
    await phone.app.setCheckedMode((await phone.app.notes.note(list))!, CheckedMode.bottom);
    await sync.sync();
    expect(sync.status, SyncState.synced);
    expect(sync.error, isNull);
    expect(cloud.tables['notes']!.keys, [plain]);
    expect(cloud.tables['notes']![plain]!.containsKey('checked_mode'), isFalse);
    expect(cloud.tables['note_blocks'], hasLength(2));
    // It waits on this device without counting as a change to sync, as rows for a table the cloud lacks do.
    expect(sync.pending, 0);
    expect(await phone.app.repo.db.query('sync_outbox', where: 'row_id = ?', whereArgs: [list]), hasLength(1));
    sync.dispose();

    // The migration is run: the note that waited goes up, its mode with it.
    cloud.lacking.clear();
    sync = await phone.signIn(ali);
    expect(sync.pending, 0);
    expect(cloud.tables['notes']![list]!['checked_mode'], CheckedMode.bottom);
    sync.dispose();

    final laptop = await Device.open();
    sync = await laptop.signIn(ali);
    expect((await laptop.app.notes.note(list))!.checkedMode, CheckedMode.bottom);
    expect((await laptop.app.notes.note(plain))!.checkedMode, CheckedMode.stay);
    sync.dispose();
  });

  test(
    'two devices offline put two categories under each other: after sync both show one tree, nothing lost',
    () async {
      final phone = await Device.open();
      var sync = await phone.signIn(ali);
      final work = await phone.app.addCategory(const Place.home(), name: 'Work');
      final a = await phone.app.addCategory(work, name: 'A');
      final b = await phone.app.addCategory(work, name: 'B');
      await phone.app.addCategory(b, name: 'Inside B');
      for (final (p, title) in [(a, 'In A'), (b, 'In B')]) {
        final d = NoteDoc.fresh(
          id: AppRepository.newId(),
          accountId: p.accountId!,
          categoryId: p.categoryId,
          newId: AppRepository.newId,
        )..setTitle(title);
        await phone.app.saveDoc(d.takeSave()!);
      }
      await sync.sync();
      sync.dispose();
      final laptop = await Device.open();
      sync = await laptop.signIn(ali);
      sync.dispose();

      // Both offline: A under B on the phone, then B under A on the laptop.
      await phone.app.moveCategoryInto(a, b);
      await Future<void>.delayed(const Duration(milliseconds: 5));
      await laptop.app.moveCategoryInto(b, a);

      for (final device in [phone, laptop, phone, laptop]) {
        sync = await device.signIn(ali);
        expect(sync.error, isNull);
        sync.dispose();
      }
      // The later change, B under A, is the one undone: B goes directly in Work, and A stays under it.
      List<String> below(Device d) => [...d.paths().where((p) => p.contains(' > '))];
      expect(below(phone), below(laptop));
      expect(below(phone), ['Work > B', 'Work > B > Inside B', 'Work > B > A']);
      for (final device in [phone, laptop]) {
        expect(device.app.noteCount(work), 2);
        expect((await device.app.notes.search(work, 'in')).total, 2);
      }
      expect(cloud.tables['categories']![b.categoryId]!['parent_id'], isNull);
      expect(cloud.tables['categories']![a.categoryId]!['parent_id'], b.categoryId);
    },
  );

  test('a card dragged between two others is there on a second device', () async {
    final phone = await Device.open();
    var sync = await phone.signIn(ali);
    final work = await phone.app.addCategory(const Place.home(), name: 'Work');
    final ids = <String>[];
    for (final title in ['one', 'two', 'three', 'four']) {
      final d = NoteDoc.fresh(id: AppRepository.newId(), accountId: work.accountId!, newId: AppRepository.newId)
        ..setTitle(title);
      await phone.app.saveDoc(d.takeSave()!);
      ids.add(d.id);
    }
    Future<List<String>> titles(Device d) async => [
      for (final i in (await d.app.notes.inPlace(work)).items) i.note.title,
    ];
    expect(await titles(phone), ['four', 'three', 'two', 'one']);
    final one = (await phone.app.notes.note(ids[0]))!;
    await phone.app.placeNote(one, (await phone.app.notes.note(ids[3]))!, after: true);
    expect(await titles(phone), ['four', 'one', 'three', 'two']);
    await sync.sync();
    sync.dispose();

    final laptop = await Device.open();
    sync = await laptop.signIn(ali);
    expect(await titles(laptop), ['four', 'one', 'three', 'two']);
    sync.dispose();
  });

  test('own reminders stay with their person; one for everyone reaches all, and Done by one is done for all', () async {
    // The cloud has no reminders yet: the rest syncs and they wait, uncounted, for the migration.
    final held = cloud.tables.remove('reminders')!;
    final phone = await Device.open();
    final before = phone.app.settings.userId;
    final work = await phone.app.addCategory(const Place.home(), name: 'Work');
    final d = NoteDoc.fresh(id: AppRepository.newId(), accountId: work.accountId!, newId: AppRepository.newId)
      ..setTitle('Bins');
    await phone.app.saveDoc(d.takeSave()!);
    final at = DateTime.now().subtract(const Duration(minutes: 5));
    Future<void> add(Device on, {bool everyone = false}) => on.app.addReminder(
      accountId: work.accountId!,
      noteId: d.id,
      time: ReminderTime(at),
      everyone: everyone,
    );
    await add(phone);
    // Set before signing in, and still this person's after it.
    expect((await phone.app.reminders.active()).single.reminder.userId, before);
    var sync = await phone.signIn(ali);
    expect((sync.status, sync.pending, sync.error), (SyncState.synced, 0, null));
    expect((await phone.app.reminders.active()).single.reminder.userId, ali);
    sync.dispose();

    cloud.tables['reminders'] = held;
    sync = await phone.signIn(ali);
    await add(phone, everyone: true);
    await phone.app.repo.inviteByEmail(accountId: work.accountId!, email: 'sara@example.com', role: AccountRole.viewer);
    await phone.app.changed();
    await sync.sync();
    expect(held, hasLength(2));
    sync.dispose();

    // Sara may only view, gets the one for everyone, and sets her own.
    final laptop = await Device.open();
    sync = await laptop.signIn(sara);
    await sync.acceptInvitation(sync.invitations.single);
    final shared = (await laptop.app.reminders.active()).single.reminder;
    expect((shared.forEveryone, laptop.app.canChangeReminder(shared)), (true, false));
    expect(await laptop.app.doneReminder(shared.id), isNull);
    expect(await laptop.app.canRemindAll(work.accountId!), isFalse);
    await add(laptop);
    // Her snooze is hers.
    await laptop.app.snoozeReminder(shared.id, at.add(const Duration(hours: 1)));
    await sync.sync();
    expect((sync.rejected, held.length), (0, 3));
    expect(held[shared.id]!['snoozed_until'], isNull);
    sync.dispose();

    sync = await phone.signIn(ali);
    expect(await phone.app.canRemindAll(work.accountId!), isTrue);
    expect([for (final i in await phone.app.reminders.active()) i.reminder.userId]..sort((a, b) => a == null ? 1 : -1), [
      ali,
      null,
    ]);
    await phone.app.doneReminder(shared.id);
    await sync.sync();
    sync.dispose();

    sync = await laptop.signIn(sara);
    expect((await laptop.app.reminders.active()).single.reminder.userId, sara);
    sync.dispose();
  });

  test('a picture, a 30 MB video and a sheet reach a second person whole and in place; a viewer cannot write', () async {
    Uint8List noise(int length, int seed) {
      final r = Random(seed);
      final words = Uint32List(length ~/ 4);
      for (var i = 0; i < words.length; i++) {
        words[i] = r.nextInt(1 << 32);
      }
      return words.buffer.asUint8List();
    }

    Future<void> until(bool Function() done) async {
      for (var i = 0; i < 400 && !done(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
      }
      expect(done(), isTrue);
    }

    final phone = await Device.open();
    var sync = await phone.signIn(ali);
    final work = await phone.app.addCategory(const Place.home(), name: 'Work');
    await phone.app.repo.inviteByEmail(accountId: work.accountId!, email: 'sara@example.com', role: AccountRole.viewer);
    final doc = NoteDoc.fresh(id: AppRepository.newId(), accountId: work.accountId!, newId: AppRepository.newId)
      ..setTitle('Trip')
      ..paste(0, 0, 0, 'one\ntwo\nthree');
    await phone.app.saveDoc(doc.takeSave()!);

    final film = noise(30 * 1024 * 1024, 1);
    final sheet = noise(2 * 1024 * 1024, 2);
    final made = <NoteFile>[];
    for (final (name, bytes, at) in [('film.mp4', film, 1), ('Costs.xlsx', sheet, 2)]) {
      final block = AppRepository.newId();
      final ready = await Files.prepareBytes(bytes, name: name);
      final f = await phone.files.keep(ready, accountId: doc.accountId, noteId: doc.id, blockId: block);
      await phone.edit(doc.id, (d) => d.insertAttached(at, d.blocks[at].text.length, id: block, kind: f.kind));
      made.add(f);
    }
    expect((await phone.app.notes.files.find(made[0].id))!.inCloud, isFalse);

    // The connection goes after two parts of five; the next try sends only what is missing.
    cloud.cutAfter = 2;
    await sync.sync();
    await until(() => phone.files.waiting == 1 && !phone.files.isSending(made[0].id));
    await Future<void>.delayed(const Duration(milliseconds: 200));
    final half = (await phone.app.notes.files.uploads()).single;
    expect((half.id, half.tries, half.session != null), (made[0].id, 1, true));
    cloud.cutAfter = null;
    phone.files.offline();
    await sync.sync();
    await until(() => phone.files.waiting == 0);
    expect(cloud.parts, hasLength(1));
    expect(listEquals(cloud.stored[made[0].path]!, film), isTrue);
    await sync.sync();
    expect(cloud.tables['note_files']!.values.every((r) => r['uploaded_at'] != null), isTrue);
    sync.dispose();

    final laptop = await Device.open();
    sync = await laptop.signIn(sara);
    await sync.acceptInvitation(sync.invitations.single);
    expect([for (final b in await laptop.app.notes.blocks(doc.id)) b.kind], ['text', 'text', 'video', 'file', 'text']);
    await until(() => laptop.files.isHere(made[1].id));
    expect(laptop.files.isHere(made[0].id), isFalse);
    await laptop.files.fetch((await laptop.app.notes.files.find(made[0].id))!);
    expect(listEquals((await laptop.files.read(made[0].id))!, film), isTrue);
    expect(listEquals((await laptop.files.read(made[1].id))!, sheet), isTrue);

    // The bucket keeps a viewer's hands off, whatever their app asks.
    await sync.fileCloud.remove([made[0].path]);
    expect(cloud.stored, hasLength(2));
    await expectLater(
      sync.fileCloud.put(made[0].path, bytes: 4, mime: 'a/b', read: (_, _) async => Uint8List(4)),
      throwsA(isA<StorageException>()),
    );

    await sync.signOut();
    expect((laptop.files.isHere(made[0].id), laptop.files.isHere(made[1].id)), (false, false));
    sync.dispose();

    sync = await phone.signIn(ali);
    await phone.app.deleteNoteForever((await phone.app.notes.note(doc.id))!);
    await sync.sync();
    await until(() => cloud.stored.isEmpty);
    sync.dispose();
  });
}
