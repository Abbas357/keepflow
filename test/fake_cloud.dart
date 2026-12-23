import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:keepflow/data/db/app_database.dart';
import 'package:keepflow/data/files/file_store_io.dart';
import 'package:keepflow/data/models/models.dart';
import 'package:keepflow/data/repositories/app_repository.dart';
import 'package:keepflow/services/cloud_sync.dart';
import 'package:keepflow/services/files.dart';
import 'package:keepflow/state/app_controller.dart';
import 'package:keepflow/state/note_doc.dart';
import 'package:keepflow/state/settings_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const ali = '00000000-0000-4000-8000-00000000000a';
const sara = '00000000-0000-4000-8000-00000000000b';
const people = {ali: ('Ali', 'ali@example.com'), sara: ('Sara', 'sara@example.com')};

/// Just enough of PostgREST and the rules of 0001_shell.sql and 0002_notes.sql: members read, owners and
/// editors write, and a note or block older than the stored one is not kept.
class FakeCloud {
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
    'notice_mutes': {},
  };

  /// The bucket, and uploads begun in parts: who began each, its path, its length and what has come.
  final stored = <String, Uint8List>{};
  final parts = <String, (String, int, BytesBuilder)>{};

  /// Parts of a big upload taken before the connection is cut; null for no cut.
  int? cutAfter;

  /// Whether the bucket copies a file now.
  bool copies = true;

  /// The table whose next request finds the connection gone.
  String? drops;
  final notified = <List<String>>[];

  /// What the app sent for each push, word for word.
  final pushes = <String>[];

  /// The notes of each statement that wrote some, with whether each was marked gone.
  final noteWrites = <Map<String, bool>>[];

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
      table == 'notice_mutes' ? row['user_id'] == uid :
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
      case 'notice_mutes':
        return row['user_id'] == uid && _membership(uid, row['account_id']) != null;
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
    if (table == 'notice_mutes') row = {...row, 'id': '${row['user_id']}|${row['account_id']}'};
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
    // As 0007_together.sql: the cloud says who edited.
    if (table == 'notes' && !older && row.containsKey('edited_by')) {
      final edited = old == null ? row['edited_by'] != '' : row['edited_at'] != old['edited_at'];
      row = {...row, 'edited_by': edited ? uid : old?['edited_by'] ?? ''};
    }
    // As 0008_lock.sql: whether a note is private goes by its own stamp.
    final chosen = table == 'notes' && old != null ? row['private_at'] as String? : null;
    final had = old?['private_at'] as String?;
    final sooner = chosen == null || had != null && DateTime.parse(chosen).isBefore(DateTime.parse(had));
    final private = old != null && table == 'notes'
        ? {for (final c in ['private', 'private_at']) if ((sooner ? old : row).containsKey(c)) c: (sooner ? old : row)[c]}
        : const <String, dynamic>{};
    tables[table]![row['id'] as String] = {...?old, if (!older) ...row, ...private, 'updated_at': _now()};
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
        'display_name': people[uid]!.$1,
        'email': people[uid]!.$2,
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
          'is' => have == arg,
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

    if (at.first == 'object' && at[1] == 'copy') {
      final asked = jsonDecode(utf8.decode(body)) as Map;
      final (from, to) = ('${asked['sourceKey']}', '${asked['destinationKey']}');
      res.headers.contentType = ContentType.json;
      if (!copies) return say(503, utf8.encode('{"message": "later"}'));
      if (!reads(from) || !writes(to)) return say(403, utf8.encode('{"message": "row-level security"}'));
      final have = stored[from];
      if (have == null) return say(404, utf8.encode('{"error": "not_found", "message": "Object not found"}'));
      stored[to] = have;
      return say(200, utf8.encode('{"Key": "notes/$to"}'));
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
      pushes.add(body);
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
              if (m['user_id'] == null && m['status'] == 'pending' && m['email'] == people[uid]?.$2)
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
          members[m['id'] as String] = {...m, 'user_id': uid, 'display_name': people[uid]!.$1, 'status': 'active'};
          reply = m['account_id'];
      }
    } else if (segments.length >= 3 && tables.containsKey(segments.last)) {
      final table = segments.last;
      if (table == drops) {
        drops = null;
        (await res.detachSocket(writeHeaders: false)).destroy();
        return;
      }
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
          if (table == 'notes') noteWrites.add({for (final r in rows) r['id'] as String: r['deleted_at'] != null});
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
class FakePrefs implements SharedPreferences {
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

class Device {
  final AppController app;
  final Files files;
  final Directory folder;
  Device(this.app, this.files, this.folder);

  /// [again]: the same device after its app was closed.
  static Future<Device> open({Device? again}) async {
    final settings = again?.app.settings ?? SettingsController(FakePrefs());
    await settings.setOnboarded();
    // Its own file: every open of the in-memory path in one test run is the same database.
    final folder = again?.folder ?? Directory.systemTemp.createTempSync('keepflow_device');
    if (again == null) {
      addTearDown(() async {
        // A file still arriving is let in first, or the folder is not empty when it is deleted.
        for (var i = 0; folder.existsSync() && i < 20; i++) {
          try {
            folder.deleteSync(recursive: true);
          } on FileSystemException {
            await Future<void>.delayed(const Duration(milliseconds: 50));
          }
        }
      });
    }
    final db = await AppDatabase.openWith(databaseFactoryFfi, '${folder.path}/keepflow.db');
    addTearDown(db.close);
    final app = AppController(AppRepository(db, Actor(settings.userId, 'Someone')), settings);
    await app.load();
    final files = Files(app, store: () async => FolderFileStore(Directory('${folder.path}/files')));
    final device = Device(app, files, folder);
    addTearDown(() {
      if (!device._closed) files.dispose();
    });
    await files.start();
    return device;
  }

  bool _closed = false;

  Future<void> close() async {
    _closed = true;
    files.dispose();
    await app.repo.db.close();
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
          'email': people[uid]!.$2,
          'app_metadata': <String, Object>{},
          'user_metadata': {'full_name': people[uid]!.$1},
          'created_at': '2026-12-01T00:00:00Z',
        },
      }),
    );
    final sync = TestSync(app, app.settings, files: files);
    await sync.start();
    return sync;
  }

  /// Opens the note as the editor does, lets [edit] change it, and saves it.
  Future<void> edit(String noteId, void Function(NoteDoc doc) edit, {bool sitting = false}) async {
    final doc = NoteDoc.load(
      (await app.notes.note(noteId))!,
      await app.notes.blocks(noteId),
      newId: AppRepository.newId,
    );
    edit(doc);
    final (stamps, stamp) = await app.saveDoc(doc.takeSave()!, sitting: sitting);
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

class TestSync extends CloudSync {
  TestSync(super.app, super.settings, {super.files});

  @override
  bool get available => true;
}
