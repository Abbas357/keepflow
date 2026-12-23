import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:keepflow/data/db/app_database.dart';
import 'package:keepflow/data/models/models.dart';
import 'package:keepflow/data/repositories/app_repository.dart';
import 'package:keepflow/state/app_controller.dart';
import 'package:keepflow/state/marked_text.dart';
import 'package:keepflow/state/note_doc.dart';
import 'package:keepflow/state/note_order.dart';
import 'package:keepflow/state/search.dart';
import 'package:keepflow/state/settings_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'settle.dart';

void main() {
  sqfliteFfiInit();

  /// The words [query] marks in [text].
  List<String> marked(String query, String text) => [
    for (final (a, b) in SearchQuery.parse(query).ranges(text)) text.substring(a, b),
  ];
  bool finds(String query, String text) => SearchQuery.parse(query).matches(text);

  group('words', () {
    test('the box is read as words, phrases and words left out', () {
      List<String> needles(List<SearchTerm> t) => [for (final x in t) x.needle];
      final q = SearchQuery.parse('milk -almond "to buy" -"soy milk"');
      expect(needles(q.want), [' milk', ' to buy ']);
      expect(needles(q.without), [' almond', ' soy milk ']);
      // A quote still being typed; a dash alone; signs alone; the same word twice; a phone's curly quotes.
      expect(needles(SearchQuery.parse('"to bu').want), [' to bu']);
      expect(SearchQuery.parse(' - "" +!  ').isEmpty, isTrue);
      expect(needles(SearchQuery.parse('Milk milk').want), [' milk']);
      expect(needles(SearchQuery.parse('“to buy”').want), [' to buy ']);
      expect(SearchQuery.parse(List.generate(500, (i) => 'w$i').join(' ')).want, hasLength(SearchQuery.maxTerms));
    });

    test('a word matches from its start, in any script, whatever the capitals, accents and vowel marks', () {
      expect(finds('gro', 'Buy Groceries'), isTrue);
      expect(finds('ceries', 'Groceries'), isFalse);
      expect(finds('"gro"', 'Groceries'), isFalse);
      expect(finds('-almond milk', 'Almonds, milk'), isFalse);
      expect(finds('"to buy"', 'to (buy)'), isTrue);
      expect(finds('"to buy"', 'buy to'), isFalse);
      expect(finds('resume', 'My Résumé'), isTrue);
      expect(finds('RÉSUMÉ', 'resume'), isTrue);
      expect(finds('resume', 're\u0301sume\u0301'), isTrue);
      expect(finds('strasse', 'Hauptstr. Straße'), isTrue);
      expect(finds('istanbul', 'İstanbul'), isTrue);
      expect(finds('nguyen', 'Nguyễn'), isTrue);
      expect(finds('οδος', 'ΟΔΌΣ'), isTrue);
      expect(finds('елка', 'Ёлка'), isTrue);
      expect(finds('ecole', "l'école"), isTrue);
      // Urdu with and without its vowel marks, either way round, and a letter typed as one sign or two.
      expect(finds('اردو', 'اُردُو زبان'), isTrue);
      expect(finds('اُردُو', 'اردو زبان'), isTrue);
      expect(finds('آم', 'ا\u0653م'), isTrue);
      expect(finds('آم', 'ام'), isFalse);
      expect(finds('مُحَمَّد', 'محمد'), isTrue);
      expect(finds('会议', '下午的会议纪要'), isTrue);
      expect(finds('议会', '下午的会议纪要'), isFalse);
      expect(finds('की', 'कि'), isFalse);
      expect(finds('🎂', 'cake🎂 party'), isTrue);
    });

    test('what is marked is exactly what matched, in the text as it is written', () {
      expect(marked('gro buy', 'Buy Groceries, groats'), ['Buy', 'Gro', 'gro']);
      expect(marked('resum', 'My Résumé'), ['Résum']);
      expect(marked('resume', 'the re\u0301sume\u0301!'), ['re\u0301sume\u0301']);
      expect(marked('"to buy"', 'things to, buy'), ['to, buy']);
      expect(marked('اردو', 'یہ اُردُو ہے'), ['اُردُو']);
      expect(marked('stras', 'Straße'), ['Straß']);
      expect(marked('party', '🎂🎂 party'), ['party']);
      expect(marked('mil milk', 'milk'), ['milk']);
      expect(marked('-milk', 'milk'), isEmpty);
    });

    test('found inside a note as typed: in the middle of words, signs and spaces counted', () {
      List<String> found(String what, String text) => [for (final (a, b) in findIn(text, what)) text.substring(a, b)];
      expect(found('oa', 'Oats, a boat'), ['Oa', 'oa']);
      expect(found('sume', 'Résumé'), ['sumé']);
      expect(found('ts, a', 'Oats, a boat'), ['ts, a']);
      expect(found('aa', 'aaaa'), ['aa', 'aa']);
      expect(found('', 'aaaa'), isEmpty);
    });

    test('a long line is cut to show its match, never in the middle of a character', () {
      final text = '${'lorem ipsum ' * 40}needle ${'dolor ' * 100}';
      final cut = snippet(MarkedText(text), SearchQuery.parse('needle')).text;
      expect(cut, startsWith('… '));
      expect(cut.indexOf('needle'), lessThan(70));
      expect(marked('needle', cut), ['needle']);
      final joined = snippet(MarkedText('${'🎂' * 200}会议'), SearchQuery.parse('会议')).text;
      expect(joined.runes.any((r) => r >= 0xD800 && r <= 0xDFFF), isFalse);
      expect(marked('会议', joined), ['会议']);
      expect(snippet(MarkedText('short needle'), SearchQuery.parse('needle')).text, 'short needle');
      // Its formatting goes with its letters.
      final at = text.indexOf('needle');
      final bold = snippet(MarkedText(text).add(MarkKind.bold, at, at + 6), SearchQuery.parse('needle'));
      expect(bold.marks.single, Mark(MarkKind.bold, bold.text.indexOf('needle'), bold.text.indexOf('needle') + 6));
    });

    test('Edited runs by whole days, the week from the day it starts on', () {
      final now = DateTime(2026, 12, 23, 15, 30);
      (DateTime, DateTime)? of(EditedWhen w, [(DateTime, DateTime)? days]) =>
          SearchFilter.none.withEdited(w, days).bounds(now, DateTime.monday);
      expect(of(EditedWhen.today), (DateTime(2026, 12, 23), DateTime(2026, 12, 24)));
      expect(of(EditedWhen.week), (DateTime(2026, 12, 21), DateTime(2026, 12, 28)));
      expect(of(EditedWhen.month), (DateTime(2026, 12), DateTime(2027)));
      expect(of(EditedWhen.range, (DateTime(2026, 11, 2), DateTime(2026, 11, 2))), (
        DateTime(2026, 11, 2),
        DateTime(2026, 11, 3),
      ));
      expect(
        SearchFilter.none.withEdited(EditedWhen.week).bounds(DateTime(2026, 12, 20), DateTime.sunday)!.$1,
        DateTime(2026, 12, 20),
      );
    });
  });

  test('Replace all changes every match, marks and ticks stay, and Undo puts all of it back', () {
    var ids = 0;
    final d = NoteDoc.fresh(id: 'n1', accountId: 'a1', newId: () => 'b${++ids}')..setTitle('Tea and tea');
    d.paste(0, 0, 0, [for (var i = 0; i < 5; i++) 'tea, Téa $i'].join('\n'));
    d.setKind(1, BlockKind.check);
    d.tick(1);
    d.setMarked(2, d.blocks[2].marked.add(MarkKind.bold, 0, 3).add(MarkKind.link, 5, 8, 'https://tea.example'));
    List<(String, int, int)> found(String what) => [
      for (final (a, b) in findIn(d.title, what)) (NoteDoc.titleFocus, a, b),
      for (final x in d.blocks)
        for (final (a, b) in findIn(x.text, what)) (x.id, a, b),
    ];
    final before = [d.title, for (final b in d.blocks) b.text];
    final marks = d.blocks[2].marks;
    final all = found('tea');
    expect(all, hasLength(12));

    final swaps = d.replace(all, 'coffee');
    expect(d.title, 'coffee and coffee');
    expect(d.blocks[4].text, 'coffee, coffee 4');
    expect(found('tea'), isEmpty);
    expect(d.blocks[1].checked, isTrue);
    expect(d.blocks[2].marked.marks, const [
      Mark(MarkKind.bold, 0, 6),
      Mark(MarkKind.link, 8, 14, 'https://tea.example'),
    ]);

    // A line typed in since keeps what was typed.
    d.undoReplace(swaps);
    expect([d.title, for (final b in d.blocks) b.text], before);
    expect(d.blocks[2].marks, marks);
    final again = d.replace(found('tea'), 'coffee');
    d.setText(0, 'something else');
    d.undoReplace(again);
    expect(d.blocks[0].text, 'something else');
    expect(d.blocks[1].text, before[2]);

    d.setText(0, 'x' * 9999);
    final now = [for (final b in d.blocks) b.text];
    expect(() => d.replace(found('x'), 'yy'), throwsA(isA<LimitProblem>()));
    expect([for (final b in d.blocks) b.text], now);
  });

  test('what is put in takes the marks of the words it replaces, in any script', () {
    MarkedText swap(MarkedText m, String what, String by) => m.replaceAll(findIn(m.text, what), by);
    const bold = MarkKind.bold;
    // Inside a longer bold run, and beside one.
    expect(swap(MarkedText('🎂 buy tea now').add(bold, 0, 9), 'tea', 'milk'), MarkedText('🎂 buy milk now').add(bold, 0, 10));
    expect(swap(MarkedText('tea now').add(bold, 4, 7), 'tea', 'milk'), MarkedText('milk now').add(bold, 5, 8));
    // Bold on part of it only: the new words are plain.
    expect(swap(MarkedText('tea').add(bold, 0, 1), 'tea', 'milk'), MarkedText('milk'));
    expect(swap(MarkedText('a tea b').add(bold, 0, 7), 'tea ', ''), MarkedText('a b').add(bold, 0, 3));
    expect(swap(MarkedText('اُردُو زبان').add(bold, 0, 4), 'اردو', 'نئی'), MarkedText('نئی زبان').add(bold, 0, 3));
    // Half of a letter as it is seen: the other half stays.
    expect(swap(MarkedText('कि x').add(bold, 2, 3), 'क', 'ग').text, 'गि x');
  });

  group('in the database', () {
    late AppController app;
    late Directory folder;
    const home = Place.home();

    Future<AppController> open(String path, {int upTo = AppDatabase.version}) async {
      SharedPreferences.setMockInitialValues({});
      final settings = SettingsController(await SharedPreferences.getInstance());
      final db = await AppDatabase.openWith(databaseFactoryFfi, path, upTo: upTo);
      final a = AppController(AppRepository(db, Actor(settings.userId, 'Ali')), settings);
      await (upTo < AppDatabase.version ? writingOld(db, a.load) : a.load());
      return a;
    }

    setUp(() async {
      folder = Directory.systemTemp.createTempSync('keepflow_search');
      app = await open('${folder.path}/keepflow.db');
    });
    tearDown(() async {
      await app.repo.db.close();
      folder.deleteSync(recursive: true);
    });

    /// "[x] eggs" is a ticked item.
    Future<Note> write(Place p, String title, [List<String> lines = const []]) async {
      final d = NoteDoc.fresh(
        id: AppRepository.newId(),
        accountId: p.accountId!,
        categoryId: p.categoryId,
        newId: AppRepository.newId,
      )..setTitle(title);
      if (lines.isNotEmpty) d.paste(0, 0, 0, [for (final l in lines) l.replaceFirst('[x] ', '')].join('\n'));
      for (final (i, l) in lines.indexed) {
        if (l.startsWith('[x] ')) {
          d.setKind(i, BlockKind.check);
          d.tick(i);
        }
      }
      await app.saveDoc(d.takeSave()!);
      return (await app.notes.note(d.id))!;
    }

    Future<List<String>> found(Place scope, String query, [SearchFilter filter = SearchFilter.none]) async => [
      for (final i in (await app.search(scope, query, filter: filter)).items) i.note.title,
    ];

    test('ticked, archived, across lines, left out, and where it looks', () async {
      final family = await app.addCategory(home, name: 'Family');
      final shopping = await app.addCategory(family, name: 'Shopping');
      final weekly = await app.addCategory(shopping, name: 'Weekly');
      final work = await app.addCategory(home, name: 'Work');
      final old = await write(shopping, 'Old list', ['bread', '[x] cardamom']);
      await app.archiveNote(old, true);
      final hit = (await app.search(home, 'cardam')).items.single;
      expect(hit.note.archivedAt, isNotNull);
      expect([for (final l in hit.lines) (l.text, l.checked)], [('cardamom', true)]);

      await write(shopping, 'Corner shop', ['things to buy', 'milk']);
      await write(weekly, 'Every Friday', ['milk', 'to buy: almond paste']);
      await write(work, 'Kitchen', ['Milk for the office', 'nothing to buy']);
      expect(await found(home, 'milk -almond "to buy"'), ['Kitchen', 'Corner shop']);
      expect(await found(shopping, 'milk'), ['Every Friday', 'Corner shop']);
      expect(await found(home, 'milk'), ['Kitchen', 'Every Friday', 'Corner shop']);
      expect(await found(weekly, 'shop'), isEmpty);
      // Not across two lines.
      expect(await found(home, '"buy milk"'), isEmpty);

      final tiles = app.tree.search(home, 'week');
      expect(tiles.single.pathText, 'Family > Shopping > Weekly');
      expect(app.tree.search(home, '-week'), isEmpty);
    });

    test('a match in the title comes first, then the last edited', () async {
      final p = Place.top(app.accounts.single.id);
      await write(p, 'Budget');
      await write(p, 'First', ['the budget']);
      await write(p, 'Second', ['a budget']);
      expect(await found(home, 'budg'), ['Budget', 'Second', 'First']);
    });

    test('a match far into a very long note still shows its line', () async {
      final p = Place.top(app.accounts.single.id);
      await write(p, 'Long', [for (var i = 0; i < 70; i++) 'filler ' * 900, 'the needle at the end']);
      expect((await app.search(home, 'needle')).items.single.lines.single.text, 'the needle at the end');
    });

    test('the chips narrow the words and each other, and work alone', () async {
      final p = Place.top(app.accounts.single.id);
      final sub = await app.addCategory(p, name: 'Sub');
      final amber = await write(p, 'Amber', ['tea']);
      final inSub = await write(sub, 'Amber below', ['[x] tea']);
      await write(p, 'Plain', ['tea']);
      await app.colorNote(amber, 'amber');
      await app.colorNote(inSub, 'amber');
      const none = SearchFilter.none;
      expect(await found(sub, '', none.withColor(('amber',))), ['Amber below']);
      expect(await found(home, '', none.withColor(('amber',))), ['Amber below', 'Amber']);
      expect(await found(home, '', none.withColor((null,))), ['Plain']);
      expect(await found(home, 'tea', none.withList(true)), ['Amber below']);
      expect(await found(home, 'tea', none.withEdited(EditedWhen.today)), hasLength(3));
      final past = none.withEdited(EditedWhen.range, (DateTime(2020), DateTime(2020, 2)));
      expect(await found(home, '', past), isEmpty);
      expect(await found(home, '', none.withWriter(app.settings.userId)), hasLength(3));
      expect(await found(home, '', none.withWriter('someone')), isEmpty);

      await app.pinNote(amber, true);
      expect(await found(home, '', none.withPinned(true)), ['Amber']);
      await app.archiveNote(amber, true);
      expect(await found(home, 'tea', none.withArchived(true)), ['Amber']);
      await app.trashNote(inSub);
      expect(await found(home, 'tea'), ['Plain', 'Amber']);
      expect(await found(home, 'tea', none.withTrashed(true)), ['Amber below']);
      expect(await found(sub, '', none.withTrashed(true)), ['Amber below']);
      expect(await found(home, ''), isEmpty);
    });

    test('its table follows every change, is built again when empty, and never leaves the device', () async {
      final p = Place.top(app.accounts.single.id);
      final n = await write(p, 'Plan', ['one', 'two']);
      expect(await found(home, 'two'), ['Plan']);
      final d = NoteDoc.load(n, await app.notes.blocks(n.id), newId: AppRepository.newId)..setText(1, 'three');
      await app.saveDoc(d.takeSave()!);
      expect(await found(home, 'two'), isEmpty);
      expect((await app.search(home, 'three')).items.single.lines.single.text, 'three');
      // The lines of a card are counted in the table, so an order that changed must reach it.
      d.move(1, 0);
      await app.saveDoc(d.takeSave()!);
      expect((await app.search(home, 'three')).items.single.lines.single.text, 'three');

      final db = app.repo.db;
      await db.delete('note_search');
      expect(await found(home, 'three'), ['Plan']);
      expect(await db.query('sync_outbox', where: "tbl = 'note_search'"), isEmpty);
      expect((await app.repo.dump()).keys, isNot(contains('note_search')));
      // Gone for good: its words are nowhere.
      await app.deleteNoteForever(n);
      expect(await db.query('note_search'), isEmpty);
      expect(await found(home, 'plan'), isEmpty);
      expect(await db.query('note_search'), isEmpty);
    });

    test('a version 3 database comes through the upgrade as it was, and is searched', () async {
      await app.repo.db.close();
      final path = '${folder.path}/old.db';
      app = await open(path, upTo: 3);
      final p = Place.top(app.accounts.single.id);
      await writingOld(app.repo.db, () => write(p, 'Written in Phase 3', ['Résumé', '[x] لکھا ہوا']));
      final before = {for (final t in AppRepository.backupTables) if (!const {'reminders', 'note_files', 'note_versions', 'activity'}.contains(t)) t: await app.repo.db.query(t)};
      await app.repo.db.close();
      app = await open(path);
      expect(await app.repo.db.getVersion(), AppDatabase.version);
      for (final t in before.keys) {
        expect(withoutLater(t, await app.repo.db.query(t)), withoutLater(t, before[t]!), reason: t);
      }
      expect(await found(home, 'resume لکھا'), ['Written in Phase 3']);
      await app.repo.restore(before);
      await app.reload();
      expect(await found(home, 'resume'), ['Written in Phase 3']);
    });

    test('either kind of version 4, with search or with the orders, gets what it lacks', () async {
      Future<void> check() async {
        expect(await app.repo.db.getVersion(), AppDatabase.version);
        final p = Place.top(app.accounts.single.id);
        final page = await app.notes.inPlace(p, sort: NoteSort.title);
        expect([for (final i in page.items) i.note.title], ['Note 2', 'Note 10']);
        expect(await found(home, 'resume'), ['Note 10']);
        final n = page.items.last.note;
        final doc = NoteDoc.load(n, await app.notes.blocks(n.id), newId: AppRepository.newId)..setTitle('Note 1');
        await app.saveDoc(doc.takeSave()!);
        expect([for (final i in (await app.notes.inPlace(p, sort: NoteSort.title)).items) i.note.title], ['Note 1', 'Note 2']);
        expect(await found(home, '"note 1"'), ['Note 1']);
      }

      for (final orders in [true, false]) {
        await app.repo.db.close();
        final path = '${folder.path}/four_$orders.db';
        app = await open(path, upTo: orders ? 4 : 5);
        final p = Place.top(app.accounts.single.id);
        await writingOld(app.repo.db, () async {
          await write(p, 'Note 10', ['Résumé']);
          await write(p, 'Note 2');
        });
        final db = app.repo.db;
        if (!orders) {
          for (final r in await db.query('sqlite_master', where: "name LIKE 'note_keys%' OR name LIKE 'idx_notes_%ed'")) {
            if (r['type'] != 'table') await db.execute('DROP ${r['type']} ${r['name']}');
          }
          await db.execute('DROP TABLE note_keys');
          await db.setVersion(4);
        }
        await db.close();
        app = await open(path);
        await check();
      }
    });

    test('250 results are three pages; with 5,000 notes a new letter answers in under 100 ms', () async {
      final db = app.repo.db;
      final top = await app.addCategory(home, name: 'Big');
      final sub = await app.addCategory(top, name: 'Under');
      const words = ['meeting', 'budget', 'garden', 'milk', 'invoice', 'travel', 'ملاقات', 'résumé', 'paint', 'notes'];
      final now = isoNow();
      final batch = db.batch();
      for (var i = 0; i < 5000; i++) {
        batch.insert('notes', {
          'id': 'n$i',
          'account_id': top.accountId,
          'category_id': i.isEven ? null : sub.categoryId,
          'title': '${words[i % 10]} $i${i < 250 ? ' zebra' : ''}',
          'position': i.toDouble(),
          'edited_at': now,
          'created_at': now,
          'updated_at': now,
        });
        for (var k = 0; k < 8; k++) {
          batch.insert('note_blocks', {
            'id': 'b$i-$k',
            'account_id': top.accountId,
            'note_id': 'n$i',
            'text': [for (var w = 0; w < 12; w++) words[(i + k * w) % 10]].join(' '),
            'position': k.toDouble(),
            'created_at': now,
            'updated_at': now,
          });
        }
      }
      await batch.commit(noResult: true);
      await app.notes.fillSearch();

      final zebras = await app.search(home, 'zebra', page: 3);
      expect((zebras.total, zebras.pages, zebras.items.length), (250, 3, 50));

      // The best of three, so another program on the computer does not decide it.
      for (final scope in [home, sub]) {
        for (final q in ['m', 'me', 'milk b', 'zebra']) {
          var best = 1 << 30;
          for (var turn = 0; turn < 3; turn++) {
            final clock = Stopwatch()..start();
            final p = await app.search(scope, q);
            clock.stop();
            expect(p.total, greaterThan(0));
            if (clock.elapsedMilliseconds < best) best = clock.elapsedMilliseconds;
          }
          printOnFailure('$scope "$q": $best ms');
          expect(best, lessThan(100), reason: '$scope "$q"');
        }
      }
    });
  });
}
