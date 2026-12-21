import 'package:keepflow/data/db/app_database.dart';
import 'package:keepflow/data/models/models.dart';
import 'package:keepflow/data/repositories/app_repository.dart';
import 'package:keepflow/state/app_controller.dart';
import 'package:keepflow/state/category_tree.dart';
import 'package:keepflow/state/settings_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();

  late AppController app;
  const home = Place.home();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final settings = SettingsController(await SharedPreferences.getInstance());
    final db = await AppDatabase.openWith(databaseFactoryFfi, inMemoryDatabasePath);
    app = AppController(AppRepository(db, Actor(settings.userId, 'Ali')), settings);
    await app.load();
  });

  tearDown(() => app.repo.db.close());

  List<String> names(Place p) => [for (final c in app.tree.children(p)) c.name];
  List<String> path(Place p) => [for (final c in app.tree.path(p)) c.name];

  /// Work > Meetings > Weekly > 2026, and Work > Ideas.
  Future<(Place, Place, Place, Place)> workTree() async {
    final work = await app.addCategory(home, name: 'Work');
    final meetings = await app.addCategory(work, name: 'Meetings');
    final weekly = await app.addCategory(meetings, name: 'Weekly');
    final year = await app.addCategory(weekly, name: '2026');
    await app.addCategory(work, name: 'Ideas');
    return (work, meetings, weekly, year);
  }

  test('a new person starts with "My notes"', () {
    expect([for (final a in app.accounts) a.name], ['My notes']);
  });

  test('categories nest as deep as wanted, in order, and search looks under the place', () async {
    final (work, meetings, weekly, year) = await workTree();

    expect(path(year), ['Work', 'Meetings', 'Weekly', '2026']);
    expect(app.tree.parentOf(year), weekly);
    expect(app.tree.parentOf(work), home);
    expect(names(work), ['Meetings', 'Ideas']);
    expect([for (final c in app.tree.under(work)) c.name], ['Meetings', 'Weekly', '2026', 'Ideas']);

    final found = app.tree.search(home, 'meet');
    expect(found.single.place, meetings);
    expect(found.single.pathText, 'Work > Meetings');
    expect(app.tree.search(Place.top(app.accounts.first.id), 'meet'), isEmpty);
    // On Home the top categories are found too, those starting with the words first.
    expect([for (final h in app.tree.search(home, 'w')) h.name], ['Work', 'Weekly']);
  });

  test('names are unique among siblings, whatever the capitals, in any script', () async {
    final work = await app.addCategory(home, name: 'Work');
    await app.addCategory(work, name: 'Meetings');
    final notes = Place.top(app.accounts.first.id);

    await expectLater(app.addCategory(work, name: ' meetings '), throwsA(isA<NameProblem>()));
    await expectLater(app.addCategory(home, name: 'WORK'), throwsA(isA<NameProblem>()));
    await expectLater(app.addCategory(work, name: '   '), throwsA(isA<NameProblem>()));
    await expectLater(app.addCategory(work, name: 'x' * 61), throwsA(isA<NameProblem>()));
    await app.addCategory(notes, name: 'Meetings');
    await app.addCategory(work, name: 'کام کی باتیں');
    await app.addCategory(work, name: 'x' * 60);

    expect(names(work), ['Meetings', 'کام کی باتیں', 'x' * 60]);
    expect(names(notes), ['Meetings']);
  });

  test('a tile dropped between two others moves alone, unless there is no room', () async {
    final work = await app.addCategory(home, name: 'Work');
    for (final n in ['A', 'B', 'C']) {
      await app.addCategory(work, name: n);
    }
    final c = Place.sub(work.accountId!, app.tree.children(work).last.id);
    final before = {for (final x in app.tree.children(work)) x.id: x.position};

    await app.moveCategory(c, 1);
    expect(names(work), ['A', 'C', 'B']);
    final after = {for (final x in app.tree.children(work)) x.id: x.position};
    expect([for (final id in before.keys) if (before[id] != after[id]) id], [c.categoryId]);

    Category at(String id, double position) => Category(
      id: id,
      accountId: 'a',
      name: id,
      position: position,
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
    );
    expect(CategoryTree.between(null, null), 1);
    expect(CategoryTree.between(2, null), 3);
    expect(CategoryTree.between(null, 2), 1);
    expect(CategoryTree.between(1, 2), 1.5);
    // Two neighbours a hair apart: the run after the moved tile is pushed on, and nothing more.
    final crowded = [at('x', 1), at('y', 1 + 2.220446049250313e-16), at('z', 9), at('w', 10)];
    expect(CategoryTree.moveTo(crowded, 'w', 1), {'w': 2, 'y': 3});
  });

  test('top tiles reorder on this device only', () async {
    await app.addCategory(home, name: 'Work');
    final house = await app.addCategory(home, name: 'House');
    await app.repo.db.delete('sync_outbox');

    await app.moveCategory(house, 0);

    expect([for (final a in app.accounts) a.name], ['House', 'My notes', 'Work']);
    expect(await app.repo.db.query('sync_outbox'), isEmpty);
  });

  test('deleting takes everything under it, and restoring brings all of it back in place', () async {
    final (work, meetings, _, year) = await workTree();
    expect(app.countUnder(work), 4);

    await app.trash(meetings);
    expect(app.tree.contains(year), isFalse);
    expect(names(work), ['Ideas']);
    expect(app.tree.search(home, '2026'), isEmpty);
    expect(app.nearest(year), work);
    // Only the deleted row is marked: what is under it hides through it.
    final marked = await app.repo.db.query('categories', where: 'trashed_at IS NOT NULL');
    expect([for (final r in marked) r['name']], ['Meetings']);

    await app.restore(meetings);
    expect(names(work), ['Meetings', 'Ideas']);
    expect(path(year), ['Work', 'Meetings', 'Weekly', '2026']);

    await app.trash(work);
    expect([for (final a in app.accounts) a.name], ['My notes']);
    expect(app.nearest(year), home);
    await app.restore(work);
    expect([for (final a in app.accounts) a.name], ['My notes', 'Work']);
    expect(path(year), ['Work', 'Meetings', 'Weekly', '2026']);
  });

  test('backup, then erase, then restore gives the same categories back at every depth', () async {
    await workTree();
    List<List<String>> everything() => [
      for (final a in app.accounts) [a.name],
      for (final c in app.tree.under(home)) path(Place.sub(c.accountId, c.id)),
    ];
    final was = everything();
    final backup = await app.repo.dump();

    await app.repo.wipe();
    await app.reload();
    expect(everything(), [
      ['My notes'],
    ]);

    await app.repo.restore(backup);
    await app.reload();
    expect(everything(), was);
  });
}
