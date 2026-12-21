// Renders key screens to PNG: flutter test test/screenshots_test.dart --dart-define=SHOTS=<dir>. Skipped unless SHOTS is set.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:keepflow/app.dart';
import 'package:keepflow/core/theme/app_theme.dart';
import 'package:keepflow/data/db/app_database.dart';
import 'package:keepflow/data/models/models.dart';
import 'package:keepflow/data/repositories/app_repository.dart';
import 'package:keepflow/services/cloud_sync.dart';
import 'package:keepflow/state/app_controller.dart';
import 'package:keepflow/state/settings_controller.dart';
import 'package:keepflow/ui/navigation/app_menu.dart';
import 'package:keepflow/ui/parts.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _out = String.fromEnvironment('SHOTS');
// For pictures a person will look at: --dart-define=SCALE=2 draws them twice as sharp.
const _scale = int.fromEnvironment('SCALE', defaultValue: 1);
const _fonts = String.fromEnvironment('FONTS', defaultValue: 'E:/dev/flutter/bin/cache/artifacts/material_fonts');

Future<void> _loadFonts() async {
  Future<void> load(String family, List<String> files) async {
    final loader = FontLoader(family);
    // Matched ignoring capitals: the font files are named differently on Linux.
    final all = Directory(_fonts).listSync().whereType<File>().toList();
    for (final f in files) {
      final bytes = all.firstWhere((x) => x.uri.pathSegments.last.toLowerCase() == f).readAsBytesSync();
      loader.addFont(Future.value(ByteData.view(bytes.buffer)));
    }
    await loader.load();
  }

  const roboto = ['roboto-regular.ttf', 'roboto-medium.ttf', 'roboto-bold.ttf'];
  await load('Roboto', roboto);
  // Text with no family falls back to the test font, which draws boxes.
  await load('FlutterTest', roboto);
  await load('MaterialIcons', ['materialicons-regular.otf']);
}

class _Cloud extends CloudSync {
  _Cloud(super.app, super.settings);

  @override
  bool get available => true;
  @override
  bool get signedIn => false;
}

class _SignedIn extends _Cloud {
  _SignedIn(super.app, super.settings) {
    status = SyncState.synced;
    invitations = [_Invite('Family', 'Sara Ahmed')];
  }

  @override
  bool get signedIn => true;
  @override
  String get name => 'Abbas Khan';
  @override
  String? get email => 'abbas@example.com';
  @override
  String? get avatarUrl => null;
}

class _Invite implements Invitation {
  @override
  final String accountName;
  @override
  final String invitedBy;

  _Invite(this.accountName, this.invitedBy);

  @override
  String get memberId => accountName;
  @override
  String get accountId => accountName;
  @override
  AccountRole get role => AccountRole.editor;
  @override
  DateTime get invitedAt => DateTime.now();
}

