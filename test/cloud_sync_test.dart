import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_test/flutter_test.dart';
import 'package:keepflow/data/db/app_database.dart';
import 'package:keepflow/data/files/file_store_io.dart';
import 'package:keepflow/data/models/models.dart';
import 'package:keepflow/data/repositories/app_repository.dart';
import 'package:keepflow/services/cloud_sync.dart';
import 'package:keepflow/services/files.dart';
import 'package:keepflow/state/app_controller.dart';
import 'package:keepflow/state/marked_text.dart';
import 'package:keepflow/state/note_doc.dart';
import 'package:keepflow/state/reminder_times.dart';
import 'package:keepflow/state/settings_controller.dart';
import 'package:keepflow/state/versions.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _ali = '00000000-0000-4000-8000-00000000000a';
const _sara = '00000000-0000-4000-8000-00000000000b';
const _people = {_ali: ('Ali', 'ali@example.com'), _sara: ('Sara', 'sara@example.com')};

/// Just enough of PostgREST and the rules of 0001_shell.sql and 0002_notes.sql: members read, owners and
/// editors write, and a note or block older than the stored one is not kept.
class _FakeCloud {
  final tables = <String, Map<String, Map<String, dynamic>>>{
    'accounts': {},
    'account_members': {},
    'categories': {},
    'notes': {},
    'note_blocks': {},
    'reminders': {},
    'note_files': {},
    'note_versions': {},
    'activity': {},
  };

  /// The bucket, and uploads begun in parts: who began each, its path, its length and what has come.
  final stored = <String, Uint8List>{};
  final parts = <String, (String, int, BytesBuilder)>{};

  /// Parts of a big upload taken before the connection is cut; null for no cut.
  int? cutAfter;
  final notified = <List<String>>[];

  /// Columns a later migration adds, not run on this cloud yet.
  final lacking = <String, Set<String>>{};
  // A minute ahead of the devices' clocks: no device's own later change may lose to the cloud's stamp.
  var _clock = DateTime.now().toUtc().add(const Duration(minutes: 1));
  var _ids = 0;

  String _now() => (_clock = _clock.add(const Duration(milliseconds: 1))).toIso8601String();

  Map<String, dynamic>? _membership(String uid, Object? accountId) => tables['account_members']!.values
      .where((m) => m['account_id'] == accountId && m['user_id'] == uid && m['status'] == 'active')
      .firstOrNull;

  bool _canRead(String uid, String table, Map<String, dynamic> row) =>
      _membership(uid, table == 'accounts' ? row['id'] : row['account_id']) != null &&
      // As 0004_reminders.sql: a person's own is theirs alone.
      (table != 'reminders' || row['user_id'] == null || row['user_id'] == uid);

  bool _canWrite(String uid, String table, Map<String, dynamic> row) {
    final old = tables[table]![row['id']];
    switch (table) {
      case 'accounts':
        return row['owner_id'] == uid && (old == null || old['owner_id'] == uid);
      case 'account_members':
        return _membership(uid, row['account_id'])?['role'] == 'owner';
      case 'reminders':
        bool may(Map<String, dynamic> r) => r['user_id'] == null
            ? const {'owner', 'editor'}.contains(_membership(uid, r['account_id'])?['role'])
            : r['user_id'] == uid && _membership(uid, r['account_id']) != null;
        return may(row) && (old == null || may(old));
      default:
        bool edits(Object? account) => const {'owner', 'editor'}.contains(_membership(uid, account)?['role']);
        final parent = switch (table) {
          'notes' => tables['categories']![row['category_id']],
          'note_blocks' || 'note_files' || 'note_versions' || 'activity' => tables['notes']![row['note_id']],
          _ => tables['categories']![row['parent_id']],
        };
        return edits(row['account_id']) &&
            (old == null || edits(old['account_id'])) &&
            (parent == null || parent['account_id'] == row['account_id']);
    }
  }

  void _write(String uid, String table, Map<String, dynamic> row) {
    final old = tables[table]![row['id']];
    final fresh = old == null;
    final stamped = const {'notes', 'note_blocks', 'reminders', 'note_files'}.contains(table);
    // As 0002_notes.sql: the device's changed_at decides, and updated_at is the cloud's own.
    final older =
        stamped && old != null && DateTime.parse(row['changed_at']).isBefore(DateTime.parse(old['changed_at']));
    // As 0006_history.sql: written once, by the person signed in, and after that only blanked.
    final once = const {'note_versions', 'activity'}.contains(table);
    if (once && old != null) {
      final gone = old['deleted_at'] ?? row['deleted_at'];
      row = {...old, 'deleted_at': gone, if (gone != null && table == 'note_versions') ...{'title': '', 'content': ''}};
    } else if (once && row['made_by'] != '') {
      row = {...row, 'made_by': uid};
    }
    // A note gone for good takes its versions with it, those that come after it too.
    if (table == 'note_versions' && old == null && tables['notes']![row['note_id']]?['deleted_at'] != null) {
      row = {...row, 'title': '', 'content': '', 'deleted_at': row['deleted_at'] ?? _now()};
    }
    tables[table]![row['id'] as String] = {...?old, if (!older) ...row, 'updated_at': _now()};
    if (table == 'notes' && !older && row['deleted_at'] != null) {
      for (final v in tables['note_versions']!.values.where((v) => v['note_id'] == row['id']).toList()) {
        tables['note_versions']![v['id'] as String] = {
          ...v,
          'title': '',
          'content': '',
          'deleted_at': v['deleted_at'] ?? row['deleted_at'],
          'updated_at': _now(),
        };
      }
    }
    if (table == 'accounts' && fresh) {
      final id = 'member-${++_ids}';
      tables['account_members']![id] = {
        'id': id,
        'account_id': row['id'],
        'user_id': uid,
        'display_name': _people[uid]!.$1,
        'email': _people[uid]!.$2,
        'role': 'owner',
        'status': 'active',
        'joined_at': _now(),
      };
    }
  }

