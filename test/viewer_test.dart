import 'package:keepflow/app.dart';
import 'package:keepflow/core/routing/app_router.dart';
import 'package:keepflow/data/db/app_database.dart';
import 'package:keepflow/data/models/models.dart';
import 'package:keepflow/data/repositories/ledger_repository.dart';
import 'package:keepflow/state/ledger_controller.dart';
import 'package:keepflow/state/settings_controller.dart';
import 'package:keepflow/ui/entry/entry_form_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();

  // The device does not refuse a viewer's entry below the screen (the cloud does, on upload), so the address must.
  testWidgets('viewers cannot open /cash-in by address', (tester) async {
    tester.view.physicalSize = const Size(1500, 920);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final (settings, ledger) = (await tester.runAsync(() async {
      SharedPreferences.setMockInitialValues({'theme_mode': 'light'});
      final s = SettingsController(await SharedPreferences.getInstance());
      await s.setOnboarded();
      final db = await AppDatabase.openWith(databaseFactoryFfi, inMemoryDatabasePath);
      final l = LedgerController(LedgerRepository(db, Actor(s.userId, s.displayName)), s);
      await l.load();
      await db.update('accounts', {'role': AccountRole.viewer.name});
      await l.reload();
      return (s, l);
    }))!;
    addTearDown(() => tester.runAsync(() => ledger.repo.db.close()));

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: settings),
          ChangeNotifierProvider.value(value: ledger),
        ],
        child: const CashFlowApp(initialLocation: '/account/any/cash-in'),
      ),
    );
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pumpAndSettle();

    expect(find.byType(EntryFormPage), findsNothing);
    final uri = GoRouter.of(tester.element(find.byType(Navigator).first)).routerDelegate.currentConfiguration.uri;
    expect(uri.path, Routes.account(ledger.current!.id));
  });
}
