import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keepflow/app.dart';
import 'package:keepflow/core/routing/app_router.dart';
import 'package:keepflow/data/db/app_database.dart';
import 'package:keepflow/data/models/models.dart';
import 'package:keepflow/data/repositories/app_repository.dart';
import 'package:keepflow/state/app_controller.dart';
import 'package:keepflow/state/settings_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();

  /// The database answers outside the fake clock: a round for each of its steps.
  Future<void> rounds(WidgetTester tester, [int n = 30]) async {
    for (var i = 0; i < n; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 4)));
      await tester.pump(const Duration(milliseconds: 20));
    }
  }

  testWidgets('typed lines are blocks, saved by themselves, and a change from sync leaves the cursor alone', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 820);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final (settings, app) = (await tester.runAsync(() async {
      SharedPreferences.setMockInitialValues({'theme_mode': 'light'});
      final s = SettingsController(await SharedPreferences.getInstance());
      await s.setOnboarded();
      final db = await AppDatabase.openWith(databaseFactoryFfi, inMemoryDatabasePath);
      final a = AppController(AppRepository(db, Actor(s.userId, 'Ali')), s);
      await a.load();
      return (s, a);
    }))!;
    addTearDown(() => tester.runAsync(() => app.repo.db.close()));
    final place = Place.top(app.accounts.single.id);
    final db = app.repo.db;

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: settings),
          ChangeNotifierProvider.value(value: app),
        ],
        child: KeepFlowApp(initialLocation: Routes.place(place)),
      ),
    );
    await rounds(tester);

    await tester.tap(find.text('New note'));
    await rounds(tester);
    await tester.enterText(find.widgetWithText(TextField, 'Title'), 'Plan');
    // Enter, as a phone's keyboard types it: line breaks in the field.
    await tester.enterText(find.widgetWithText(TextField, 'Note'), 'one\ntwo\nthree');
    await rounds(tester);
    expect(find.widgetWithText(TextField, 'two'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 500));
    await rounds(tester);

    Future<List<Map<String, Object?>>> blocks() async =>
        (await tester.runAsync(() => db.query('note_blocks', where: 'deleted_at IS NULL', orderBy: 'position, id')))!;
    expect((await tester.runAsync(() => db.query('notes')))!.single['title'], 'Plan');
    expect([for (final b in await blocks()) b['text']], ['one', 'two', 'three']);
    expect(settings.noteDrafts, isEmpty);

    // The cursor in "two"; meanwhile another device changed "three".
    final two = find.widgetWithText(TextField, 'two');
    await tester.tap(two);
    await rounds(tester, 4);
    final field = tester.widget<TextField>(two).controller!;
    field.selection = const TextSelection.collapsed(offset: 2);
    final third = (await blocks())[2];
    await tester.runAsync(() async {
      final later = toIso(DateTime.now().add(const Duration(seconds: 5)));
      await db.update('note_blocks', {'text': 'three, from the laptop', 'updated_at': later}, where: 'id = ?', whereArgs: [third['id']]);
      await app.syncArrived();
    });
    await rounds(tester);
    expect(find.widgetWithText(TextField, 'three, from the laptop'), findsOneWidget);
    expect(field.text, 'two');
    expect(field.selection, const TextSelection.collapsed(offset: 2));
    expect(tester.widget<TextField>(two).focusNode!.hasFocus, isTrue);

    // A letter typed right then is kept, and nothing that came is lost.
    await tester.enterText(two, 'twoX');
    expect(settings.noteDrafts.values.single, contains('twoX'));
    // The app closed before the save: the journal writes it on the next start.
    await tester.runAsync(() async {
      final again = AppController(AppRepository(db, Actor(settings.userId, 'Ali')), settings);
      await again.load();
    });
    expect([for (final b in await blocks()) b['text']], ['one', 'twoX', 'three, from the laptop']);
    expect(settings.noteDrafts, isEmpty);

    await tester.pump(const Duration(milliseconds: 500));
    await rounds(tester);
    expect([for (final b in await blocks()) b['text']], ['one', 'twoX', 'three, from the laptop']);
  });
}