  Iterable<Map<String, dynamic>> _filtered(String uid, String table, Map<String, String> query) sync* {
    for (final row in tables[table]!.values) {
      if (!_canRead(uid, table, row)) continue;
      var keep = true;
      for (final MapEntry(:key, :value) in query.entries) {
        if (const {'select', 'order', 'limit', 'or'}.contains(key)) continue;
        final dot = value.indexOf('.');
        final (op, arg) = (value.substring(0, dot), value.substring(dot + 1));
        final have = '${row[key]}';
        keep &= switch (op) {
          'eq' => have == arg,
          'gt' => have.compareTo(arg) > 0,
          'in' => arg.substring(1, arg.length - 1).split(',').map((s) => s.replaceAll('"', '')).contains(have),
          _ => true,
        };
      }
      if (keep) yield row;
    }
  }

  /// As the storage rules of 0005_files.sql: the top category is the first part of the path.
  Future<void> _storage(HttpRequest req) async {
    final got = BytesBuilder(copy: false);
    await req.forEach(got.add);
    final body = got.takeBytes();
    final uid = (req.headers.value('authorization') ?? '').replaceFirst('Bearer ', '');
    final res = req.response;
    final at = req.uri.pathSegments.skip(2).toList();
    bool reads(String path) => _membership(uid, path.split('/').first) != null;
    bool writes(String path) => const {'owner', 'editor'}.contains(_membership(uid, path.split('/').first)?['role']);
    Future<void> say(int code, [List<int> what = const [], Map<String, String> headers = const {}]) {
      res.statusCode = code;
      headers.forEach(res.headers.set);
      return (res..add(what)).close();
    }

    if (at.first == 'upload') {
      if (req.method == 'POST') {
        final meta = {
          for (final m in req.headers.value('upload-metadata')!.split(','))
            m.split(' ').first: utf8.decode(base64Decode(m.split(' ').last)),
        };
        final path = meta['objectName']!;
        if (!writes(path)) return say(403);
        if (stored.containsKey(path)) return say(409);
        final id = 'upload-${++_ids}';
        parts[id] = (path, int.parse(req.headers.value('upload-length')!), BytesBuilder());
        return say(201, const [], {'location': 'http://elsewhere.example/storage/v1/upload/resumable/$id'});
      }
      final part = parts[at.last];
      if (part == null) return say(404);
      final (path, length, have) = part;
      if (req.method == 'PATCH') {
        if (cutAfter == 0) return say(503);
        if (cutAfter != null) cutAfter = cutAfter! - 1;
        if (int.parse(req.headers.value('upload-offset')!) != have.length) return say(409);
        have.add(body);
        if (have.length == length) stored[path] = have.toBytes();
      }
      return say(req.method == 'HEAD' ? 200 : 204, const [], {'upload-offset': '${have.length}'});
    }
    if (req.method == 'DELETE') {
      final gone = [for (final p in jsonDecode(utf8.decode(body))['prefixes'] as List) if (writes('$p')) '$p'];
      gone.forEach(stored.remove);
      res.headers.contentType = ContentType.json;
      return say(200, utf8.encode('[]'));
    }
    if (req.method == 'GET') {
      final path = at.skip(3).join('/');
      return reads(path) && stored.containsKey(path) ? say(200, stored[path]!) : say(400, utf8.encode('{}'));
    }
    final path = at.skip(2).join('/');
    if (!writes(path)) return say(403, utf8.encode('{"message": "row-level security"}'));
    // The file is the last part of the form.
    final text = latin1.decode(body);
    final end = text.lastIndexOf('\r\n--', text.length - 5);
    final start = text.lastIndexOf('content-disposition', end);
    stored[path] = body.sublist(text.indexOf('\r\n\r\n', start) + 4, end);
    res.headers.contentType = ContentType.json;
    return say(200, utf8.encode('{"Key": "notes/$path"}'));
  }

