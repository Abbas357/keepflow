import 'dart:io';
import 'dart:typed_data';

import 'package:keepflow/core/routing/app_router.dart';
import 'package:keepflow/data/db/app_database.dart';
import 'package:keepflow/data/models/models.dart';
import 'package:keepflow/data/repositories/app_repository.dart';
import 'package:keepflow/data/files/file_store_io.dart';
import 'package:keepflow/services/cloud_sync.dart';
import 'package:keepflow/services/file_cloud.dart';
import 'package:keepflow/services/files.dart';
import 'package:keepflow/state/app_controller.dart';
import 'package:keepflow/state/settings_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _Storage implements FileCloud {
  final List<String> removed;
  _Storage(this.removed);

  @override
  Future<void> remove(List<String> paths) async => removed.addAll(paths);
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

/// Signed in, with the server's part replaced.
class _Cloud extends CloudSync {
  _Cloud(super.app, super.settings, {super.files});

  final removed = <String>[];
  @override
  FileCloud get fileCloud => _Storage(removed);

  bool signed = true;
  Object? refuseWith;
  int deletes = 0;

  @override
  bool get available => true;
  @override
  bool get signedIn => signed;
  @override
  String? get email => 'ali@example.com';
  @override
  String get name => 'Ali';

  @override
  Future<void> deleteFromCloud() async {
    final refusal = refuseWith;
    if (refusal != null) throw refusal;
    deletes++;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://localhost:1',
      publishableKey: 'test',
      authOptions: const FlutterAuthClientOptions(
        localStorage: EmptyLocalStorage(),
        detectSessionInUri: false,
      ),
    );
  });

  late SettingsController settings;
  late AppController app;
  late _Cloud cloud;

  setUp(() async {
    SharedPreferences.setMockInitialValues({'profile_name': 'Ali', 'theme_mode': 'dark'});
    settings = SettingsController(await SharedPreferences.getInstance());
    final db = await AppDatabase.openWith(databaseFactoryFfi, inMemoryDatabasePath);
    app = AppController(AppRepository(db, Actor(settings.userId, settings.displayName)), settings);
    await app.load();
    cloud = _Cloud(app, settings);
  });

  tearDown(() => app.repo.db.close());

  Future<void> addCategories() async {
    final flat = await app.addCategory(const Place.home(), name: 'Flat');
    await app.addCategory(flat, name: 'Repairs');
    await settings.setCloudUser('user-1');
  }

  test('deleting removes everything on the device', () async {
    await addCategories();
    final oldId = settings.userId;

    await cloud.deleteAccount();

    expect(cloud.deletes, 1);
    expect(await app.repo.db.query('categories'), isEmpty);
    expect(await app.repo.db.query('sync_meta'), isEmpty);
    expect(settings.name, isEmpty);
    expect(settings.themeMode, ThemeMode.system);
    expect(settings.cloudUserId, isNull);
    expect(settings.userId, isNot(oldId));
    // Starts again like a fresh install, with nothing of theirs.
    expect(app.accounts.map((a) => a.name), ['My notes']);
    expect(app.accounts.single.ownerId, settings.userId);
    expect((await app.repo.db.query('account_members')).single['user_id'], settings.userId);
  });

  test('the files in the cloud go only once the account is gone, one not marked as sent too', () async {
    await addCategories();
    final folder = Directory.systemTemp.createTempSync('keepflow_delete');
    addTearDown(() => folder.delete(recursive: true));
    final files = Files(app, store: () async => FolderFileStore(Directory('${folder.path}/files')));
    addTearDown(files.dispose);
    final own = app.accounts.firstWhere((a) => a.name == 'Flat').id;
    final f = await files.keep(
      await Files.prepareBytes(Uint8List(9), name: 'a.pdf'),
      accountId: own,
      noteId: 'n',
      blockId: 'b',
    );
    cloud = _Cloud(app, settings, files: files)..refuseWith = const SocketException('offline');
    await expectLater(cloud.deleteAccount(), throwsA(isA<SocketException>()));
    expect((cloud.removed.length, files.isHere(f.id)), (0, true));

    cloud.refuseWith = null;
    await cloud.deleteAccount();
    expect(cloud.removed, [f.path]);
    expect(files.isHere(f.id), isFalse);
  });

  test('when the cloud refuses, nothing on the device changes', () async {
    await addCategories();
    cloud.refuseWith = const SocketException('offline');

    await expectLater(cloud.deleteAccount(), throwsA(isA<SocketException>()));

    expect(app.accounts.map((a) => a.name), contains('Flat'));
    expect(await app.repo.db.query('categories'), hasLength(1));
    expect(settings.name, 'Ali');
    expect(settings.cloudUserId, 'user-1');
  });

  test('shared categories are named, unshared and other people\'s are not', () async {
    final mine = await app.repo.createAccount('Flat');
    await app.repo.createAccount('Private');
    final theirs = await app.repo.createAccount('Theirs');
    await app.repo.db.update('accounts', {'role': 'editor'}, where: 'id = ?', whereArgs: [theirs.id]);
    for (final (account, status) in [(mine.id, 'active'), (theirs.id, 'active')]) {
      await app.repo.db.insert('account_members', {
        'id': 'member-$account',
        'account_id': account,
        'user_id': 'other',
        'display_name': 'Sara',
        'role': 'viewer',
        'status': status,
        'joined_at': isoNow(),
      });
    }

    expect(await app.repo.sharedAccountNames(), ['Flat']);
  });

  test('the public page exists, links to the app page and has no em dash', () {
    final html = File('web/delete-account/index.html').readAsStringSync();
    expect(html, contains('href="..${Routes.deleteAccount}"'));
    expect(html, isNot(contains(String.fromCharCode(0x2014))));
  });
}