/// With [many] false only the starter category is there; with [fresh] the welcome has not been seen.
Future<(SettingsController, AppController)> _seed({bool dark = false, bool many = true, bool fresh = false}) async {
  SharedPreferences.setMockInitialValues({
    'theme_mode': dark ? 'dark' : 'light',
    if (!fresh) ...{'profile_name': 'Abbas Khan', 'onboarded': true},
  });
  final settings = SettingsController(await SharedPreferences.getInstance());
  // A file of its own: an in-memory database would be shared by every scene.
  final db = await AppDatabase.openWith(
    databaseFactoryFfi,
    '${Directory.systemTemp.createTempSync('shots').path}/keepflow.db',
  );
  final app = AppController(AppRepository(db, Actor(settings.userId, settings.displayName)), settings);
  await app.load();
  if (!many) return (settings, app);

  const home = Place.home();
  final work = await app.addCategory(home, name: 'Work', icon: 'work', color: 'lagoon');
  final meetings = await app.addCategory(work, name: 'Meetings', icon: 'meeting', color: 'harbor');
  final weekly = await app.addCategory(meetings, name: 'Weekly', icon: 'calendar', color: 'iris');
  for (final (name, icon, color) in [('Monday standup', 'event', 'iris'), ('Planning', 'list', 'olive')]) {
    await app.addCategory(weekly, name: name, icon: icon, color: color);
  }
  await app.addCategory(meetings, name: 'With clients', icon: 'chat', color: 'amber');
  for (final (name, icon, color) in [
    ('Projects', 'folder', 'fern'),
    ('Clients', 'person', 'berry'),
    ('Ideas', 'idea', 'amber'),
    ('Reading', 'book', 'plum'),
  ]) {
    await app.addCategory(work, name: name, icon: icon, color: color);
  }
  final family = await app.addCategory(home, name: 'Family', icon: 'family', color: 'berry');
  await app.addCategory(family, name: 'School', icon: 'study', color: 'lagoon');
  for (final (name, icon, color) in [
    ('Recipes', 'recipe', 'ember'),
    ('Travel', 'travel', 'harbor'),
    ('Health', 'health', 'berry'),
    ('Garden', 'garden', 'olive'),
    ('Shopping lists', 'shopping', 'amber'),
    ('Books to read', 'book', 'plum'),
    ('Home repairs', 'tools', 'pebble'),
    ('Music', 'music', 'iris'),
  ]) {
    await app.addCategory(home, name: name, icon: icon, color: color);
  }
  // Family is shared with others: its tile wears the people badge.
  await db.update('accounts', {'is_shared': 1}, where: 'id = ?', whereArgs: [family.accountId]);
  await app.reload();
  return (settings, app);
}

final _frame = GlobalKey();

Widget _app(SettingsController s, AppController a, {Widget? home, CloudSync? cloud, String at = '/'}) =>
    RepaintBoundary(
      key: _frame,
      child: MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: s),
          ChangeNotifierProvider.value(value: a),
          if (cloud != null) ChangeNotifierProvider<CloudSync>.value(value: cloud),
        ],
        child: home == null
            ? KeepFlowApp(initialLocation: at)
            : Builder(
                builder: (context) => MaterialApp(
                  debugShowCheckedModeBanner: false,
                  theme: AppTheme.lightTheme,
                  darkTheme: AppTheme.darkTheme,
                  themeMode: s.themeMode,
                  home: home,
                ),
              ),
      ),
    );

/// With [settle] false the picture is taken mid-animation.
Future<void> _shot(WidgetTester tester, String name, {bool settle = true}) async {
  for (var i = 0; i < 5 && settle; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
    await tester.pump(const Duration(milliseconds: 100));
  }
  if (settle) await tester.pumpAndSettle();
  final boundary = _frame.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: _scale.toDouble());
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    final f = File('$_out/$name.png');
    await f.create(recursive: true);
    await f.writeAsBytes(png!.buffer.asUint8List());
  });
}