  Future<void> answer(HttpRequest req) async {
    if (req.uri.pathSegments.first == 'storage') return _storage(req);
    final body = await utf8.decoder.bind(req).join();
    final uid = (req.headers.value('authorization') ?? '').replaceFirst('Bearer ', '');
    final segments = req.uri.pathSegments;
    final res = req.response..headers.contentType = ContentType.json;
    Object? reply = [];

    if (segments.contains('functions')) {
      notified.add([for (final id in jsonDecode(body)['account_ids'] as List) id as String]);
      reply = {};
    } else if (segments.contains('rpc')) {
      final parsed = body.isEmpty ? null : jsonDecode(body);
      final args = parsed is Map ? parsed : const {};
      final members = tables['account_members']!;
      switch (segments.last) {
        case 'my_invitations':
          reply = [
            for (final m in members.values)
              if (m['user_id'] == null && m['status'] == 'pending' && m['email'] == _people[uid]?.$2)
                {
                  'member_id': m['id'],
                  'account_id': m['account_id'],
                  'account_name': tables['accounts']![m['account_id']]!['name'],
                  'role': m['role'],
                  'invited_by_name': 'Ali',
                  'invited_at': m['joined_at'],
                },
          ];
        case 'accept_invitation':
          final m = members[args['p_member']]!;
          members[m['id'] as String] = {...m, 'user_id': uid, 'display_name': _people[uid]!.$1, 'status': 'active'};
          reply = m['account_id'];
      }
    } else if (segments.length >= 3 && tables.containsKey(segments.last)) {
      final table = segments.last;
      if (req.method == 'POST') {
        final decoded = jsonDecode(body);
        final rows = [
          for (final r in decoded is List ? decoded : [decoded]) Map<String, dynamic>.from(r as Map),
        ];
        final unknown = rows.expand((r) => r.keys).where((k) => lacking[table]?.contains(k) ?? false).firstOrNull;
        if (unknown != null) {
          res.statusCode = 400;
          reply = {
            'code': 'PGRST204',
            'details': null,
            'hint': null,
            'message': "Could not find the '$unknown' column of '$table' in the schema cache",
          };
        } else
        // As Postgres would: one refused row refuses the whole statement.
        if (rows.any((r) => !_canWrite(uid, table, r))) {
          res.statusCode = 403;
          reply = {
            'code': '42501',
            'details': null,
            'hint': null,
            'message': 'new row violates row-level security policy for table "$table"',
          };
        } else {
          for (final r in rows) {
            _write(uid, table, r);
          }
          res.statusCode = 201;
          reply = null;
        }
      } else if (req.method == 'DELETE') {
        final gone = [for (final r in _filtered(uid, table, req.uri.queryParameters)) r['id']];
        tables[table]!.removeWhere((id, _) => gone.contains(id) && table == 'account_members');
      } else {
        final order = (req.uri.queryParameters['order'] ?? 'id.asc').split(',').first.split('.').first;
        reply = [..._filtered(uid, table, req.uri.queryParameters)]
          ..sort((a, b) => '${a[order]}${a['id']}'.compareTo('${b[order]}${b['id']}'));
      }
    } else {
      res.statusCode = 404;
      reply = {'code': 'PGRST205', 'message': 'not here'};
    }
    if (reply != null) res.write(jsonEncode(reply));
    await res.close();
  }

  List<String> names(String table) => [for (final r in tables[table]!.values) r['name'] as String]..sort();
}

/// Each device keeps its own settings, as two phones would.
class _Prefs implements SharedPreferences {
  final _values = <String, Object>{};

  @override
  Set<String> getKeys() => _values.keys.toSet();
  @override
  Object? get(String key) => _values[key];
  @override
  String? getString(String key) => _values[key] as String?;
  @override
  bool? getBool(String key) => _values[key] as bool?;
  @override
  int? getInt(String key) => _values[key] as int?;
  @override
  double? getDouble(String key) => _values[key] as double?;
  @override
  List<String>? getStringList(String key) => (_values[key] as List?)?.cast<String>();
  @override
  Future<bool> setString(String key, String value) async => _set(key, value);
  @override
  Future<bool> setBool(String key, bool value) async => _set(key, value);
  @override
  Future<bool> setInt(String key, int value) async => _set(key, value);
  @override
  Future<bool> setDouble(String key, double value) async => _set(key, value);
  @override
  Future<bool> setStringList(String key, List<String> value) async => _set(key, value);
  @override
  Future<bool> remove(String key) async => _values.remove(key) != null || true;
  @override
  Future<bool> clear() async {
    _values.clear();
    return true;
  }

