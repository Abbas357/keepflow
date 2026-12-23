import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keepflow/app.dart';
import 'package:keepflow/data/db/app_database.dart';
import 'package:keepflow/data/models/models.dart';
import 'package:keepflow/data/repositories/app_repository.dart';
import 'package:keepflow/services/reminders.dart';
import 'package:keepflow/state/app_controller.dart';
import 'package:keepflow/state/app_lock.dart';
import 'package:keepflow/state/note_doc.dart';
import 'package:keepflow/state/note_order.dart';
import 'package:keepflow/state/search.dart';
import 'package:keepflow/state/settings_controller.dart';
import 'package:keepflow/ui/parts.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'settle.dart';

void main() {
  sqfliteFfiInit();
  setUpAll(warmParts);

  var now = DateTime(2026, 12, 23, 9);
  late SettingsController settings;
  setUp(() async {
    now = DateTime(2026, 12, 23, 9);
    SharedPreferences.setMockInitialValues({'profile_name': 'Ali', 'onboarded': true});
    settings = SettingsController(await SharedPreferences.getInstance());
  });

  AppLock lock() => AppLock(settings, byPhone: false, now: () => now);
  void pass(Duration d) => now = now.add(d);

  Future<AppController> open([AppLock? guard]) async {
    final folder = Directory.systemTemp.createTempSync('keepflow_lock');
    final db = await AppDatabase.openWith(databaseFactoryFfi, '${folder.path}/keepflow.db');
    addTearDown(() async {
      await db.close();
      folder.deleteSync(recursive: true);
    });
    final app = AppController(AppRepository(db, Actor(settings.userId, 'Ali')), settings, lock: guard ?? lock());
    await app.load();
    return app;
  }

  Future<Note> write(AppController app, String title, String body) async {
    final doc = NoteDoc.fresh(id: AppRepository.newId(), accountId: app.accounts.single.id, newId: AppRepository.newId)
      ..setTitle(title);
    doc.paste(0, 0, 0, body);
    await app.saveDoc(doc.takeSave()!);
    return (await app.notes.note(doc.id))!;
  }

  group('asking again', () {
    Future<AppLock> passed(int minutes) async {
      final l = lock();
      await settings.setPin(AppLock.hashOf('4821', rounds: 1));
      await l.setAppOn(true);
      await l.setAfter(minutes);
      l.openPrivate();
      return l;
    }

    test('at once: any time away locks it and closes private notes', () async {
      final l = await passed(0);
      l.leave();
      expect(l.lockedNow, isTrue);
      l.back();
      expect((l.locked, l.open), (true, false));
      expect(await l.check(() async => false), isFalse);
      expect(l.locked, isTrue);
      expect(await l.check(() async => true), isTrue);
      expect((l.locked, l.open), (false, false));
    });

    test('after five minutes: less keeps it open, counted from when it was first left', () async {
      final l = await passed(5);
      l.leave();
      pass(const Duration(minutes: 4, seconds: 59));
      l.back();
      expect((l.locked, l.open), (false, true));
      l.leave();
      pass(const Duration(minutes: 3));
      l.leave();
      pass(const Duration(minutes: 2));
      expect(l.lockedNow, isTrue);
      l.back();
      expect((l.locked, l.open), (true, false));
    });

    test('a clock set back counts as long; a start always asks; with the lock off only private notes close', () async {
      var l = await passed(15);
      l.leave();
      pass(const Duration(minutes: -1));
      l.back();
      expect(l.locked, isTrue);
      expect(lock().locked, isTrue);

      l = await passed(1);
      await l.setAppOn(false);
      l.leave();
      pass(const Duration(minutes: 1));
      l.back();
      expect((l.locked, l.open), (false, false));
      expect(lock().locked, isFalse);
    });

    test('the camera KeepFlow opened itself may take two minutes, and no longer', () async {
      final l = await passed(0);
      await l.errand(() async {
        l.leave();
        pass(const Duration(seconds: 119));
        l.back();
        expect(l.locked, isFalse);
        l.leave();
        pass(const Duration(minutes: 2));
        l.back();
        expect(l.locked, isTrue);
      });
      // A phone may hand over the picture first, and say that the app is back only then.
      await l.check(() async => true);
      await l.errand(() async => l.leave());
      pass(const Duration(minutes: 1));
      l.back();
      expect(l.locked, isFalse);
      l.leave();
      l.back();
      expect(l.locked, isTrue);
    });

    test('the lock and the PIN another tab set lock this one too', () async {
      final l = lock();
      final other = AppLock(settings, byPhone: false, now: () => now);
      await other.setPin('4821');
      final values = {'lock_pin': settings.pinHash!};
      await other.removePin();
      expect((l.hasPin, l.locked), (false, false));
      SharedPreferences.setMockInitialValues({...values, 'lock_app': true});
      await l.readAgain();
      expect((l.hasPin, l.locked, l.open), (true, true, false));
      // Removed there, this one does not go on asking for a PIN nobody has.
      SharedPreferences.setMockInitialValues({});
      var told = false;
      l.addListener(() => told = true);
      expect(await l.tryPin('4821'), isFalse);
      expect((told, l.locked), (true, false));
    });

    test('the screen the phone asks on is not leaving the app', () async {
      final l = await passed(0);
      l.lockNow();
      await l.check(() async {
        l.leave();
        return true;
      });
      l.back();
      expect(l.locked, isFalse);
    });
  });

  group('the PIN', () {
    test('4 to 8 digits, kept as a hash with a salt of its own', () async {
      final l = lock();
      for (final no in ['123', '123456789', '12a4', '١٢٣٤', '']) {
        expect(() => l.setPin(no), throwsArgumentError, reason: no);
      }
      await l.setPin('4821');
      final kept = settings.pinHash!;
      expect(kept, isNot(contains('4821')));
      expect(AppLock.matches('4821', kept), isTrue);
      expect(AppLock.matches('4822', kept), isFalse);
      await l.setPin('4821');
      expect(settings.pinHash, isNot(kept));
      // The published answer for PBKDF2 with SHA-256: "password", "salt", 2 rounds.
      expect(
        AppLock.hashOf('password', salt: utf8.encode('salt'), rounds: 2).split(r'$').last,
        base64Encode([
          for (final h in RegExp('..').allMatches('ae4d0c95af6b46d32d0adff928f06dd02a303f8ef3c251dfd6e2d85a95474c43'))
            int.parse(h[0]!, radix: 16),
        ]),
      );
    });

    test('five wrong ones wait 30 seconds, then longer, through a restart; a right one starts again', () async {
      var l = lock();
      await l.setPin('4821');
      for (var i = 0; i < 4; i++) {
        expect(await l.tryPin('0000'), isFalse);
        expect(l.wait, Duration.zero);
      }
      expect(await l.tryPin('0000'), isFalse);
      expect(l.wait, const Duration(seconds: 30));
      expect(await l.tryPin('4821'), isFalse, reason: 'the right one waits too');
      l = lock();
      expect(l.wait, const Duration(seconds: 30));
      pass(const Duration(seconds: 30));
      expect(await l.tryPin('0000'), isFalse);
      expect(l.wait, const Duration(minutes: 1));
      expect([for (var i = 5; i < 12; i++) AppLock.waitAfter(i).inSeconds], [30, 60, 300, 900, 3600, 3600, 3600]);
      // A clock set back makes nobody wait longer than that try did.
      pass(const Duration(days: -2));
      expect(await l.tryPin('4821'), isFalse);
      expect(l.wait, const Duration(minutes: 1));
      pass(const Duration(minutes: 1));
      expect(await l.tryPin('4821'), isTrue);
      expect(settings.pinWrong, 0);
    });

    test('is in no table and no backup, and goes with the lock', () async {
      final app = await open();
      await app.lock.setPin('48217');
      await app.lock.setAppOn(true);
      await write(app, 'Title', 'words');
      final all = jsonEncode(await app.repo.dump());
      final tables = await app.repo.db.rawQuery("SELECT name FROM sqlite_master WHERE type = 'table'");
      final everything = [all, for (final t in tables) '${await app.repo.db.query(t['name']! as String)}'].join('\n');
      for (final secret in ['48217', settings.pinHash!, settings.pinHash!.split(r'$').last]) {
        expect(everything.contains(secret), isFalse);
      }
      await app.lock.removePin();
      expect((app.lock.hasPin, app.lock.appOn, app.lock.locked), (false, false, false));
    });
  });

  group('private notes', () {
    test('a card tells the title only; search finds what is in it once private notes are open', () async {
      final app = await open();
      final n = await write(app, 'Savings plan', 'the zebra account\ncall the bank');
      await app.repo.db.update(
        'note_blocks',
        {'kind': BlockKind.check},
        where: 'text = ?',
        whereArgs: ['call the bank'],
      );
      await write(app, 'Zoo', 'a zebra and a lion');
      final place = Place.top(n.accountId);
      Future<List<String>> found(String q, {SearchFilter filter = SearchFilter.none}) async =>
          [for (final i in (await app.search(const Place.home(), q, filter: filter)).items) i.note.title]..sort();

      expect(await found('zebra'), ['Savings plan', 'Zoo']);
      expect(await found('', filter: const SearchFilter(hasList: true)), ['Savings plan']);
      await app.setPrivate(n, true);
      final card = (await app.notes.inPlace(place)).items.firstWhere((i) => i.note.id == n.id);
      expect((card.note.private, card.lines.length, card.items, card.cover), (true, 0, 0, null));

      expect(await found('zebra'), ['Zoo']);
      expect(await found('savings'), ['Savings plan']);
      expect(await found('savings zebra'), isEmpty);
      expect(await found('savings -zebra'), ['Savings plan'], reason: 'leaving it out would tell that it is there');
      expect(await found('', filter: const SearchFilter(hasList: true)), isEmpty);

      app.lock.openPrivate();
      expect(await found('zebra'), ['Savings plan', 'Zoo']);
      final hit = (await app.search(const Place.home(), 'zebra')).items.firstWhere((i) => i.note.id == n.id);
      expect(hit.lines, isEmpty, reason: 'a card never shows its words');
      app.lock.lockNow();
      expect(await found('zebra'), ['Zoo']);

      await app.setPrivate((await app.notes.note(n.id))!, false);
      expect(await found('zebra'), ['Savings plan', 'Zoo']);
      expect([for (final b in await app.notes.blocks(n.id)) b.text], ['the zebra account', 'call the bank']);
    });

    test('in title order one with no title is placed by nothing it says', () async {
      final app = await open();
      final n = await write(app, '', 'mmm words');
      for (final t in ['Abc', 'Zoo']) {
        await write(app, t, '');
      }
      Future<List<String>> order() async => [
        for (final i in (await app.notes.inPlace(Place.top(n.accountId), sort: NoteSort.title)).items) i.note.title,
      ];
      final before = await order();
      await app.setPrivate(n, true);
      final hidden = await order();
      await app.repo.db.update('note_blocks', {'text': 'aaa words'}, where: 'note_id = ?', whereArgs: [n.id]);
      expect(await order(), hidden);
      await app.setPrivate((await app.notes.note(n.id))!, false);
      await app.repo.db.update('note_blocks', {'text': 'mmm words'}, where: 'note_id = ?', whereArgs: [n.id]);
      expect(await order(), before);
    });

    test('its reminder rings as "A private note"; locked, any reminder is "A reminder"', () async {
      final app = await open();
      final n = await write(app, 'Savings plan', 'the zebra account');
      final line = (await app.notes.blocks(n.id)).single;
      ReminderItem item({required bool private}) => ReminderItem(
        Reminder(id: 'r', accountId: n.accountId, noteId: n.id, blockId: line.id, userId: 'u', at: now, createdAt: now),
        n.place,
        noteTitle: n.title,
        itemText: private ? '' : line.text,
        private: private,
      );
      expect(Reminders.ringOf(app, item(private: false), now).title, 'the zebra account');
      final ring = Reminders.ringOf(app, item(private: true), now);
      expect(ring.title, 'A private note');
      expect('${ring.title} ${ring.body}', isNot(contains('Savings')));
      await app.lock.setAppOn(true);
      final locked = Reminders.ringOf(app, item(private: false), now);
      expect((locked.title, locked.body), ('A reminder', ''));
    });

    test('a version 9 database comes through the upgrade as it was, and its backup restores', () async {
      final folder = Directory.systemTemp.createTempSync('keepflow_nine');
      addTearDown(() => folder.delete(recursive: true));
      final path = '${folder.path}/keepflow.db';
      var db = await AppDatabase.openWith(databaseFactoryFfi, path, upTo: 9);
      const me = Actor('me', 'Ali');
      final account = await AppRepository(db, me).createAccount('Work');
      final at = isoNow();
      final own = {'account_id': account.id, 'created_at': at, 'updated_at': at};
      await db.insert('notes', {'id': 'n', 'title': 'پرانا', 'edited_at': at, ...own});
      await db.insert('note_blocks', {'id': 'b', 'note_id': 'n', 'text': 'words', ...own});
      final before = {for (final t in AppRepository.backupTables) t: await db.query(t)};
      expect(before['notes']!.single.containsKey('private'), isFalse);
      await db.insert('sync_meta', {'key': 'cursor:notes', 'value': at});
      await db.close();

      db = await AppDatabase.openWith(databaseFactoryFfi, path);
      addTearDown(db.close);
      expect(await db.getVersion(), AppDatabase.version);
      expect(
        await db.query('sync_meta', where: "key = 'cursor:notes'"),
        isEmpty,
        reason: 'a note made private elsewhere came to the older app without saying so',
      );
      for (final t in AppRepository.backupTables) {
        final rows = [
          for (final r in await db.query(t)) {...r}..removeWhere((k, _) => t == 'notes' && (k.startsWith('private') || k == 'template')),
        ];
        expect(rows, before[t], reason: t);
      }
      final repo = AppRepository(db, me);
      await repo.restore(before);
      expect((await db.query('notes')).single, containsPair('private', 0));
      // One made now keeps which notes are private.
      await db.update('notes', {'private': 1});
      final dump = await repo.dump();
      await repo.wipe();
      await repo.restore(dump);
      expect((await db.query('notes')).single, containsPair('private', 1));
    });
  });

  testWidgets('coming back to a locked app shows the PIN pad and nothing of a note', (tester) async {
    tester.view.physicalSize = const Size(412, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final app = (await tester.runAsync(() async {
      final app = await open();
      await app.lock.setPin('4821');
      await app.lock.setAppOn(true);
      await write(app, 'Savings plan', 'the zebra account');
      return app;
    }))!;
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: settings),
          ChangeNotifierProvider.value(value: app),
        ],
        child: KeepFlowApp(initialLocation: '/c/${app.accounts.single.id}'),
      ),
    );
    await settle(tester);
    expect(find.text('Savings plan'), findsOneWidget);

    for (final s in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
    await tester.pump();
    for (final s in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
    // The very first frame back.
    await tester.pump();
    expect(find.text('Savings plan'), findsNothing);
    expect(find.text('KeepFlow is locked'), findsOneWidget);

    Future<void> type(String pin) async {
      for (final d in pin.split('')) {
        await tester.tap(find.text(d));
        await tester.pump();
      }
      await tester.tap(find.byTooltip('Unlock'));
      await settle(tester);
    }

    await type('1111');
    expect(find.text('That is not the PIN. Try again.'), findsOneWidget);
    expect(find.text('Savings plan'), findsNothing);
    await type('4821');
    expect(find.text('KeepFlow is locked'), findsNothing);
    expect(find.text('Savings plan'), findsOneWidget);
  });
}