void main() {
  sqfliteFfiInit();
  // As lib/boot.dart does on phones. Loaded inside a scene, a part would wait for ever on an earlier scene's fake clock.
  setUpAll(warmParts);

  final sizes = {'phone': const Size(412, 900), 'desktop': const Size(1440, 900)};

  /// Runs [body] at each size in light and dark; a desktop size is a computer, not a big Android tablet.
  void scene(String name, Future<void> Function(WidgetTester tester, String tag, bool phone, bool dark) body) {
    for (final dark in [false, true]) {
      for (final entry in sizes.entries) {
        final tag = '${entry.key}_${dark ? 'dark' : 'light'}';
        testWidgets('$name $tag', (tester) async {
          await _loadFonts();
          debugDisableShadows = false;
          final phone = entry.key == 'phone';
          if (!phone) debugDefaultTargetPlatformOverride = TargetPlatform.linux;
          tester.view.physicalSize = entry.value;
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          await body(tester, tag, phone, dark);
          debugDefaultTargetPlatformOverride = null;
          debugDisableShadows = true;
        }, skip: _out.isEmpty);
      }
    }
  }

  void go(WidgetTester tester, String path) => GoRouter.of(tester.element(find.byType(Scaffold).first)).go(path);

  scene('home one', (tester, tag, phone, dark) async {
    final (s, a) = (await tester.runAsync(() => _seed(dark: dark, many: false)))!;
    await tester.pumpWidget(_app(s, a));
    await _shot(tester, 'home_one_$tag');
  });

  scene('home', (tester, tag, phone, dark) async {
    final (s, a) = (await tester.runAsync(() => _seed(dark: dark)))!;
    await tester.pumpWidget(_app(s, a, cloud: _SignedIn(a, s)));
    await _shot(tester, 'home_many_$tag');

    if (phone) await tester.tap(find.byTooltip('Search'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'meet');
    await _shot(tester, 'home_search_$tag');
    go(tester, '/');
    await tester.pumpAndSettle();
    if (phone) {
      await tester.tap(find.byTooltip('Close search'));
    } else {
      await tester.tap(find.byTooltip('Clear'));
    }
    await tester.pumpAndSettle();

    // A tile's menu: a long press on a phone, a right click on a computer.
    if (phone) {
      await tester.longPress(find.text('Work'));
    } else {
      await tester.tap(find.text('Work'), buttons: kSecondaryButton, kind: PointerDeviceKind.mouse);
    }
    await _shot(tester, 'tile_menu_$tag');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Add category'));
    await _shot(tester, 'category_sheet_$tag');
    await tester.enterText(find.byType(TextField).last, 'Work');
    await tester.tap(find.widgetWithText(FilledButton, 'Add'));
    await _shot(tester, 'category_sheet_${tag}_taken');
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Work'));
    await _shot(tester, 'category_$tag');
    await tester.tap(find.text('Meetings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Weekly'));
    await _shot(tester, 'category_deep_$tag');
    await tester.tap(find.text('Monday standup'));
    await _shot(tester, 'category_empty_$tag');

    go(tester, '/');
    await tester.pumpAndSettle();
    if (phone) {
      await tester.tap(find.byTooltip('Menu'));
      await _shot(tester, 'menu_$tag');
      await tester.tap(find.byTooltip('Close menu'));
      await tester.pumpAndSettle();
    }
    for (final (path, name) in [
      ('/sharing', 'sharing'),
      ('/notifications', 'notifications'),
      ('/settings', 'settings'),
      ('/backup', 'backup'),
      ('/help', 'help'),
      ('/how-to-use', 'how_to_use'),
    ]) {
      go(tester, path);
      await _shot(tester, '${name}_$tag');
    }
    final family = a.accounts.firstWhere((x) => x.name == 'Family');
    go(tester, '/');
    await tester.pumpAndSettle();
    if (phone) {
      await tester.longPress(find.text('Family'));
    } else {
      await tester.tap(find.text('Family'), buttons: kSecondaryButton, kind: PointerDeviceKind.mouse);
    }
    await tester.pumpAndSettle();
    await tester.tap(find.text('Share'));
    await _shot(tester, 'sharing_category_$tag');
    expect(family.isShared, isTrue);
  });

  scene('welcome', (tester, tag, phone, dark) async {
    final (s, a) = (await tester.runAsync(() => _seed(dark: dark, many: false, fresh: true)))!;
    await tester.pumpWidget(_app(s, a, cloud: _Cloud(a, s)));
    await _shot(tester, 'welcome_$tag');
  });

  scene('logo', (tester, tag, phone, dark) async {
    final (s, a) = (await tester.runAsync(() => _seed(dark: dark, many: false)))!;
    await tester.pumpWidget(
      _app(
        s,
        a,
        home: Scaffold(
          body: Center(
            child: Wrap(
              spacing: 32,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                for (final size in [24.0, 30.0, 44.0, 72.0, 96.0]) BrandMark(size: size),
              ],
            ),
          ),
        ),
      ),
    );
    await _shot(tester, 'logo_$tag');
  });
}