  bool _set(String key, Object value) {
    _values[key] = value;
    return true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Device {
  final AppController app;
  final Files files;
  _Device(this.app, this.files);

  static Future<_Device> open() async {
    final settings = SettingsController(_Prefs());
    await settings.setOnboarded();
    // Its own file: every open of the in-memory path in one test run is the same database.
    final folder = Directory.systemTemp.createTempSync('keepflow_device');
    addTearDown(() => folder.delete(recursive: true));
    final db = await AppDatabase.openWith(databaseFactoryFfi, '${folder.path}/keepflow.db');
    addTearDown(db.close);
    final app = AppController(AppRepository(db, Actor(settings.userId, 'Someone')), settings);
    await app.load();
    final files = Files(app, store: () async => FolderFileStore(Directory('${folder.path}/files')));
    addTearDown(files.dispose);
    await files.start();
    return _Device(app, files);
  }

  /// Signs [uid] in on this device and syncs once; the caller disposes it before the other person signs in.
  Future<CloudSync> signIn(String uid) async {
    await Supabase.instance.client.auth.recoverSession(
      jsonEncode({
        'access_token': uid,
        'refresh_token': 'refresh-$uid',
        'token_type': 'bearer',
        'expires_in': 3600,
        'expires_at': DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch ~/ 1000,
        'user': {
          'id': uid,
          'aud': 'authenticated',
          'email': _people[uid]!.$2,
          'app_metadata': <String, Object>{},
          'user_metadata': {'full_name': _people[uid]!.$1},
          'created_at': '2026-12-01T00:00:00Z',
        },
      }),
    );
    final sync = _Sync(app, app.settings, files: files);
    await sync.start();
    return sync;
  }

  /// Opens the note as the editor does, lets [edit] change it, and saves it.
  Future<void> edit(String noteId, void Function(NoteDoc doc) edit) async {
    final doc = NoteDoc.load(
      (await app.notes.note(noteId))!,
      await app.notes.blocks(noteId),
      newId: AppRepository.newId,
    );
    edit(doc);
    final (stamps, stamp) = await app.saveDoc(doc.takeSave()!);
    doc.saved(stamps, stamp);
  }

  Future<List<String>> lines(String noteId) async => [for (final b in await app.notes.blocks(noteId)) b.text];

  Future<List<String>> ticked(String noteId) async => [
    for (final b in await app.notes.blocks(noteId))
      if (b.checked) b.text,
  ];

  List<String> paths() => [
    for (final a in app.accounts) a.name,
    for (final c in app.tree.under(const Place.home()))
      [for (final p in app.tree.path(Place.sub(c.accountId, c.id))) p.name].join(' > '),
  ];
}

class _Sync extends CloudSync {
  _Sync(super.app, super.settings, {super.files});

  @override
  bool get available => true;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // The test binding answers every request with 400; this suite talks to its own fake of the cloud.
  HttpOverrides.global = null;
  sqfliteFfiInit();

  late _FakeCloud cloud;
  setUpAll(() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) => cloud.answer(req));
    addTearDown(() => server.close(force: true));
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://127.0.0.1:${server.port}',
      publishableKey: 'test',
      authOptions: const FlutterAuthClientOptions(localStorage: EmptyLocalStorage(), detectSessionInUri: false),
    );
  });
  setUp(() => cloud = _FakeCloud());

  test('a shared category and its sub-categories reach a second person, who as a viewer cannot write', () async {
    // Ali, on his phone: a top category, sub-categories two deep, and an invitation for Sara to view.
    final phone = await _Device.open();
    var sync = await phone.signIn(_ali);
    final work = await phone.app.addCategory(const Place.home(), name: 'Work');
    final meetings = await phone.app.addCategory(work, name: 'Meetings');
    await phone.app.addCategory(meetings, name: 'Weekly');
    await phone.app.repo.inviteByEmail(accountId: work.accountId!, email: 'sara@example.com', role: AccountRole.viewer);
    await phone.app.changed();
    await sync.sync();

    expect(sync.status, SyncState.synced);
    expect(sync.error, isNull);
    expect(sync.pending, 0);
    expect(cloud.names('accounts'), ['My notes', 'Work']);
    expect(cloud.names('categories'), ['Meetings', 'Weekly']);
    expect(cloud.tables['account_members']!.values.where((m) => m['status'] == 'pending'), hasLength(1));
    // Nobody else is in Work yet, so nobody is told.
    expect(cloud.notified, isEmpty);
    sync.dispose();

    // Sara, on her laptop: the invitation waits; she accepts and the whole category comes down.
    final laptop = await _Device.open();
    sync = await laptop.signIn(_sara);
    expect(sync.invitations.single.accountName, 'Work');
    await sync.acceptInvitation(sync.invitations.single);

    expect(laptop.paths(), ['My notes', 'Work', 'Work > Meetings', 'Work > Meetings > Weekly']);
    final shared = laptop.app.tree.account(work.accountId)!;
    expect(shared.role, AccountRole.viewer);
    expect(laptop.app.canEdit(work), isFalse);

    // A viewer's write that slips past the screen is refused by the cloud, and the rest still goes.
    await laptop.app.repo.createCategory(work, name: 'Sneaky', position: 9);
    final own = laptop.app.accounts.firstWhere((a) => a.id != work.accountId);
    await laptop.app.addCategory(Place.top(own.id), name: 'Recipes');
    await sync.sync();
    expect(sync.rejected, 1);
    expect(cloud.names('categories'), ['Meetings', 'Recipes', 'Weekly']);
    sync.dispose();

    // Ali adds another; Sara is in Work now, so she is told, and it reaches her.
    sync = await phone.signIn(_ali);
    expect(
      phone.app.repo.members(work.accountId!).then((m) => m.map((x) => x.status)),
      completion(everyElement(MemberStatus.active)),
    );
    await phone.app.addCategory(work, name: 'Ideas');
    await sync.sync();
    expect(cloud.notified.last, [work.accountId]);
    // Her own category stays hers: it never reached Ali.
    expect(phone.paths(), ['My notes', 'Work', 'Work > Meetings', 'Work > Meetings > Weekly', 'Work > Ideas']);
    sync.dispose();

    sync = await laptop.signIn(_sara);
    expect(laptop.paths(), contains('Work > Ideas'));
    sync.dispose();
  });
  test('two devices offline, one note: every line kept, in one order; a move reaches both', () async {
    final phone = await _Device.open();
    var sync = await phone.signIn(_ali);
    final work = await phone.app.addCategory(const Place.home(), name: 'Work');
    final doc = NoteDoc.fresh(id: AppRepository.newId(), accountId: work.accountId!, newId: AppRepository.newId)
      ..setTitle('Plan');
    doc.paste(0, 0, 0, 'one\ntwo\nthree');
    await phone.app.saveDoc(doc.takeSave()!);
    await sync.sync();
    expect(cloud.tables['note_blocks'], hasLength(3));
    sync.dispose();

    final laptop = await _Device.open();
    sync = await laptop.signIn(_ali);
    expect(await laptop.lines(doc.id), ['one', 'two', 'three']);
    sync.dispose();

    // Both offline now.
    // Lines added with Enter at the end of "three", which stays the line it was.
    await phone.edit(
      doc.id,
      (d) => d
        ..setText(0, 'one, on the phone')
        ..split(2, 5)
        ..setText(3, 'added on the phone'),
    );
    await laptop.edit(
      doc.id,
      (d) => d
        ..setText(2, 'three, on the laptop')
        ..split(2, 20)
        ..setText(3, 'added on the laptop'),
    );

    for (final device in [phone, laptop, phone]) {
      sync = await device.signIn(_ali);
      expect(sync.error, isNull);
      sync.dispose();
    }
    final both = [await phone.lines(doc.id), await laptop.lines(doc.id)];
    expect(both[0], both[1]);
    expect(both[0].take(3), ['one, on the phone', 'two', 'three, on the laptop']);
    expect(both[0].skip(3).toSet(), {'added on the phone', 'added on the laptop'});
    expect(phone.app.noteCount(work), 1);
    expect(laptop.app.noteCount(work), 1);

    // Moved on the phone into "Work > Ideas": only there on the laptop, still counted by "Work".
    final ideas = await phone.app.addCategory(work, name: 'Ideas');
    await phone.app.moveNote((await phone.app.notes.note(doc.id))!, ideas);
    for (final device in [phone, laptop]) {
      sync = await device.signIn(_ali);
      sync.dispose();
    }
    expect((await laptop.app.notes.note(doc.id))!.categoryId, ideas.categoryId);
    expect(laptop.app.noteCount(ideas), 1);
    expect(laptop.app.noteCount(work), 1);
  });

  test('two devices offline change the same line: the later one shows, and the other is in History as a '
      'conflict with its words whole', () async {
    final phone = await _Device.open();
    var sync = await phone.signIn(_ali);
    final shop = Place.top(phone.app.accounts.single.id);
    final doc = NoteDoc.fresh(id: AppRepository.newId(), accountId: shop.accountId!, newId: AppRepository.newId)
      ..setTitle('Shop');
    doc.paste(0, 0, 0, 'Milk\nBread\nEggs');
    await phone.app.saveDoc(doc.takeSave()!);
    await sync.sync();
    sync.dispose();
    final laptop = await _Device.open();
    sync = await laptop.signIn(_ali);
    expect(await laptop.lines(doc.id), ['Milk', 'Bread', 'Eggs']);
    sync.dispose();

    Future<List<NoteVersion>> history(_Device d) async => [
      for (final h in await d.app.notes.versions.ofNote(doc.id)) (await d.app.notes.versions.find(h.id))!,
    ];

    // Both offline. The phone first, then the laptop, on the same line and on the title; each also on a line
    // of its own. This cloud has not run 0006_history.sql yet.
    final versions = cloud.tables.remove('note_versions')!;
    final activity = cloud.tables.remove('activity')!;
    await phone.edit(
      doc.id,
      (d) => d
        ..setTitle('Shop on Friday')
        ..setText(0, 'Milk from the farm shop')
        ..setText(1, 'Brown bread'),
    );
    await laptop.edit(
      doc.id,
      (d) => d
        ..setTitle('Shop on Saturday')
        ..setText(0, 'Oat milk, two cartons')
        ..setText(2, 'Eggs, a dozen'),
    );
    for (final device in [phone, laptop]) {
      sync = await device.signIn(_ali);
      expect(sync.error, isNull);
      expect(sync.status, SyncState.synced);
      sync.dispose();
    }
    expect(await laptop.lines(doc.id), ['Oat milk, two cartons', 'Brown bread', 'Eggs, a dozen']);
    var kept = (await history(laptop)).single;
    expect(kept.reason, VersionReason.conflict);
    expect(kept.title, 'Shop on Friday');
    expect(kept.lines.map((l) => l.text), ['Milk from the farm shop', 'Bread', 'Eggs, a dozen']);
    expect(kept.madeBy, '', reason: 'whose words they were is not known here');

    // The migration is run: what waited goes up, and the phone has the same note and the same History.
    cloud.tables['note_versions'] = versions;
    cloud.tables['activity'] = activity;
    for (final device in [laptop, phone]) {
      sync = await device.signIn(_ali);
      expect(sync.pending, 0);
      sync.dispose();
    }
    expect(await phone.lines(doc.id), ['Oat milk, two cartons', 'Brown bread', 'Eggs, a dozen']);
    expect((await phone.app.notes.note(doc.id))!.title, 'Shop on Saturday');
    expect((await history(phone)).single.lines.first.text, 'Milk from the farm shop');
    // Syncing again finds nothing new to keep.
    sync = await laptop.signIn(_ali);
    sync.dispose();
    expect(await history(laptop), hasLength(1));

    // The other way round: the laptop wrote first and syncs last, so its own words lose and are kept.
    await laptop.edit(doc.id, (d) => d.setText(1, 'Rye bread'));
    await phone.edit(doc.id, (d) => d.setText(1, 'White bread'));
    for (final device in [phone, laptop, phone]) {
      sync = await device.signIn(_ali);
      expect(sync.error, isNull);
      sync.dispose();
    }
    for (final device in [phone, laptop]) {
      expect(await device.lines(doc.id), ['Oat milk, two cartons', 'White bread', 'Eggs, a dozen']);
      kept = (await history(device)).first;
      expect(kept.lines.map((l) => l.text), ['Oat milk, two cartons', 'Rye bread', 'Eggs, a dozen']);
      expect(kept.madeBy, _ali);
      expect(await history(device), hasLength(2));
    }

    // A move on the phone, then new words on the laptop in the same line: the laptop's row shows, and nothing is
    // kept, for the phone wrote no words.
    final eggs = (await phone.app.notes.blocks(doc.id))[2].id;
    await phone.edit(doc.id, (d) => d.move(2, 0));
    await laptop.edit(doc.id, (d) => d.setText(d.indexOf(eggs), 'Eggs, two dozen'));
    for (final device in [phone, laptop, phone]) {
      sync = await device.signIn(_ali);
      sync.dispose();
    }
    for (final device in [phone, laptop]) {
      expect(await device.lines(doc.id), ['Oat milk, two cartons', 'White bread', 'Eggs, two dozen']);
      expect(await history(device), hasLength(2));
    }
    // New words on the laptop, then a move on the phone: the phone's row shows, and the laptop's words are kept.
    await laptop.edit(doc.id, (d) => d.setText(d.indexOf(eggs), 'Eggs, three dozen'));
    await phone.edit(doc.id, (d) => d.move(2, 0));
    for (final device in [phone, laptop, phone]) {
      sync = await device.signIn(_ali);
      sync.dispose();
    }
    for (final device in [phone, laptop]) {
      expect(await device.lines(doc.id), ['Eggs, two dozen', 'Oat milk, two cartons', 'White bread']);
      expect(await history(device), hasLength(3));
      expect((await history(device)).first.lines.map((l) => l.text), contains('Eggs, three dozen'));
    }

    // Deleted forever on the phone: its versions go there, in the cloud, and on the laptop when it hears of it.
    await phone.app.deleteNoteForever((await phone.app.notes.note(doc.id))!);
    for (final device in [phone, laptop]) {
      sync = await device.signIn(_ali);
      expect(sync.error, isNull);
      sync.dispose();
      expect(await history(device), isEmpty);
      final rows = await device.app.repo.db.query('note_versions');
      expect(rows, hasLength(3));
      expect(rows.every((r) => r['content'] == '' && r['title'] == '' && r['deleted_at'] != null), isTrue);
    }
    expect(cloud.tables['note_versions']!.values.every((v) => v['content'] == '' && v['deleted_at'] != null), isTrue);
  });

  test('two devices offline tick different items of one list: after sync both ticks are there', () async {
    final phone = await _Device.open();
    var sync = await phone.signIn(_ali);
    final shop = Place.top(phone.app.accounts.single.id);
    final doc = NoteDoc.fresh(id: AppRepository.newId(), accountId: shop.accountId!, newId: AppRepository.newId)
      ..setTitle('Shopping');
    doc
      ..paste(0, 0, 0, 'Market\nmilk\nbread\neggs\nHardware\nnails\nglue')
      ..toggleItems([1, 2, 3, 5, 6]);
    await phone.app.saveDoc(doc.takeSave()!);
    await sync.sync();
    final noteChanged = cloud.tables['notes']![doc.id]!['changed_at'];
    sync.dispose();

    // On a second device the note holds its text and items in the same order.
    final laptop = await _Device.open();
    sync = await laptop.signIn(_ali);
    sync.dispose();
    expect(
      [for (final b in await laptop.app.notes.blocks(doc.id)) '${b.kind} ${b.text}'],
      [
        'text Market', 'check milk', 'check bread', 'check eggs', 'text Hardware', 'check nails', 'check glue', //
      ],
    );

    // Both offline: milk ticked on the phone's card, eggs in the note on the laptop.
    await phone.app.tickItem(doc.id, doc.blocks[1].id);
    await laptop.edit(doc.id, (d) => d.tick(3));
    for (final device in [phone, laptop, phone]) {
      sync = await device.signIn(_ali);
      expect(sync.error, isNull);
      sync.dispose();
    }
    expect(await phone.ticked(doc.id), ['milk', 'eggs']);
    expect(await laptop.ticked(doc.id), ['milk', 'eggs']);
    // A tick changes the item's row only.
    expect(cloud.tables['notes']![doc.id]!['changed_at'], noteChanged);
  });

  test('formatting and line kinds reach a second device as they were written', () async {
    final phone = await _Device.open();
    var sync = await phone.signIn(_ali);
    final top = Place.top(phone.app.accounts.single.id);
    final doc = NoteDoc.fresh(id: AppRepository.newId(), accountId: top.accountId!, newId: AppRepository.newId)
      ..setTitle('Plan');
    doc.paste(0, 0, 0, 'Goals\nShip it bold\nfirst\nsecond');
    doc
      ..setKind(0, BlockKind.h1)
      ..setMarked(
        1,
        MarkedText('Ship it bold', [
          const Mark(MarkKind.bold, 8, 12),
          const Mark(MarkKind.link, 0, 4, 'https://a.example'),
        ]),
      )
      ..setKind(2, BlockKind.bullet)
      ..setKind(3, BlockKind.number);
    await phone.app.saveDoc(doc.takeSave()!);
    await sync.sync();
    sync.dispose();

    final laptop = await _Device.open();
    sync = await laptop.signIn(_ali);
    sync.dispose();
    final blocks = await laptop.app.notes.blocks(doc.id);
    expect(
      [for (final b in blocks) '${b.kind} ${b.text}'],
      ['h1 Goals', 'text Ship it bold', 'bullet first', 'number second'],
    );
    expect(MarkedText.parse(blocks[1].text, blocks[1].marks), doc.blocks[1].marked);
  });

  test('a cloud without the checked_mode column keeps syncing; a note that needs it waits for its migration', () async {
    cloud.lacking['notes'] = {'checked_mode'};
    final phone = await _Device.open();
    var sync = await phone.signIn(_ali);
    final home = Place.top(phone.app.accounts.single.id);
    Future<String> write(String title) async {
      final d = NoteDoc.fresh(id: AppRepository.newId(), accountId: home.accountId!, newId: AppRepository.newId)
        ..setTitle(title);
      await phone.app.saveDoc(d.takeSave()!);
      return d.id;
    }

    final plain = await write('Plain');
    final list = await write('Ticked at the bottom');
    await phone.app.setCheckedMode((await phone.app.notes.note(list))!, CheckedMode.bottom);
    await sync.sync();
    expect(sync.status, SyncState.synced);
    expect(sync.error, isNull);
    expect(cloud.tables['notes']!.keys, [plain]);
    expect(cloud.tables['notes']![plain]!.containsKey('checked_mode'), isFalse);
    expect(cloud.tables['note_blocks'], hasLength(2));
    // It waits on this device without counting as a change to sync, as rows for a table the cloud lacks do.
    expect(sync.pending, 0);
    expect(await phone.app.repo.db.query('sync_outbox', where: 'row_id = ?', whereArgs: [list]), hasLength(1));
    sync.dispose();

    // The migration is run: the note that waited goes up, its mode with it.
    cloud.lacking.clear();
    sync = await phone.signIn(_ali);
    expect(sync.pending, 0);
    expect(cloud.tables['notes']![list]!['checked_mode'], CheckedMode.bottom);
    sync.dispose();

    final laptop = await _Device.open();
    sync = await laptop.signIn(_ali);
    expect((await laptop.app.notes.note(list))!.checkedMode, CheckedMode.bottom);
    expect((await laptop.app.notes.note(plain))!.checkedMode, CheckedMode.stay);
    sync.dispose();
  });

  test(
    'two devices offline put two categories under each other: after sync both show one tree, nothing lost',
    () async {
      final phone = await _Device.open();
      var sync = await phone.signIn(_ali);
      final work = await phone.app.addCategory(const Place.home(), name: 'Work');
      final a = await phone.app.addCategory(work, name: 'A');
      final b = await phone.app.addCategory(work, name: 'B');
      await phone.app.addCategory(b, name: 'Inside B');
      for (final (p, title) in [(a, 'In A'), (b, 'In B')]) {
        final d = NoteDoc.fresh(
          id: AppRepository.newId(),
          accountId: p.accountId!,
          categoryId: p.categoryId,
          newId: AppRepository.newId,
        )..setTitle(title);
        await phone.app.saveDoc(d.takeSave()!);
      }
      await sync.sync();
      sync.dispose();
      final laptop = await _Device.open();
      sync = await laptop.signIn(_ali);
      sync.dispose();

      // Both offline: A under B on the phone, then B under A on the laptop.
      await phone.app.moveCategoryInto(a, b);
      await Future<void>.delayed(const Duration(milliseconds: 5));
      await laptop.app.moveCategoryInto(b, a);

      for (final device in [phone, laptop, phone, laptop]) {
        sync = await device.signIn(_ali);
        expect(sync.error, isNull);
        sync.dispose();
      }
      // The later change, B under A, is the one undone: B goes directly in Work, and A stays under it.
      List<String> below(_Device d) => [...d.paths().where((p) => p.contains(' > '))];
      expect(below(phone), below(laptop));
      expect(below(phone), ['Work > B', 'Work > B > Inside B', 'Work > B > A']);
      for (final device in [phone, laptop]) {
        expect(device.app.noteCount(work), 2);
        expect((await device.app.notes.search(work, 'in')).total, 2);
      }
      expect(cloud.tables['categories']![b.categoryId]!['parent_id'], isNull);
      expect(cloud.tables['categories']![a.categoryId]!['parent_id'], b.categoryId);
    },
  );

  test('a card dragged between two others is there on a second device', () async {
    final phone = await _Device.open();
    var sync = await phone.signIn(_ali);
    final work = await phone.app.addCategory(const Place.home(), name: 'Work');
    final ids = <String>[];
    for (final title in ['one', 'two', 'three', 'four']) {
      final d = NoteDoc.fresh(id: AppRepository.newId(), accountId: work.accountId!, newId: AppRepository.newId)
        ..setTitle(title);
      await phone.app.saveDoc(d.takeSave()!);
      ids.add(d.id);
    }
    Future<List<String>> titles(_Device d) async => [
      for (final i in (await d.app.notes.inPlace(work)).items) i.note.title,
    ];
    expect(await titles(phone), ['four', 'three', 'two', 'one']);
    final one = (await phone.app.notes.note(ids[0]))!;
    await phone.app.placeNote(one, (await phone.app.notes.note(ids[3]))!, after: true);
    expect(await titles(phone), ['four', 'one', 'three', 'two']);
    await sync.sync();
    sync.dispose();

    final laptop = await _Device.open();
    sync = await laptop.signIn(_ali);
    expect(await titles(laptop), ['four', 'one', 'three', 'two']);
    sync.dispose();
  });

  test('own reminders stay with their person; one for everyone reaches all, and Done by one is done for all', () async {
    // The cloud has no reminders yet: the rest syncs and they wait, uncounted, for the migration.
    final held = cloud.tables.remove('reminders')!;
    final phone = await _Device.open();
    final before = phone.app.settings.userId;
    final work = await phone.app.addCategory(const Place.home(), name: 'Work');
    final d = NoteDoc.fresh(id: AppRepository.newId(), accountId: work.accountId!, newId: AppRepository.newId)
      ..setTitle('Bins');
    await phone.app.saveDoc(d.takeSave()!);
    final at = DateTime.now().subtract(const Duration(minutes: 5));
    Future<void> add(_Device on, {bool everyone = false}) => on.app.addReminder(
      accountId: work.accountId!,
      noteId: d.id,
      time: ReminderTime(at),
      everyone: everyone,
    );
    await add(phone);
    // Set before signing in, and still this person's after it.
    expect((await phone.app.reminders.active()).single.reminder.userId, before);
    var sync = await phone.signIn(_ali);
    expect((sync.status, sync.pending, sync.error), (SyncState.synced, 0, null));
    expect((await phone.app.reminders.active()).single.reminder.userId, _ali);
    sync.dispose();

    cloud.tables['reminders'] = held;
    sync = await phone.signIn(_ali);
    await add(phone, everyone: true);
    await phone.app.repo.inviteByEmail(accountId: work.accountId!, email: 'sara@example.com', role: AccountRole.viewer);
    await phone.app.changed();
    await sync.sync();
    expect(held, hasLength(2));
    sync.dispose();

    // Sara may only view, gets the one for everyone, and sets her own.
    final laptop = await _Device.open();
    sync = await laptop.signIn(_sara);
    await sync.acceptInvitation(sync.invitations.single);
    final shared = (await laptop.app.reminders.active()).single.reminder;
    expect((shared.forEveryone, laptop.app.canChangeReminder(shared)), (true, false));
    expect(await laptop.app.doneReminder(shared.id), isNull);
    expect(await laptop.app.canRemindAll(work.accountId!), isFalse);
    await add(laptop);
    // Her snooze is hers.
    await laptop.app.snoozeReminder(shared.id, at.add(const Duration(hours: 1)));
    await sync.sync();
    expect((sync.rejected, held.length), (0, 3));
    expect(held[shared.id]!['snoozed_until'], isNull);
    sync.dispose();

    sync = await phone.signIn(_ali);
    expect(await phone.app.canRemindAll(work.accountId!), isTrue);
    expect([for (final i in await phone.app.reminders.active()) i.reminder.userId]..sort((a, b) => a == null ? 1 : -1), [
      _ali,
      null,
    ]);
    await phone.app.doneReminder(shared.id);
    await sync.sync();
    sync.dispose();

    sync = await laptop.signIn(_sara);
    expect((await laptop.app.reminders.active()).single.reminder.userId, _sara);
    sync.dispose();
  });

  test('a picture, a 30 MB video and a sheet reach a second person whole and in place; a viewer cannot write', () async {
    Uint8List noise(int length, int seed) {
      final r = Random(seed);
      final words = Uint32List(length ~/ 4);
      for (var i = 0; i < words.length; i++) {
        words[i] = r.nextInt(1 << 32);
      }
      return words.buffer.asUint8List();
    }

    Future<void> until(bool Function() done) async {
      for (var i = 0; i < 400 && !done(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
      }
      expect(done(), isTrue);
    }

    final phone = await _Device.open();
    var sync = await phone.signIn(_ali);
    final work = await phone.app.addCategory(const Place.home(), name: 'Work');
    await phone.app.repo.inviteByEmail(accountId: work.accountId!, email: 'sara@example.com', role: AccountRole.viewer);
    final doc = NoteDoc.fresh(id: AppRepository.newId(), accountId: work.accountId!, newId: AppRepository.newId)
      ..setTitle('Trip')
      ..paste(0, 0, 0, 'one\ntwo\nthree');
    await phone.app.saveDoc(doc.takeSave()!);

    final film = noise(30 * 1024 * 1024, 1);
    final sheet = noise(2 * 1024 * 1024, 2);
    final made = <NoteFile>[];
    for (final (name, bytes, at) in [('film.mp4', film, 1), ('Costs.xlsx', sheet, 2)]) {
      final block = AppRepository.newId();
      final ready = await Files.prepareBytes(bytes, name: name);
      final f = await phone.files.keep(ready, accountId: doc.accountId, noteId: doc.id, blockId: block);
      await phone.edit(doc.id, (d) => d.insertAttached(at, d.blocks[at].text.length, id: block, kind: f.kind));
      made.add(f);
    }
    expect((await phone.app.notes.files.find(made[0].id))!.inCloud, isFalse);

    // The connection goes after two parts of five; the next try sends only what is missing.
    cloud.cutAfter = 2;
    await sync.sync();
    await until(() => phone.files.waiting == 1 && !phone.files.isSending(made[0].id));
    await Future<void>.delayed(const Duration(milliseconds: 200));
    final half = (await phone.app.notes.files.uploads()).single;
    expect((half.id, half.tries, half.session != null), (made[0].id, 1, true));
    cloud.cutAfter = null;
    phone.files.offline();
    await sync.sync();
    await until(() => phone.files.waiting == 0);
    expect(cloud.parts, hasLength(1));
    expect(listEquals(cloud.stored[made[0].path]!, film), isTrue);
    await sync.sync();
    expect(cloud.tables['note_files']!.values.every((r) => r['uploaded_at'] != null), isTrue);
    sync.dispose();

    final laptop = await _Device.open();
    sync = await laptop.signIn(_sara);
    await sync.acceptInvitation(sync.invitations.single);
    expect([for (final b in await laptop.app.notes.blocks(doc.id)) b.kind], ['text', 'text', 'video', 'file', 'text']);
    await until(() => laptop.files.isHere(made[1].id));
    expect(laptop.files.isHere(made[0].id), isFalse);
    await laptop.files.fetch((await laptop.app.notes.files.find(made[0].id))!);
    expect(listEquals((await laptop.files.read(made[0].id))!, film), isTrue);
    expect(listEquals((await laptop.files.read(made[1].id))!, sheet), isTrue);

    // The bucket keeps a viewer's hands off, whatever their app asks.
    await sync.fileCloud.remove([made[0].path]);
    expect(cloud.stored, hasLength(2));
    await expectLater(
      sync.fileCloud.put(made[0].path, bytes: 4, mime: 'a/b', read: (_, _) async => Uint8List(4)),
      throwsA(isA<StorageException>()),
    );

    await sync.signOut();
    expect((laptop.files.isHere(made[0].id), laptop.files.isHere(made[1].id)), (false, false));
    sync.dispose();

    sync = await phone.signIn(_ali);
    await phone.app.deleteNoteForever((await phone.app.notes.note(doc.id))!);
    await sync.sync();
    await until(() => cloud.stored.isEmpty);
    sync.dispose();
  });
}
