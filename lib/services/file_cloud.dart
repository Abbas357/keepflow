import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/config/cloud_config.dart';
import '../state/file_rules.dart';

/// A part of the file being sent, from one byte to another.
typedef ReadPart = Future<Uint8List> Function(int from, int to);

/// The cloud answered, and does not have the file, or not the whole of it.
class NotThere implements Exception {
  const NotThere();
}

/// Where the bytes go: cloud storage, or a stand-in for it in tests.
abstract class FileCloud {
  /// Through when all of it is there. A file already at [path] is this file: nothing is sent. [session] is where an
  /// earlier try was cut off, and [onSession] tells where this one can go on.
  Future<void> put(
    String path, {
    required int bytes,
    required String mime,
    required ReadPart read,
    String? session,
    void Function(String? session)? onSession,
    void Function(double part)? onProgress,
  });

  /// Throws [NotThere] when it is not there, or not whole.
  Future<Uint8List> get(String path, {required int bytes, void Function(double part)? onProgress});

  /// A copy of the file at [from], made in the cloud, at [to]; one that is there already is this one. Throws
  /// [NotThere] when there is none at [from].
  Future<void> copy(String from, String to);

  /// Those that are not there are no error.
  Future<void> remove(List<String> paths);
}

class SupabaseFiles implements FileCloud {
  final SupabaseClient client;
  final http.Client _http;

  SupabaseFiles(this.client, {http.Client? web}) : _http = web ?? http.Client();

  /// Up to this in one go; more in parts of this size, so that one cut off goes on where it was. It is the part size
  /// Supabase asks for.
  static const _part = 6 * 1024 * 1024;

  /// A connection that went quiet must end as a failure, or nothing after it would ever be sent. A part may be slow.
  static const _answer = Duration(seconds: 45);
  static const _partTime = Duration(minutes: 8);

  StorageFileApi get _bucket => client.storage.from(FileRules.bucket);

  Map<String, String> get _headers => {
    'apikey': CloudConfig.publishableKey,
    'authorization': 'Bearer ${client.auth.currentSession?.accessToken ?? ''}',
  };

  static bool _isThere(StorageException e) => e.statusCode == '409' || e.error == 'Duplicate';

  @override
  Future<void> put(
    String path, {
    required int bytes,
    required String mime,
    required ReadPart read,
    String? session,
    void Function(String? session)? onSession,
    void Function(double part)? onProgress,
  }) async {
    if (bytes <= _part) {
      try {
        await _bucket
            .uploadBinary(
              path,
              await read(0, bytes),
              fileOptions: FileOptions(contentType: mime, cacheControl: '31536000'),
              retryAttempts: 0,
            )
            .timeout(_partTime);
      } on StorageException catch (e) {
        if (!_isThere(e)) rethrow;
      }
      return;
    }

    // Supabase's resumable uploads (the TUS protocol).
    final base = Uri.parse('${client.storage.url}/upload/resumable');
    Uri at(String id) => base.replace(path: '${base.path}/$id');
    var sent = 0;
    var id = session;
    if (id != null) {
      final found = await _http.head(at(id), headers: {..._headers, 'tus-resumable': '1.0.0'}).timeout(_answer);
      final offset = int.tryParse(found.headers['upload-offset'] ?? '');
      if (found.statusCode < 300 && offset != null) {
        sent = offset;
      } else if (const {401, 423, 429}.contains(found.statusCode) || found.statusCode >= 500) {
        // Still there, only not now.
        throw StorageException('Not now', statusCode: '${found.statusCode}');
      } else {
        id = null;
      }
    }
    if (id == null) {
      final meta = {
        'bucketName': FileRules.bucket,
        'objectName': path,
        'contentType': mime,
        'cacheControl': '31536000',
      };
      final begun = await _http
          .post(
            base,
            headers: {
              ..._headers,
              'tus-resumable': '1.0.0',
              'upload-length': '$bytes',
              'upload-metadata': [for (final e in meta.entries) '${e.key} ${base64Encode(utf8.encode(e.value))}']
                  .join(','),
            },
          )
          .timeout(_answer);
      if (begun.statusCode == 409) return;
      if (begun.statusCode != 201) throw StorageException(begun.body, statusCode: '${begun.statusCode}');
      // Only its last part: the token goes to the project's own address and to no other.
      id = Uri.parse(begun.headers['location'] ?? '').pathSegments.lastOrNull;
      if (id == null || id.isEmpty) throw const StorageException('No place to upload to');
      onSession?.call(id);
    }
    while (sent < bytes) {
      onProgress?.call(sent / bytes);
      final to = sent + _part < bytes ? sent + _part : bytes;
      final answer = await _http
          .patch(
            at(id),
            headers: {
              ..._headers,
              'tus-resumable': '1.0.0',
              'upload-offset': '$sent',
              'content-type': 'application/offset+octet-stream',
            },
            body: await read(sent, to),
          )
          .timeout(_partTime);
      final offset = int.tryParse(answer.headers['upload-offset'] ?? '');
      if (answer.statusCode >= 300 || offset == null || offset <= sent) {
        if (answer.statusCode == 409 && await _whole(path, bytes)) return;
        // No such upload any more: begun again from the start next time.
        if (const {400, 404, 410}.contains(answer.statusCode)) onSession?.call(null);
        throw StorageException(answer.body, statusCode: '${answer.statusCode}');
      }
      sent = offset;
    }
    onProgress?.call(1);
  }

  Future<bool> _whole(String path, int bytes) async {
    try {
      return (await _bucket.info(path).timeout(_answer)).size == bytes;
    } on StorageException {
      return false;
    }
  }

  @override
  Future<Uint8List> get(String path, {required int bytes, void Function(double part)? onProgress}) async {
    final url = Uri.parse('${client.storage.url}/object/authenticated/${FileRules.bucket}/$path');
    final answer = await _http.send(http.Request('GET', url)..headers.addAll(_headers)).timeout(_answer);
    if (const {400, 404}.contains(answer.statusCode)) {
      await answer.stream.drain<void>().timeout(_answer);
      throw const NotThere();
    }
    if (answer.statusCode != 200) {
      throw StorageException(await answer.stream.bytesToString(), statusCode: '${answer.statusCode}');
    }
    final got = BytesBuilder(copy: false);
    await for (final part in answer.stream.timeout(_answer)) {
      got.add(part);
      if (got.length > FileRules.maxBytes) break;
      if (bytes > 0) onProgress?.call((got.length / bytes).clamp(0, 1).toDouble());
    }
    if (got.length != bytes) throw const NotThere();
    return got.takeBytes();
  }

  @override
  Future<void> copy(String from, String to) async {
    try {
      await _bucket.copy(from, to).timeout(_partTime);
    } on StorageException catch (e) {
      if (_isThere(e)) return;
      // Only when it is surely not there: a refusal for any other reason is tried again, or the file would be lost.
      if (e.statusCode == '404' || e.error == 'not_found') throw const NotThere();
      rethrow;
    }
  }

  @override
  Future<void> remove(List<String> paths) async {
    for (var i = 0; i < paths.length; i += 100) {
      await _bucket.remove(paths.sublist(i, i + 100 > paths.length ? paths.length : i + 100)).timeout(_answer);
    }
  }
}
