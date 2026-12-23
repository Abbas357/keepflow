import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:keepflow/data/db/app_database.dart';
import 'package:keepflow/data/models/models.dart';
import 'package:keepflow/data/repositories/app_repository.dart';
import 'package:keepflow/state/app_controller.dart';
import 'package:keepflow/state/note_doc.dart';
import 'package:keepflow/state/settings_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'settle.dart';

void main() {
  sqfliteFfiInit();

  var ids = 0;
  String newId() => 'b${(++ids).toString().padLeft(5, '0')}';

  /// A note from lines written as they would be typed: "  [x] eggs" is a ticked item one level in, "milk" text.
  NoteDoc doc(List<String> lines, {String id = 'n1'}) {
    final d = NoteDoc.fresh(id: id, accountId: 'a1', newId: newId);
    d.paste(0, 0, 0, [for (final l in lines) l.trimLeft().replaceFirst(RegExp(r'^\[[ x]\] '), '')].join('\n'));
    for (final (i, l) in lines.indexed) {
      final item = RegExp(r'^( *)\[([ x])\] ').firstMatch(l);
      if (item == null) continue;
      d.blocks[i]
        ..kind = BlockKind.check
        ..indent = item.group(1)!.length ~/ 2
        ..checked = item.group(2) == 'x';
    }
    d.takeSave();
    // As if written: from here a save holds only what changed.
    d.saved({for (final b in d.blocks) b.id: '2026-12-01T00:00:00.000Z'}, '2026-12-01T00:00:00.000Z');
    return d;
  }

  /// The note as it shows in [mode]: the same form as [doc] takes, with "Ticked 2" for a "Ticked" line.
  List<String> shown(NoteDoc d, [String mode = CheckedMode.stay, Set<String> folded = const {}]) => [
    for (final r in d.view(mode, folded: folded))
      if (!r.isBlock)
        'Ticked ${r.ticked}${r.folded ? ' folded' : ''}'
      else if (d.blocks[r.block].isItem)
        '${'  ' * r.depth}[${d.blocks[r.block].checked ? 'x' : ' '}] ${d.blocks[r.block].text}'
      else
        d.blocks[r.block].text,
  ];

  bool inOrder(NoteDoc d) =>
      [for (var i = 1; i < d.blocks.length; i++) d.blocks[i - 1].position < d.blocks[i].position].every((x) => x);

  group('depth and parents', () {
    test('Tab goes one level under the item above, three at most; Shift+Tab comes back, children with it', () {
      final d = doc(['Shop', '[ ] fruit', '[ ] apples', '[ ] pears', '[ ] bread']);
      expect(() => d.indent(1, 1), throwsA(NoteDoc.notUnder));
      d.indent(2, 1);
      d.indent(3, 1);
      d.indent(3, 1);
      expect(shown(d), ['Shop', '[ ] fruit', '  [ ] apples', '    [ ] pears', '[ ] bread']);
      expect(() => d.indent(3, 1), throwsA(NoteDoc.notUnder));
      d.indent(4, 1);
      d.indent(4, 1);
      d.indent(4, 1);
      expect(d.blocks[4].indent, 3);
      // A fourth level is refused, and nothing moved.
      expect(() => d.indent(4, 1), throwsA(NoteDoc.tooDeep));
      expect(() => d.indent(2, 1), throwsA(NoteDoc.tooDeep));
      expect([for (final b in d.blocks) b.indent], [0, 0, 1, 2, 3]);

      d.indent(2, -1);
      expect(shown(d), ['Shop', '[ ] fruit', '[ ] apples', '  [ ] pears', '    [ ] bread']);
      // Text has no depth.
      d.indent(0, 1);
      expect(d.blocks[0].indent, 0);
    });

    test('ticking a parent ticks its children; unticking one child unticks the parents above it', () {
      final d = doc(['[ ] trip', '  [ ] pack', '    [ ] socks', '    [ ] shirts', '  [ ] tickets', '[ ] after']);
      expect(d.childrenEnd(0), 5);
      expect(d.childrenEnd(1), 4);
      expect(d.parentsOf(3), [1, 0]);
      expect(d.parentsOf(5), isEmpty);

      d.tick(1);
      expect(shown(d), ['[ ] trip', '  [x] pack', '    [x] socks', '    [x] shirts', '  [ ] tickets', '[ ] after']);
      d.tick(0);
      expect(d.tally, (5, 6));
      d.tick(2);
      expect(shown(d), ['[ ] trip', '  [ ] pack', '    [ ] socks', '    [x] shirts', '  [x] tickets', '[ ] after']);
      // Unticking a parent unticks what is under it.
      d.tick(0, to: true);
      d.tick(0);
      expect(d.tally, (0, 6));
      // A tick is a change to the item's own row: the note's row is not written.
      d.takeSave();
      d.tick(5);
      final save = d.takeSave()!;
      expect(save.words, isFalse);
      expect(save.title, isNull);
      expect([for (final b in save.blocks) b['id']], [d.blocks[5].id]);
    });

    test('Enter makes the next item; in an empty one it steps out, then turns into text', () {
      final d = doc(['[ ] milk', '  [ ] oat']);
      expect(d.splitLines(1, 'oat\n', 4), const Caret(2, 0));
      expect(shown(d), ['[ ] milk', '  [ ] oat', '  [ ] ']);
      expect(d.splitLines(2, '\n', 1), const Caret(2, 0));
      expect(shown(d), ['[ ] milk', '  [ ] oat', '[ ] ']);
      expect(d.splitLines(2, '\n', 1), const Caret(2, 0));
      expect(shown(d), ['[ ] milk', '  [ ] oat', '']);
      // A ticked item split at its end makes an open one.
      d.tick(0);
      d.splitLines(0, 'milk\n', 5);
      expect(shown(d).take(2), ['[x] milk', '[ ] ']);
    });

    test('"[] " typed at the start, the shortcut, pasting many lines and the whole-note turns', () {
      final d = doc(['bread', 'eggs', '']);
      expect(d.typed(0, '[] bread'), 3);
      expect(d.typed(1, '[ ] eggs'), 4);
      expect(shown(d), ['[ ] bread', '[ ] eggs', '']);
      // Typed again inside an item, it is just text.
      expect(d.typed(0, '[] bread'), 0);
      expect(d.blocks[0].text, '[] bread');
      d.setText(0, 'bread');

      d.paste(1, 4, 4, '\nbutter\njam');
      expect(shown(d), ['[ ] bread', '[ ] eggs', '[ ] butter', '[ ] jam', '']);
      d.toggleItems([1, 2]);
      expect(shown(d), ['[ ] bread', 'eggs', 'butter', '[ ] jam', '']);
      d.toggleItems([0, 1, 2]);
      expect(shown(d), ['[ ] bread', '[ ] eggs', '[ ] butter', '[ ] jam', '']);
      d.itemsToText();
      expect(shown(d), ['bread', 'eggs', 'butter', 'jam', '']);
      // Every line with words in it; the empty one stays text.
      d.everyLineToItem();
      expect(shown(d), ['[ ] bread', '[ ] eggs', '[ ] butter', '[ ] jam', '']);
      // Backspace at the start of an item: text first, then a join.
      d.setKind(3, BlockKind.text);
      expect(d.join(3), const Caret(2, 6));
      expect(shown(d), ['[ ] bread', '[ ] eggs', '[ ] butterjam', '']);
    });
  });

  group('showing ticked items', () {
    final lines = ['Week', '[x] milk', '[ ] bread', '  [x] brown', '  [ ] white', '[x] eggs', 'Later', '[x] call'];

    test('in place, at the bottom of each list under "Ticked", or hidden; unticked, an item is back in place', () {
      final d = doc(lines);
      expect(shown(d), lines);
      expect(shown(d, CheckedMode.bottom), [
        'Week',
        '[ ] bread',
        '  [ ] white',
        'Ticked 3',
        '[x] milk',
        '[x] brown',
        '[x] eggs',
        'Later',
        'Ticked 1',
        '[x] call',
      ]);
      expect(shown(d, CheckedMode.bottom, {d.blocks[1].id}).take(5), [
        'Week',
        '[ ] bread',
        '  [ ] white',
        'Ticked 3 folded',
        'Later',
      ]);
      expect(shown(d, CheckedMode.hide), ['Week', '[ ] bread', '  [ ] white', 'Later']);
      // A mode this version does not know shows them in place.
      expect(shown(d, 'someday'), lines);

      final order = [for (final b in d.blocks) b.id];
      d.tick(5, to: false);
      expect(shown(d, CheckedMode.bottom).take(4), ['Week', '[ ] bread', '  [ ] white', '[ ] eggs']);
      expect([for (final b in d.blocks) b.id], order);
      expect(shown(d), [...lines.take(5), '[ ] eggs', ...lines.skip(6)]);
    });

    test('Untick all and Delete ticked, and Undo puts every one back in place', () {
      final d = doc(lines);
      final before = [for (final b in d.blocks) (b.id, b.position, b.text, b.checked, b.indent)];
      final unticked = d.untickAll();
      expect(unticked, hasLength(4));
      expect(d.tally, (0, 6));
      d.tickAgain(unticked);
      expect([for (final b in d.blocks) (b.id, b.position, b.text, b.checked, b.indent)], before);

      final gone = d.removeTicked();
      expect(shown(d), ['Week', '[ ] bread', '  [ ] white', 'Later']);
      final save = d.takeSave()!;
      expect(save.removed, hasLength(4));
      d.bringBack(gone);
      expect([for (final b in d.blocks) (b.id, b.position, b.text, b.checked, b.indent)], before);
      expect(d.takeSave()!.blocks, hasLength(4));

      // A list that was all ticked keeps a line to type in, which goes again with Undo.
      final all = doc(['[x] a', '[x] b']);
      final went = all.removeTicked();
      expect(shown(all), ['[ ] ']);
      all.bringBack(went);
      expect(shown(all), ['[x] a', '[x] b']);
    });
  });

  group('moving with children', () {
    test('Alt+Down takes a parent past the next item and its children, keeping their depth; Alt+Up brings it back', () {
      final d = doc(['[ ] a', '  [ ] a1', '    [ ] a2', '[ ] b', '  [ ] b1', 'text']);
      final moved = [for (final b in d.blocks.take(3)) b.id];
      expect(d.moveUnit(0, up: false), 2);
      expect(shown(d), ['[ ] b', '  [ ] b1', '[ ] a', '  [ ] a1', '    [ ] a2', 'text']);
      expect([for (final b in d.blocks.skip(2).take(3)) b.id], moved);
      expect(inOrder(d), isTrue);
      // Only the moved lines got new positions.
      expect(d.takeSave()!.blocks.map((b) => b['id']).toSet(), moved.toSet());
      expect(d.moveUnit(2, up: true), 0);
      expect(shown(d), ['[ ] a', '  [ ] a1', '    [ ] a2', '[ ] b', '  [ ] b1', 'text']);
      expect(d.moveUnit(0, up: true), isNull);
    });

    test('a last child goes down into the next item, a first child up into the one before; text moves too', () {
      final d = doc(['[ ] a', '  [ ] a1', '[ ] b', '  [ ] b1', 'text']);
      expect(d.moveUnit(1, up: false), 2);
      expect(shown(d), ['[ ] a', '[ ] b', '  [ ] a1', '  [ ] b1', 'text']);
      expect(d.moveUnit(2, up: true), 1);
      expect(shown(d), ['[ ] a', '  [ ] a1', '[ ] b', '  [ ] b1', 'text']);
      expect(d.moveUnit(4, up: true), 2);
      expect(shown(d), ['[ ] a', '  [ ] a1', 'text', '[ ] b', '  [ ] b1']);
      // Under a line of text an item cannot sit deeper than the top.
      expect(d.moveUnit(1, up: false), 2);
      expect(shown(d), ['[ ] a', 'text', '[ ] a1', '[ ] b', '  [ ] b1']);
      expect(d.moveUnit(4, up: false), isNull);
      expect(inOrder(d), isTrue);
    });

    test('with ticked items at the bottom or hidden, Alt+Up, Alt+Down and Tab go by the lines that show', () {
      final d = doc(['[ ] a', '[x] b', '[ ] c', '[x] d']);
      expect(d.moveUnit(2, up: true, mode: CheckedMode.bottom), 0);
      expect(shown(d, CheckedMode.bottom), ['[ ] c', '[ ] a', 'Ticked 2', '[x] b', '[x] d']);
      expect(d.moveUnit(1, up: false, mode: CheckedMode.hide), isNull);

      // Tab puts c under a, the line that shows above it, not under the ticked b.
      final t = doc(['[ ] a', '[x] b', '[ ] c']);
      t.indent(2, 1, mode: CheckedMode.hide);
      expect(shown(t), ['[ ] a', '  [ ] c', '[x] b']);
      expect(t.parentsOf(1), [0]);
      expect(inOrder(t), isTrue);
    });

    test('dragged with its children to a depth, never into itself; deleting a parent takes its children', () {
      final d = doc(['[ ] a', '[ ] b', '  [ ] b1', '[ ] c']);
      expect(d.moveUnitTo(1, 2), isNull);
      expect(d.moveUnitTo(1, 3), isNull);
      expect(d.moveUnitTo(1, 1), isNull);
      expect(d.moveUnitTo(1, 4, depth: 1), 2);
      expect(shown(d), ['[ ] a', '[ ] c', '  [ ] b', '    [ ] b1']);
      expect(d.moveUnitTo(2, 0, depth: 3), 0);
      expect(shown(d), ['[ ] b', '  [ ] b1', '[ ] a', '[ ] c']);
      expect(inOrder(d), isTrue);

      final gone = d.removeItem(0);
      expect(gone.map((b) => b.text), ['b', 'b1']);
      expect(shown(d), ['[ ] a', '[ ] c']);
      d.bringBack(gone);
      expect(shown(d), ['[ ] b', '  [ ] b1', '[ ] a', '[ ] c']);
    });
  });

  group('on the device', () {
    late Directory folder;
    late SettingsController settings;
    setUp(() async {
      folder = Directory.systemTemp.createTempSync('keepflow_lists');
      SharedPreferences.setMockInitialValues({});
      settings = SettingsController(await SharedPreferences.getInstance());
    });
    tearDown(() => folder.delete(recursive: true));

    Future<AppController> open(String path, {int upTo = AppDatabase.version}) async {
      final db = await AppDatabase.openWith(databaseFactoryFfi, path, upTo: upTo);
      final app = AppController(AppRepository(db, Actor(settings.userId, 'Ali')), settings);
      await (upTo < AppDatabase.version ? writingOld(db, app.load) : app.load());
      return app;
    }

    test('text, three items, text and two items come back in that order; a tick on the card counts', () async {
      final path = '${folder.path}/keepflow.db';
      var app = await open(path);
      final place = Place.top(app.accounts.single.id);
      final d = NoteDoc.fresh(id: AppRepository.newId(), accountId: place.accountId!, newId: AppRepository.newId)
        ..setTitle('Saturday');
      d.paste(0, 0, 0, 'Market\nmilk\nbread\neggs\nThen\nnails\nglue');
      d.toggleItems([1, 2, 3]);
      d.toggleItems([5, 6]);
      await app.saveDoc(d.takeSave()!);
      await app.repo.db.close();

      app = await open(path);
      final again = NoteDoc.load(
        (await app.notes.note(d.id))!,
        await app.notes.blocks(d.id),
        newId: AppRepository.newId,
      );
      expect(shown(again), ['Market', '[ ] milk', '[ ] bread', '[ ] eggs', 'Then', '[ ] nails', '[ ] glue']);

      final card = (await app.notes.inPlace(place)).items.single;
      expect((card.ticked, card.items), (0, 5));
      final arrivals = app.arrivals;
      await app.tickItem(d.id, again.blocks[2].id);
      var page = await app.notes.inPlace(place);
      expect((page.items.single.ticked, page.items.single.items), (1, 5));
      expect(app.arrivals, arrivals + 1);
      expect(
        [for (final l in page.items.single.lines) (l.text, l.checked)],
        [
          ('Market', false),
          ('milk', false),
          ('bread', true),
          ('eggs', false),
          ('Then', false),
          ('nails', false),
          ('glue', false),
        ],
      );
      // Moved to the bottom, or hidden, the card shows what is still to do.
      await app.setCheckedMode((await app.notes.note(d.id))!, CheckedMode.bottom);
      page = await app.notes.inPlace(place);
      expect([for (final l in page.items.single.lines) l.text], ['Market', 'milk', 'eggs', 'Then', 'nails', 'glue']);
      expect((await app.notes.note(d.id))!.checkedMode, CheckedMode.bottom);
      expect(await app.repo.db.query('sync_outbox', where: "tbl = 'notes'"), hasLength(1));
      await app.repo.db.close();
    });

    test('a version 2 database and a backup made from it come through the upgrade, their notes as they were', () async {
      final path = '${folder.path}/keepflow.db';
      var app = await open(path, upTo: 2);
      final place = Place.top(app.accounts.single.id);
      final d = NoteDoc.fresh(id: AppRepository.newId(), accountId: place.accountId!, newId: AppRepository.newId)
        ..setTitle('Written in Phase 2');
      d.paste(0, 0, 0, 'first\n[] not an item\nلکھا ہوا');
      await writingOld(app.repo.db, () => app.saveDoc(d.takeSave()!));
      final before = {for (final t in AppRepository.backupTables) if (!const {'reminders', 'note_files', 'note_versions', 'activity'}.contains(t)) t: await app.repo.db.query(t)};
      await app.repo.db.close();

      app = await open(path);
      final db = app.repo.db;
      expect(await db.getVersion(), AppDatabase.version);
      for (final t in before.keys) {
        final now = await db.query(t);
        if (t == 'notes') {
          expect(now.single['checked_mode'], CheckedMode.stay);
          expect({...now.single}..remove('checked_mode')..remove('edited_by')..remove('private')..remove('private_at')..remove('template'), before[t]!.single);
        } else {
          expect(now, before[t], reason: t);
        }
      }
      final loaded = NoteDoc.load(
        (await app.notes.note(d.id))!,
        await app.notes.blocks(d.id),
        newId: AppRepository.newId,
      );
      expect(shown(loaded), ['first', '[] not an item', 'لکھا ہوا']);
      final card = (await app.notes.inPlace(place)).items.single;
      expect((card.ticked, card.items), (0, 0));

      await app.repo.restore(before);
      await app.reload();
      expect((await app.notes.note(d.id))!.title, 'Written in Phase 2');
      expect((await app.notes.note(d.id))!.checkedMode, CheckedMode.stay);
      expect([for (final b in await app.notes.blocks(d.id)) b.text], ['first', '[] not an item', 'لکھا ہوا']);
      await db.close();
    });
  });
}
