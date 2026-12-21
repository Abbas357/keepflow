import 'package:keepflow/app.dart';
import 'package:keepflow/core/routing/app_router.dart';
import 'package:keepflow/data/db/app_database.dart';
import 'package:keepflow/data/models/models.dart';
import 'package:keepflow/data/repositories/app_repository.dart';
import 'package:keepflow/state/app_controller.dart';
import 'package:keepflow/state/settings_controller.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();

  Future<AppController> open(WidgetTester tester, {required String at}) async {
    tester.view.physicalSize = const Size(1500, 920);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final (settings, app) = (await tester.runAsync(() async {
      SharedPreferences.setMockInitialValues({'theme_mode': 'light'});
      final s = SettingsController(await SharedPreferences.getInstance());
      await s.setOnboarded();
      final db = await AppDatabase.openWith(databaseFactoryFfi, inMemoryDatabasePath);
      final a = AppController(AppRepository(db, Actor(s.userId, s.displayName)), s);
      await a.load();
      final notes = Place.top(a.accounts.single.id);
      final work = await a.addCategory(notes, name: 'Work');
      await a.addCategory(work, name: 'Meetings');
      // Shared with them by someone else, to look at only.
      await db.update('accounts', {'role': AccountRole.viewer.name, 'owner_id': 'someone-else'});
      await a.reload();
      return (s, a);
    }))!;
    addTearDown(() => tester.runAsync(() => app.repo.db.close()));

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: settings),
          ChangeNotifierProvider.value(value: app),
        ],
        child: KeepFlowApp(initialLocation: at),
      ),
    );
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pumpAndSettle();
    return app;
  }

  String location(WidgetTester tester) =>
      GoRouter.of(tester.element(find.byType(Navigator).first)).routerDelegate.currentConfiguration.uri.path;

  testWidgets('a viewer opens every level but is offered nothing that would fail', (tester) async {
    final app = await open(tester, at: '/');
    final top = app.accounts.single;
    final work = app.tree.children(Place.top(top.id)).single;

    // Home is their own: they may add a category of their own there.
    expect(find.byTooltip('Add category'), findsOneWidget);

    await tester.tap(find.text('My notes'));
    await tester.pumpAndSettle();
    expect(location(tester), Routes.category(top.id));
    expect(find.byTooltip('Add sub-category'), findsNothing);

    await tester.tap(find.text('Work'));
    await tester.pumpAndSettle();
    expect(location(tester), Routes.category(top.id, work.id));
    expect(find.text('Meetings'), findsOneWidget);
    expect(find.byTooltip('Add sub-category'), findsNothing);

    // A tile's menu would hold only what fails for a viewer, so it does not open.
    await tester.tap(find.text('Meetings'), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    expect(find.text('Rename'), findsNothing);
    expect(find.text('Delete'), findsNothing);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(location(tester), Routes.category(top.id));
  });

  testWidgets('an address to a category that is gone opens the nearest one above it', (tester) async {
    final app = await open(tester, at: '/c/nowhere/nothing');
    expect(location(tester), Routes.home);

    final top = app.accounts.single;
    final router = GoRouter.of(tester.element(find.byType(Navigator).first));
    router.go(Routes.category(top.id, 'deleted-long-ago'));
    await tester.pumpAndSettle();
    expect(location(tester), Routes.category(top.id));
  });
}
