import 'package:keepflow/app.dart';
import 'package:keepflow/core/routing/app_router.dart';
import 'package:keepflow/data/db/app_database.dart';
import 'package:keepflow/data/models/models.dart';
import 'package:keepflow/data/repositories/app_repository.dart';
import 'package:keepflow/state/app_controller.dart';
import 'package:keepflow/state/note_doc.dart';
import 'package:keepflow/state/settings_controller.dart';
import 'package:keepflow/ui/home/category_grid.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'settle.dart';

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
      final doc = NoteDoc.fresh(id: AppRepository.newId(), accountId: work.accountId!, categoryId: work.categoryId, newId: AppRepository.newId)
        ..setTitle('Agenda');
      doc.paste(0, 0, 0, 'Budget\nHiring');
      await a.saveDoc(doc.takeSave()!);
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
    await settle(tester);
    return app;
  }

  String location(WidgetTester tester) =>
      GoRouter.of(tester.element(find.byType(Navigator).first)).routerDelegate.currentConfiguration.uri.path;

  // The tree in the menu names the same categories: these are the tiles.
  Finder tile(String name) => find.descendant(of: find.byType(CategoryGrid), matching: find.text(name));

  testWidgets('a viewer opens every level but is offered nothing that would fail', (tester) async {
    final app = await open(tester, at: '/');
    final top = app.accounts.single;
    final work = app.tree.children(Place.top(top.id)).single;

    // Home is their own: they may add a category of their own there.
    expect(find.byTooltip('Add category'), findsOneWidget);

    await tester.tap(tile('My notes'));
    await settle(tester);
    expect(location(tester), Routes.category(top.id));
    expect(find.byTooltip('Add sub-category'), findsNothing);

    await tester.tap(tile('Work'));
    await settle(tester);
    expect(location(tester), Routes.category(top.id, work.id));
    expect(tile('Meetings'), findsOneWidget);
    expect(find.byTooltip('Add sub-category'), findsNothing);

    // Their notes are there to read, with nothing that would change them.
    expect(find.text('Take a note'), findsNothing);
    expect(find.text('New note'), findsNothing);
    await tester.tap(find.text('Agenda'));
    await settle(tester);
    expect(find.text('Read only'), findsOneWidget);
    expect(find.text('Hiring'), findsWidgets);
    for (final action in ['Pin', 'Colour', 'Move to', 'Archive', 'Delete']) {
      expect(find.byTooltip(RegExp('^$action \\(')), findsNothing, reason: action);
    }
    await tester.enterText(find.widgetWithText(TextField, 'Hiring'), 'Changed');
    await settle(tester);
    expect(find.text('Changed'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(find.text('Read only'), findsNothing);
    // Shown as a list, the card is still there, its own height.
    await tester.tap(find.byTooltip('View'));
    await settle(tester);
    await tester.tap(find.text('List'), warnIfMissed: false);
    await settle(tester);
    expect(find.text('Agenda'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // A tile's menu offers a viewer only its details.
    await tester.tap(tile('Meetings'), buttons: kSecondaryButton);
    await settle(tester);
    expect(find.text('Details'), findsOneWidget);
    expect(find.text('Rename'), findsNothing);
    expect(find.text('Move to'), findsNothing);
    expect(find.text('Delete'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(location(tester), Routes.category(top.id));
  });

  testWidgets('a viewer finds nothing that would fail in All notes, the Archive, the Trash or a card\'s menu', (tester) async {
    final app = await open(tester, at: Routes.notes);
    final top = app.accounts.single;
    final card = find.text('Agenda');
    expect(card, findsOneWidget);
    // There is nowhere to write yet, so nothing to write with.
    expect(find.text('Take a note'), findsNothing);
    // With no category of their own, there is nowhere to copy to either.
    const never = ['Copy to', 'Pin', 'Colour', 'Move to', 'Archive', 'Delete', 'Restore', 'Unarchive', 'Delete for ever', 'Select'];
    Future<void> menu({required List<String> has}) async {
      await tester.tap(card, buttons: kSecondaryButton);
      await settle(tester);
      Finder item(String a) => find.descendant(of: find.byWidgetPredicate((w) => w is PopupMenuItem), matching: find.text(a));
      for (final a in has) {
        expect(item(a), findsOneWidget, reason: a);
      }
      for (final a in never) {
        expect(item(a), findsNothing, reason: a);
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settle(tester);
    }

    await menu(has: ['Send', 'History', 'Reminders']);

    Future<void> set(String column) async {
      await tester.runAsync(() async {
        await app.repo.db.update('notes', {'archived_at': null, 'trashed_at': null, column: isoNow()});
        await app.reload();
      });
    }

    final router = GoRouter.of(tester.element(find.byType(Navigator).first));
    await set('archived_at');
    router.go(Routes.archive);
    await settle(tester);
    expect(card, findsOneWidget);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await settle(tester);
    expect(find.textContaining('selected'), findsNothing);

    await set('trashed_at');
    router.go(Routes.trash);
    await settle(tester);
    for (final a in ['Restore', 'Delete for ever', 'Empty trash', 'Empty Trash']) {
      expect(find.text(a), findsNothing, reason: a);
      expect(find.byTooltip(a), findsNothing, reason: a);
    }
    expect(tester.takeException(), isNull);
    expect(top.canEdit, isFalse);
  });

  testWidgets('an address to a category that is gone opens the nearest one above it', (tester) async {
    final app = await open(tester, at: '/c/nowhere/nothing');
    expect(location(tester), Routes.home);

    final top = app.accounts.single;
    final router = GoRouter.of(tester.element(find.byType(Navigator).first));
    router.go(Routes.category(top.id, 'deleted-long-ago'));
    await settle(tester);
    expect(location(tester), Routes.category(top.id));
  });
}
