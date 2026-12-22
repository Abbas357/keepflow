import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:keepflow/data/db/app_database.dart';
import 'package:keepflow/data/models/models.dart';
import 'package:keepflow/data/repositories/app_repository.dart';
import 'package:keepflow/services/reminders.dart';
import 'package:keepflow/state/app_controller.dart';
import 'package:keepflow/state/note_doc.dart';
import 'package:keepflow/state/reminder_times.dart';
import 'package:keepflow/state/search.dart';
import 'package:keepflow/state/settings_controller.dart';
import 'package:keepflow/state/zones.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import 'settle.dart';

Reminder _reminder(
  DateTime at, {
  Repeat? repeat,
  String? until,
  DateTime? snoozed,
  DateTime? snoozedAt,
  String? clock,
  String? zone,
}) => Reminder(
  id: 'r',
  accountId: 'a',
  noteId: 'n',
  userId: 'u',
  at: at,
  repeat: repeat?.text,
  until: until,
  snoozedUntil: snoozed,
  snoozedAt: snoozedAt,
  clock: clock,
  zone: zone,
  createdAt: at,
);

void main() {
  sqfliteFfiInit();
  tzdata.initializeTimeZones();

  group('times', () {
    // Monday 21 December 2026, 9:00.
    final monday = DateTime(2026, 12, 21, 9);
    List<DateTime> run(Repeat r, DateTime at, int n) {
      final out = [at];
      while (out.length <= n) {
        out.add(r.next(at, out.last));
      }
      return out.skip(1).toList();
    }

    test('every repeat gives its next times', () {
      expect(run(Repeat.daily, monday, 2), [DateTime(2026, 12, 22, 9), DateTime(2026, 12, 23, 9)]);
      expect(run(Repeat.onWeekdays, DateTime(2026, 12, 24, 9), 3), [
        DateTime(2026, 12, 25, 9),
        DateTime(2026, 12, 28, 9),
        DateTime(2026, 12, 29, 9),
      ]);
      expect(run(Repeat.weekly([4, 1]), monday, 3), [
        DateTime(2026, 12, 24, 9),
        DateTime(2026, 12, 28, 9),
        DateTime(2026, 12, 31, 9),
      ]);
      expect(run(const Repeat.everyDays(3), monday, 2), [DateTime(2026, 12, 24, 9), DateTime(2026, 12, 27, 9)]);
      expect(run(const Repeat.everyWeeks(2), monday, 2), [DateTime(2027, 1, 4, 9), DateTime(2027, 1, 18, 9)]);
      // The 31st falls on the last day of a shorter month, and is the 31st again after it.
      expect(run(const Repeat.monthly(31), DateTime(2027, 12, 31, 9), 4), [
        DateTime(2028, 1, 31, 9),
        DateTime(2028, 2, 29, 9),
        DateTime(2028, 3, 31, 9),
        DateTime(2028, 4, 30, 9),
      ]);
      expect(const Repeat.monthly(31).next(DateTime(2027, 1, 31, 9), DateTime(2027, 1, 31, 9)), DateTime(2027, 2, 28, 9));
      expect(run(const Repeat.yearly(2, 29), DateTime(2028, 2, 29, 9), 4), [
        DateTime(2029, 2, 28, 9),
        DateTime(2030, 2, 28, 9),
        DateTime(2031, 2, 28, 9),
        DateTime(2032, 2, 29, 9),
      ]);
    });

    test('long after its time, a repeat goes on from now and keeps its step', () {
      expect(const Repeat.everyDays(3).next(monday, DateTime(2027, 1, 1, 12)), DateTime(2027, 1, 2, 9));
      expect(const Repeat.everyWeeks(2).next(monday, DateTime(2027, 1, 4, 9)), DateTime(2027, 1, 18, 9));
      expect(Repeat.daily.next(monday, DateTime(2030, 6, 1, 8)), DateTime(2030, 6, 1, 9));
    });

    test('a repeat begins on the first day it allows, reads back from its text, and an unknown one rings once', () {
      expect(Repeat.weekly([4]).first(monday), DateTime(2026, 12, 24, 9));
      expect(Repeat.weekly([1]).first(monday), monday);
      expect(Repeat.onWeekdays.first(DateTime(2026, 12, 26, 9)), DateTime(2026, 12, 28, 9));
      for (final t in ['daily', 'weekdays', 'weekly:1,4', 'monthly:31', 'yearly:2-29', 'days:3', 'weeks:2']) {
        expect(Repeat.parse(t)!.text, t);
      }
      for (final t in ['hourly', 'weekly:8', 'monthly:0', 'yearly:5', 'days:0', 'weeks:x', '']) {
        expect(Repeat.parse(t), isNull, reason: t);
      }
    });

    test('nine in the morning stays nine when the clocks change', () {
      final london = tz.getLocation('Europe/London');
      final clock = ZoneClock(london);
      for (final (day, before, after) in [(DateTime(2027, 3, 27), 9, 8), (DateTime(2027, 10, 30), 8, 9)]) {
        final at = clock.on(day.year, day.month, day.day, 9 * 60);
        final moment = Repeat.daily.next(at, at, clock: clock);
        final next = clock.read(moment);
        expect((at.toUtc().hour, moment.toUtc().hour), (before, after));
        expect((next.day, next.hour, next.minute), (day.day + 1, 9, 0));
        expect(clock.read(Repeat.weekly([clock.read(at).weekday]).next(at, at, clock: clock)).hour, 9);
      }
      // 1:30 is skipped on the day the clocks go forward, and is 1:30 again the day after.
      final skipped = clock.on(2027, 3, 28, 90);
      expect(clock.read(Repeat.daily.next(skipped, skipped, minutes: 90, clock: clock)), clock.read(clock.on(2027, 3, 29, 90)));
    });

    test('a repeat set in another time zone keeps the days and the time it was set for there', () async {
      await Zones.ready(['Asia/Karachi', 'America/New_York']);
      for (final name in ['Asia/Calcutta', 'Europe/Kiev', 'America/Buenos_Aires', 'Asia/Saigon', 'Asia/Rangoon', 'Asia/Katmandu']) {
        expect(Zones.clockOf(name).isHere, isFalse, reason: name);
      }
      addTearDown(() => Zones.here = null);
      // Monday 9:00 in Karachi is still Sunday in New York.
      final at = DateTime.utc(2026, 12, 21, 4).toLocal();
      final r = _reminder(at, repeat: Repeat.weekly([1]), until: '2026-12-28', clock: '09:00', zone: 'Asia/Karachi');
      Zones.here = 'America/New_York';
      expect(r.comingAfter(at), [DateTime.utc(2026, 12, 28, 4).toLocal()]);
    });

    test('a snooze still to come hides what rang before it, not what rings after', () {
      final r = _reminder(
        DateTime(2026, 12, 21, 7),
        repeat: Repeat.daily,
        snoozed: DateTime(2026, 12, 22, 8),
        snoozedAt: DateTime(2026, 12, 21, 7, 5),
      );
      expect(r.lastRing(DateTime(2026, 12, 21, 7, 10)), isNull);
      expect(r.lastRing(DateTime(2026, 12, 22, 7, 10)), DateTime(2026, 12, 22, 7));
      expect(r.lastRing(DateTime(2026, 12, 22, 8)), DateTime(2026, 12, 22, 8));
    });

    test('a snooze rings once more and leaves the repeat; a repeat stops after its last day', () {
      final snoozed = _reminder(monday, repeat: Repeat.weekly([1, 4]), snoozed: DateTime(2026, 12, 21, 10, 5));
      expect(snoozed.comingAfter(DateTime(2026, 12, 21, 9, 5)).take(3), [
        DateTime(2026, 12, 21, 10, 5),
        DateTime(2026, 12, 24, 9),
        DateTime(2026, 12, 28, 9),
      ]);
      expect(snoozed.lastRing(DateTime(2026, 12, 21, 9, 5)), isNull);
      expect(snoozed.lastRing(DateTime(2026, 12, 21, 11)), DateTime(2026, 12, 21, 10, 5));
      final ends = _reminder(monday, repeat: Repeat.daily, until: '2026-12-23');
      expect(ends.comingAfter(monday), [DateTime(2026, 12, 22, 9), DateTime(2026, 12, 23, 9)]);
      // Missed for days: only the last time is worth showing, and nothing after a week.
      expect(_reminder(monday, repeat: Repeat.daily).lastRing(DateTime(2027, 3, 1, 8)), DateTime(2027, 2, 28, 9));
      expect(_reminder(monday).lastRing(DateTime(2026, 12, 29)), isNull);
      expect(_reminder(monday, repeat: const Repeat.monthly(21)).lastRing(DateTime(2026, 12, 20)), isNull);
    });

    test('the quick choices and the snoozes follow the times of the day', () {
      const t = DayTimes.usual;
      List<DateTime> quick(DateTime now) => [for (final (_, at) in quickTimes(now, t, DateTime.monday)) at];
      final tuesday = DateTime(2026, 12, 22);
      expect(quick(DateTime(2026, 12, 22, 9)), [
        DateTime(2026, 12, 22, 13),
        DateTime(2026, 12, 23, 8),
        DateTime(2026, 12, 28, 8),
      ]);
      expect(quick(DateTime(2026, 12, 22, 12, 45)).first, DateTime(2026, 12, 22, 18));
      expect(quick(DateTime(2026, 12, 22, 19, 2)).first, DateTime(2026, 12, 22, 21, 5));
      expect(quick(DateTime(2026, 12, 22, 23)), hasLength(2));
      expect([for (final (name, _) in snoozeTimes(tuesday.add(const Duration(hours: 9)), t)) name], [
        '10 minutes',
        '1 hour',
        'This evening',
        'Tomorrow morning',
      ]);
      expect(snoozeTimes(tuesday.add(const Duration(hours: 20)), t), hasLength(3));
    });

    test('what a notice carries reads back, with the same id', () {
      final ring = RingData(reminderId: 'r', noteId: 'n', blockId: 'b', at: monday, title: 'دودھ', body: 'Home', canDone: false);
      final back = RingData.parse(ring.toJson())!;
      expect((back.id, back.blockId, back.at, back.title, back.canDone), (ring.id, 'b', monday, 'دودھ', false));
      expect(ring.later(monday.add(const Duration(minutes: 10))).id, isNot(ring.id));
      final press = ReminderPress.parse(ReminderPress(ring, ReminderPress.snooze60, monday).toJson())!;
      expect(press.until, DateTime(2026, 12, 21, 10));
      expect(RingData.parse('not ours'), isNull);
      final bare = ring.toJson(words: false);
      expect((bare.contains('دودھ'), RingData.parse(bare)!.noteId), (false, 'n'));
    });
  });

  group('kept', () {
    late Directory folder;
    late SettingsController settings;
    late AppController app;
    late Place top;

    Future<AppController> open({int upTo = AppDatabase.version}) async {
      final db = await AppDatabase.openWith(databaseFactoryFfi, '${folder.path}/keepflow.db', upTo: upTo);
      final a = AppController(AppRepository(db, Actor(settings.userId, 'Ali')), settings);
      await a.load();
      return a;
    }

    setUp(() async {
      folder = Directory.systemTemp.createTempSync('keepflow_reminders');
      SharedPreferences.setMockInitialValues({});
      settings = SettingsController(await SharedPreferences.getInstance());
      app = await open();
      top = Place.top(app.accounts.single.id);
    });

    tearDown(() async {
      await app.repo.db.close();
      folder.deleteSync(recursive: true);
    });

    Future<(String, List<Block>)> write(String title, [List<String> lines = const ['Milk', 'Bread']]) async {
      final d = NoteDoc.fresh(id: AppRepository.newId(), accountId: top.accountId!, newId: AppRepository.newId)
        ..setTitle(title);
      d
        ..paste(0, 0, 0, lines.join('\n'))
        ..everyLineToItem();
      await app.saveDoc(d.takeSave()!);
      return (d.id, await app.notes.blocks(d.id));
    }

    Future<Reminder> remind(String note, DateTime at, {String? line, Repeat? repeat, bool everyone = false}) async {
      final had = {for (final i in await app.reminders.active()) i.reminder.id};
      await app.addReminder(
        accountId: top.accountId!,
        noteId: note,
        blockId: line,
        time: ReminderTime(at, repeat: repeat),
        everyone: everyone,
      );
      return (await app.reminders.active()).map((i) => i.reminder).singleWhere((r) => !had.contains(r.id));
    }

    Future<List<DateTime>> planned(DateTime now) async => [
      for (final r in Reminders.plan(app, await app.reminders.active(), now)) r.at,
    ];

    final now = DateTime.now();
    final hourAgo = DateTime(now.year, now.month, now.day, now.hour - 1);
    final soon = now.add(const Duration(hours: 3));

    test('a note holds several and its item one, each named in its notice and set on the phone', () async {
      final (id, lines) = await write('Shopping');
      for (final h in [5, 4, 3]) {
        await remind(id, now.add(Duration(hours: h)));
      }
      await remind(id, now.add(const Duration(hours: 6)), line: lines.first.id);
      final rings = Reminders.plan(app, await app.reminders.active(), now);
      expect([for (final r in rings) (r.title, r.body)], [
        for (var i = 0; i < 3; i++) ('Shopping', 'My notes'),
        ('Milk', 'Shopping, in My notes'),
      ]);
      expect({for (final r in rings) r.id}, hasLength(4));
      final card = (await app.notes.inPlace(top)).items.single;
      expect((card.reminders, card.reminder!.at), (4, rings.first.at));
      expect((await app.search(const Place.home(), '', filter: const SearchFilter(hasReminder: true))).total, 1);
    });

    test('done ends a single one and moves a repeating one; undo brings back what was', () async {
      final (id, _) = await write('Bins');
      final once = await remind(id, hourAgo);
      final before = await app.doneReminder(once.id);
      expect(await app.reminders.active(), isEmpty);
      expect((await app.reminders.lastDone()).single.reminder.id, once.id);
      await app.undoDone(before!);
      expect((await app.reminders.active()).single.reminder.at, hourAgo);
      await app.removeReminder(once);
      expect(await app.reminders.lastDone(), isEmpty);

      final daily = await remind(id, hourAgo, repeat: Repeat.daily);
      await app.doneReminder(daily.id, rang: hourAgo);
      final next = (await app.reminders.active()).single.reminder;
      expect(next.at, DateTime(hourAgo.year, hourAgo.month, hourAgo.day + 1, hourAgo.hour));
      // The same notice pressed again on another device does not skip a day.
      expect(await app.doneReminder(daily.id, rang: hourAgo), isNull);
      expect((await app.reminders.active()).single.reminder.at, next.at);
    });

    test('done counts from when it was pressed, not from when the app heard of it', () async {
      final (id, _) = await write('Pills');
      final dayAgo = DateTime(hourAgo.year, hourAgo.month, hourAgo.day - 1, hourAgo.hour);
      final r = await remind(id, dayAgo, repeat: Repeat.daily);
      final before = await app.doneReminder(r.id, rang: dayAgo, when: dayAgo.add(const Duration(minutes: 5)));
      final left = (await app.reminders.active()).single.reminder;
      expect((before != null, left.at, left.overdue(now)), (true, hourAgo, true));
    });

    test('changing one that was removed meanwhile sets it anew', () async {
      final (id, _) = await write('Rent');
      final r = await remind(id, soon);
      await app.removeReminder(r);
      await app.changeReminder(r, ReminderTime(soon.add(const Duration(hours: 1))), everyone: false);
      expect((await app.reminders.active()).single.reminder.at, soon.add(const Duration(hours: 1)));
    });

    test('a snooze is kept in the row, or on this device when the reminder is for everyone', () async {
      final (id, _) = await write('Call');
      final mine = await remind(id, hourAgo, repeat: Repeat.daily);
      final all = await remind(id, hourAgo, everyone: true);
      await app.snoozeReminder(mine.id, soon);
      await app.snoozeReminder(all.id, soon);
      final rows = {for (final r in await app.repo.db.query('reminders')) r['id']: r};
      expect((rows[mine.id]!['snoozed_until'], rows[all.id]!['snoozed_until']), (toIso(soon), null));
      expect(rows[mine.id]!['at'], toIso(hourAgo));
      expect((await planned(now)).take(2), [soon, soon]);
      expect([for (final i in await app.reminders.active()) i.reminder.due], [soon, soon]);
      await app.doneReminder(all.id);
      await app.doneReminder(mine.id);
      expect((await app.reminders.active()).single.reminder.snoozedUntil, isNull);
    });

    test('in the trash, in a trashed category, without its line or for someone else, it does not ring', () async {
      final (id, lines) = await write('Garden');
      final sub = await app.addCategory(top, name: 'Outside');
      await remind(id, soon);
      await remind(id, soon, line: lines.last.id);
      final note = (await app.notes.note(id))!;
      await app.moveNote(note, sub);
      expect(await planned(now), hasLength(2));
      await app.trash(sub);
      expect(await planned(now), isEmpty);
      await app.restore(sub);
      await app.trashNote(note);
      expect(await planned(now), isEmpty);
      await app.untrashNote(note);
      await app.archiveNote(note, true);
      expect(await planned(now), hasLength(2));
      await app.changeNote(id, (doc) => doc.remove(doc.indexOf(lines.last.id)));
      expect(await planned(now), hasLength(1));
      await app.repo.db.update('reminders', {'user_id': 'someone else'});
      expect(await planned(now), isEmpty);
      expect((await app.notes.archived()).items.single.reminder, isNull);
      await app.repo.db.update('reminders', {'user_id': settings.userId});
      await app.deleteNoteForever(note);
      expect(await app.repo.db.query('reminders', where: 'deleted_at IS NULL'), isEmpty);
    });

    test('with more than the phone holds, every reminder keeps its next time', () async {
      final (id, _) = await write('Many');
      await remind(id, soon, repeat: Repeat.daily);
      await remind(id, soon.add(const Duration(days: 90)));
      final rings = Reminders.plan(app, await app.reminders.active(), now, most: 10);
      expect(rings, hasLength(10));
      expect(rings.last.at, soon.add(const Duration(days: 90)));
    });

    test('a version 5 database comes through the upgrade as it was, and its backup restores', () async {
      await app.repo.db.close();
      folder.deleteSync(recursive: true);
      folder = Directory.systemTemp.createTempSync('keepflow_reminders');
      final db = await AppDatabase.openWith(databaseFactoryFfi, '${folder.path}/keepflow.db', upTo: 5);
      final repo = AppRepository(db, Actor(settings.userId, 'Ali'));
      final account = await repo.createAccount('Work');
      await db.insert('notes', {
        'id': 'n1',
        'account_id': account.id,
        'title': 'Written in Phase 6',
        'edited_at': isoNow(),
        'created_at': isoNow(),
        'updated_at': isoNow(),
      });
      await db.insert('note_blocks', {
        'id': 'b1',
        'account_id': account.id,
        'note_id': 'n1',
        'text': 'پہلی سطر',
        'created_at': isoNow(),
        'updated_at': isoNow(),
      });
      final old = [...AppRepository.backupTables]..removeWhere(const {'reminders', 'note_files', 'note_versions', 'activity'}.contains);
      final before = {for (final t in old) t: await db.query(t)};
      await db.close();

      app = await open();
      expect(await app.repo.db.getVersion(), AppDatabase.version);
      for (final t in old) {
        expect(withoutLater(t, await app.repo.db.query(t)), withoutLater(t, before[t]!), reason: t);
      }
      top = Place.top(account.id);
      await remind('n1', soon, repeat: Repeat.daily);
      expect(await app.repo.db.query('sync_outbox', where: "tbl = 'reminders'"), hasLength(1));
      final backup = await app.repo.dump();
      await app.repo.restore(before);
      expect(await app.repo.db.query('reminders'), isEmpty);
      await app.repo.restore(backup);
      await app.reload();
      expect((await app.reminders.active()).single.noteTitle, 'Written in Phase 6');
    });
  });
}
