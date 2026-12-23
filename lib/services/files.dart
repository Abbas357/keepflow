import 'dart:async';
import 'dart:io' show File;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:image_picker/image_picker.dart' show XFile;
import 'package:video_player/video_player.dart';

import '../data/files/file_store.dart';
import '../data/files/picture.dart';
import '../data/models/models.dart';
import '../data/repositories/app_repository.dart';
import '../data/repositories/file_repository.dart';
import '../state/app_controller.dart';
import '../state/file_rules.dart';
import '../state/upload_queue.dart';
import 'file_cloud.dart';
import 'made_file.dart';

/// Why a file was not taken or not opened, in words for the person.
class FileProblem implements Exception {
  final String message;
  const FileProblem(this.message);

  @override
  String toString() => message;
}

/// A file read and made ready, not in a note yet.
typedef ReadyFile = ({String kind, String name, String mime, Uint8List bytes, int? width, int? height});

/// Room taken by the files of one top category.
typedef AccountRoom = ({String accountId, int here, int cloud});

/// Pictures, videos and files: their bytes on this device, on their way to the cloud, and on their way from it.
/// The facts about them sync as rows, like the rest of a note (`FileRepository`).
class Files extends ChangeNotifier {
  final AppController app;
  final Future<FileStore> Function() _openStore;

  Files(this.app, {Future<FileStore> Function()? store}) : _openStore = store ?? FileStore.open;

  FileRepository get _repo => app.notes.files;

  FileStore? _store;
  Future<void>? _opening;
  Map<String, int> _kept = {};
  UploadQueue _queue = UploadQueue();

  /// Null until a sync has gone through: only then does the cloud know the category a file belongs to.
  FileCloud? _cloud;
  bool _cutOff = false;

  /// Changes when the device's copy is wiped, so work begun before it writes nothing after it.
  var _era = 0;
  Timer? _next;
  Timer? _look;
  int _seenRevision = 0;
  final _arriving = <String, Future<bool>>{};
  final _arrived = <String, double>{};
  bool _fetching = false;

  /// Files the cloud said it does not have whole, and until when they are not asked for again by themselves.
  final _absent = <String, DateTime>{};
  bool _disposed = false;

  bool get _tied => app.settings.cloudUserId != null;

  /// Whether what is here is known yet.
  bool get ready => _store != null;

  bool isHere(String id) => _kept.containsKey(id);

  /// Waiting to go to the cloud, or on its way there.
  bool isWaiting(String id) => _tied && _queue.holds(id);
  bool isSending(String id) => _queue.sending == id;
  double get sent => _queue.progress;

  /// How much of a file on its way here has come, from 0 to 1; null when it is not on its way.
  double? arriving(String id) => _arriving.containsKey(id) ? _arrived[id] ?? 0 : null;

  /// Files that signing out would lose, and those whose move it would stop.
  int get waiting => _tied ? _queue.waiting.length + _toCopy : 0;
  int _toCopy = 0;

  /// Safe to call again; everything here waits for it.
  Future<void> open() => _opening ??= () async {
    try {
      final store = await _openStore();
      final kept = await store.kept();
      _queue = UploadQueue(await _repo.uploads());
      _store = store;
      _kept = kept;
    } on Object catch (e) {
      _opening = null;
      debugPrint('KeepFlow: the files on this device could not be opened (${e.runtimeType})');
      rethrow;
    }
    _tell();
  }();

  Future<void> start() async {
    _seenRevision = app.revision;
    app.fileIsHere = (id) => !ready || isHere(id);
    app.addListener(_onApp);
    unawaited(MadeFile.clear());
    try {
      await open();
      await _tidy();
      await _copyAll();
      await _enqueue();
      if (!_tied) {
        await app.finishMoves();
        await _sweep(null);
      }
    } on Object catch (e) {
      debugPrint('KeepFlow: files were not made ready (${e.runtimeType})');
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _next?.cancel();
    _look?.cancel();
    app.removeListener(_onApp);
    super.dispose();
  }

  void _tell() {
    if (!_disposed) notifyListeners();
  }

  /// A block was added, removed or brought back: what waits is looked at again. It is sent after the sync that every
  /// change brings, for the cloud must know the category first.
  void _onApp() {
    if (app.revision == _seenRevision) return;
    _seenRevision = app.revision;
    _look?.cancel();
    _look = Timer(const Duration(milliseconds: 500), () => unawaited(_enqueueSoon()));
  }

  Future<void> _enqueueSoon() async {
    try {
      await _copyAll();
      await _enqueue();
    } on Object catch (e) {
      debugPrint('KeepFlow: files wait (${e.runtimeType})');
    }
  }

  // ---------------------------------------------------------------- putting one in

  /// Reads [from] and makes it ready: a picture is made smaller, anything else stays as it is. Throws [FileProblem]
  /// with nothing kept.
  static Future<ReadyFile> prepare(XFile from) async {
    final int size;
    final Uint8List bytes;
    try {
      size = await from.length();
      if (size > FileRules.maxBytes) throw const FileProblem(FileRules.tooBig);
      bytes = await from.readAsBytes();
    } on FileProblem {
      rethrow;
    } on Object {
      throw const FileProblem('This file could not be read.');
    }
    return prepareBytes(bytes, name: from.name, mime: from.mimeType);
  }

  static Future<ReadyFile> prepareBytes(Uint8List bytes, {required String name, String? mime}) async {
    if (bytes.length > FileRules.maxBytes) throw const FileProblem(FileRules.tooBig);
    if (bytes.isEmpty) throw const FileProblem('This file is empty.');
    final type = FileRules.mimeOf(name, mime);
    final kind = FileRules.kindOf(type);
    final called = FileRules.safeName(name);
    if (kind == BlockKind.image) {
      final made = await makePicture(bytes, FileRules.maxSide);
      if (made != null) {
        final dot = called.lastIndexOf('.');
        final stem = dot > 0 ? called.substring(0, dot) : called;
        return (
          kind: kind,
          name: '$stem.${made.mime == 'image/png' ? 'png' : 'jpg'}',
          mime: made.mime,
          bytes: made.bytes,
          width: made.width,
          height: made.height,
        );
      }
    }
    // A picture this device cannot read goes in as the file it is.
    final plain = kind == BlockKind.image ? BlockKind.file : kind;
    return (kind: plain, name: called, mime: type, bytes: bytes, width: null, height: null);
  }

  /// Keeps [f] on this device for block [blockId], which the note gets next. Throws [FileProblem] with nothing left
  /// behind.
  Future<NoteFile> keep(
    ReadyFile f, {
    required String accountId,
    required String noteId,
    required String blockId,
    String? id,
    int? durationMs,
  }) async {
    // Only an import knows the id before: a file that an import left without its note is then written again.
    final again = id != null;
    id ??= AppRepository.newId();
    final file = NoteFile(
      id: id,
      accountId: accountId,
      noteId: noteId,
      blockId: blockId,
      kind: f.kind,
      name: f.name,
      path: FileRules.path(accountId, noteId, id),
      mime: f.mime,
      bytes: f.bytes.length,
      width: f.width,
      height: f.height,
      durationMs: durationMs,
    );
    try {
      await open();
      if (_kept.isEmpty) unawaited(_store!.askToStay());
    } on Object {
      throw const FileProblem('Files cannot be kept on this device.');
    }
    // The row before the bytes: a file with no row is cleared away (_tidy).
    await _repo.add(file, again: again);
    try {
      await _store!.write(id, f.bytes);
    } on Object {
      await _repo.remove(id);
      throw const FileProblem('There is no room for this file on this device.');
    }
    _kept[id] = f.bytes.length;
    if (file.isPicture) await _makeSmall(id, f.bytes);
    if (file.kind == BlockKind.video && durationMs == null) unawaited(_measure(file));
    _tell();
    return file;
  }

  Future<void> _makeSmall(String id, Uint8List bytes) async {
    try {
      final small = await makePicture(bytes, FileRules.smallSide);
      if (small != null) await _store!.write(id, small.bytes, small: true);
    } on Object {
      // Cards show the picture itself.
    }
  }

  /// A video's length and shape, where this device can play it.
  Future<void> _measure(NoteFile f) async {
    final at = await _store!.address(f.id, name: FileRules.safeName(f.name), mime: f.mime);
    if (at == null) return;
    VideoPlayerController? player;
    try {
      player = playerOf(at);
      await player.initialize().timeout(const Duration(seconds: 15));
      final v = player.value;
      if (_disposed || !v.isInitialized || v.duration <= Duration.zero) return;
      await _repo.setFacts(
        f.id,
        width: v.size.width.round(),
        height: v.size.height.round(),
        durationMs: v.duration.inMilliseconds,
      );
      await app.notesChanged();
    } on Object {
      // Its tile shows no length.
    } finally {
      unawaited(player?.dispose().catchError((_) {}));
      _store!.release(at);
    }
  }

  static VideoPlayerController playerOf(Uri at) =>
      kIsWeb ? VideoPlayerController.networkUrl(at) : VideoPlayerController.file(File.fromUri(at));

  // ---------------------------------------------------------------- to the cloud

  /// Called after a sync went through.
  Future<void> online(FileCloud cloud) async {
    _cloud = cloud;
    try {
      await open();
      if (_cutOff) _queue.wake();
      _cutOff = false;
      await _tidy();
      await _copyAll(cloud: cloud);
      await _enqueue();
      unawaited(_send());
      await _fetchAll();
      await _sweep(cloud);
    } on Object catch (e) {
      debugPrint('KeepFlow: files wait (${e.runtimeType})');
    }
  }

  /// Called when a sync could not reach the cloud.
  void offline() => _cutOff = true;

  /// What waits, as the notes say now: a file whose block was taken out is not sent, one brought back is.
  Future<void> _enqueue() async {
    if (!ready) return;
    final era = _era;
    final ids = await _repo.notUploaded();
    if (era != _era) return;
    var changed = false;
    for (final u in _queue.waiting) {
      if (ids.contains(u.id) || isSending(u.id)) continue;
      _queue.remove(u.id);
      await _repo.dropUpload(u.id);
      changed = true;
    }
    for (final id in ids) {
      if (!isHere(id) || _queue.holds(id)) continue;
      _queue.add(id);
      await _repo.keepUpload(Upload(id));
      changed = true;
    }
    if (changed) _tell();
  }

  /// One at a time, until none may go now.
  Future<void> _send() async {
    _next?.cancel();
    final era = _era;
    while (_cloud != null && ready && !_disposed && era == _era) {
      final now = DateTime.now();
      final next = _queue.start(now);
      if (next == null) {
        final at = _queue.wakeAt(now);
        if (at != null) _next = Timer(at.difference(now), () => unawaited(_send()));
        return;
      }
      _tell();
      try {
        final f = await _repo.find(next.id);
        final size = _kept[next.id];
        if (f != null && size != null && !f.inCloud) {
          await _cloud!.put(
            f.path,
            bytes: size,
            mime: f.mime,
            read: (from, to) async =>
                await _store!.read(f.id, from: from, to: to) ?? (throw StateError('The file is gone')),
            session: next.session,
            onSession: (where) {
              if (era != _era) return;
              _queue.session(f.id, where);
              final u = _queue.find(f.id);
              if (u != null) unawaited(_repo.keepUpload(u));
            },
            onProgress: (part) {
              _queue.moved(f.id, part);
              _tell();
            },
          );
          if (era != _era) return;
          await _repo.setUploaded([f.id], DateTime.now());
          await _repo.copied(f.id);
        }
        _queue.done(next.id);
        await _repo.dropUpload(next.id);
        if (f != null) await app.notesChanged();
      } on Object catch (e) {
        if (era != _era) return;
        debugPrint('KeepFlow: an upload waits (${e.runtimeType})');
        final u = _queue.failed(next.id, DateTime.now());
        if (u != null) await _repo.keepUpload(u);
      }
      _tell();
    }
  }

  /// Files whose note is gone for good, or whose block was taken out 30 days ago, leave the cloud. [cloud] is null
  /// on a device that never signed in: there they only leave the device.
  Future<void> _sweep(FileCloud? cloud) async {
    final gone = await _repo.toSweep(DateTime.now());
    if (gone.isEmpty) return;
    await cloud?.remove([
      for (final f in gone)
        if (f.path.isNotEmpty) f.path,
    ]);
    await _repo.swept([for (final f in gone) f.id]);
    await _tidy();
    // Counted as a change, so the emptied rows go up.
    await app.notesChanged();
  }

  /// Paths in the cloud of every file in the person's own categories, one still on its way there too.
  Future<List<String>> owned() => _repo.owned();

  // ---------------------------------------------------------------- from the cloud

  /// What comes by itself: pictures, and files up to 5 MB.
  Future<void> _fetchAll() async {
    if (_fetching) return;
    _fetching = true;
    try {
      var failed = 0;
      for (final f in await _repo.fetchable()) {
        if (_cloud == null || _disposed || failed >= 3) return;
        if (isHere(f.id) || !FileRules.comesByItself(f.kind, f.bytes)) continue;
        if (_absent[f.id]?.isAfter(DateTime.now()) ?? false) continue;
        if (!await _fetch(f) && !_absent.containsKey(f.id)) failed++;
      }
    } finally {
      _fetching = false;
    }
  }

  /// Brings [f] here, because the person opened it or asked to keep it. Throws [FileProblem].
  /// [passing]: for a moment only, so whether it was let go stays as it is.
  Future<void> fetch(NoteFile f, {bool passing = false}) async {
    if (isHere(f.id)) return;
    if (!f.inCloud) throw const FileProblem('It has not reached the cloud yet from the device it was added on.');
    if (_cloud == null) throw const FileProblem('It is not on this device. Connect to the internet to fetch it.');
    if (!passing) await _repo.letGo(f.id, false);
    if (!await _fetch(f)) throw const FileProblem('It could not be fetched. Check the connection and try again.');
  }

  Future<bool> _fetch(NoteFile f) => _arriving[f.id] ??= () async {
    final era = _era;
    try {
      _tell();
      final bytes = await _cloud!.get(
        f.path,
        bytes: f.bytes,
        onProgress: (part) {
          // A step at a time: every part that comes would redraw the note.
          if (part - (_arrived[f.id] ?? 0) < 0.02) return;
          _arrived[f.id] = part;
          _tell();
        },
      );
      if (era != _era) return false;
      if (_kept.isEmpty) unawaited(_store!.askToStay());
      await _store!.write(f.id, bytes);
      if (era != _era) {
        await _store!.delete([f.id]);
        return false;
      }
      _kept[f.id] = bytes.length;
      _absent.remove(f.id);
      if (f.isPicture) await _makeSmall(f.id, bytes);
      return true;
    } on NotThere {
      _absent[f.id] = DateTime.now().add(const Duration(hours: 1));
      return false;
    } on Object catch (e) {
      debugPrint('KeepFlow: a file did not arrive (${e.runtimeType})');
      return false;
    } finally {
      unawaited(_arriving.remove(f.id));
      _arrived.remove(f.id);
      _tell();
    }
  }();

  // ---------------------------------------------------------------- copies, for a note that moved or was copied

  Future<void>? _copying;

  /// Gives each file of a note that was written anew its bytes: from the file it was, on this device at once, and in
  /// the cloud when there is one to ask. A copy that is not finished now is taken up again.
  Future<void> _copyAll({FileCloud? cloud}) async {
    // One round at a time: the next one starts from what this one left.
    while (_copying != null) {
      await _copying;
    }
    final done = _copying = _copyRound(cloud);
    try {
      await done;
    } finally {
      _copying = null;
    }
  }

  Future<void> _copyRound(FileCloud? cloud) async {
    if (!ready) return;
    final era = _era;
    final all = await _repo.copies();
    _toCopy = all.length;
    if (all.isEmpty) return;
    var finished = 0;
    for (final (:id, :file, :fromId, :path, :removed) in all) {
      if (_disposed || era != _era) return;
      try {
        if (file != null && !isHere(id) && isHere(fromId)) {
          for (final small in [false, true]) {
            final bytes = await _store!.read(fromId, small: small);
            if (era != _era) return;
            if (bytes != null) await _store!.write(id, bytes, small: small);
          }
          _kept[id] = _kept[fromId] ?? file.bytes;
        }
        final whole = file == null || file.inCloud || !_tied;
        if (!whole && cloud != null && path != null && fromId != id) {
          try {
            await cloud.copy(path, file.path);
            if (era != _era) return;
            await _repo.setUploaded([id], DateTime.now());
          } on NotThere {
            // Sent from here if it is here. If it is nowhere, there is nothing to wait for.
            if (isHere(id)) {
              await _repo.copyFromHere(id);
              continue;
            }
          }
        } else if (!whole && !(removed && path == null)) {
          // On its way up from here, or still to come from the device it was added on. One taken out of its note
          // is never sent, so nothing waits for it.
          continue;
        }
        await _repo.copied(id);
        finished++;
      } on Object catch (e) {
        debugPrint('KeepFlow: a file is still to be copied (${e.runtimeType})');
      }
    }
    if (era != _era || _disposed) return;
    _toCopy = all.length - finished;
    // Counted as a change: the move it belongs to may be finished now.
    if (finished > 0) {
      await app.notesChanged();
      await app.finishMoves();
    }
    _tell();
  }

  // ---------------------------------------------------------------- room

  bool canLetGo(NoteFile f) => isHere(f.id) && f.inCloud && _tied;

  /// Frees its room here. Only a file that is safely in the cloud; it comes back when it is opened. [passing]: one
  /// that was fetched for a moment, and comes by itself as before.
  Future<void> letGo(NoteFile f, {bool passing = false}) async {
    if (!canLetGo(f)) return;
    if (!passing) await _repo.letGo(f.id, true);
    await _forget([f.id]);
    _tell();
  }

  Future<(List<AccountRoom>, List<RoomFile>)> room() async {
    await open();
    final files = await _repo.room();
    final here = <String, int>{};
    final cloud = <String, int>{};
    for (final (:file, noteTitle: _, private: _) in files) {
      here[file.accountId] = (here[file.accountId] ?? 0) + (_kept[file.id] ?? 0);
      if (file.inCloud) cloud[file.accountId] = (cloud[file.accountId] ?? 0) + file.bytes;
    }
    return ([for (final id in here.keys) (accountId: id, here: here[id]!, cloud: cloud[id] ?? 0)], files);
  }

  Future<void> _forget(Iterable<String> ids) async {
    for (final id in ids) {
      _kept.remove(id);
      for (final small in [true, false]) {
        StoredPicture(this, id, small: small).evict().ignore();
      }
    }
    await _store!.delete(ids);
  }

  /// Files no note has any more leave this device.
  Future<void> _tidy() async {
    if (!ready) return;
    // In this order: a file is kept only after its row is there.
    final before = _kept.keys.toSet();
    final kept = await _store!.kept();
    final known = await _repo.known();
    final stray = kept.keys.where((id) => !known.contains(id)).toList();
    // One kept while this looked is not in what it found.
    _kept = {..._kept, ...kept}..removeWhere((id, _) => before.contains(id) && !kept.containsKey(id));
    if (stray.isNotEmpty) await _forget(stray);
    _tell();
  }

  /// The device's copy of everything goes: signed out, or erased.
  Future<void> wipe() async {
    _era++;
    _cloud = null;
    app.transfer.forget();
    unawaited(MadeFile.clear());
    _next?.cancel();
    _queue.clear();
    _kept = {};
    await _repo.forgetDevice();
    try {
      await open();
      await _store!.clear();
      _kept = {};
      _queue = UploadQueue();
    } on Object catch (e) {
      debugPrint('KeepFlow: files on this device were not cleared (${e.runtimeType})');
    }
    PaintingBinding.instance.imageCache
      ..clear()
      ..clearLiveImages();
    _tell();
  }

  // ---------------------------------------------------------------- reading one

  Future<Uint8List?> read(String id, {bool small = false}) async {
    await open();
    return await _store!.read(id, small: small) ?? (small ? await _store!.read(id) : null);
  }

  /// For a player or another app; give it back to [release]. Null when it is not here.
  Future<Uri?> address(NoteFile f) async {
    await open();
    return _store!.address(f.id, name: FileRules.safeName(f.name), mime: f.mime);
  }

  void release(Uri at) => _store?.release(at);
}

/// A picture kept on this device; [small] is its copy for cards.
class StoredPicture extends ImageProvider<(String, bool)> {
  final Files files;
  final String id;
  final bool small;

  const StoredPicture(this.files, this.id, {this.small = false});

  @override
  Future<(String, bool)> obtainKey(ImageConfiguration configuration) => SynchronousFuture((id, small));

  @override
  ImageStreamCompleter loadImage((String, bool) key, ImageDecoderCallback decode) =>
      OneFrameImageStreamCompleter(_load(decode));

  Future<ImageInfo> _load(ImageDecoderCallback decode) async {
    try {
      final bytes = await files.read(id, small: small);
      if (bytes == null) throw StateError('The picture is not on this device');
      final codec = await decode(await ui.ImmutableBuffer.fromUint8List(bytes));
      return ImageInfo(image: (await codec.getNextFrame()).image);
    } on Object {
      // Asked for again next time, not remembered as missing.
      scheduleMicrotask(() => PaintingBinding.instance.imageCache.evict((id, small)));
      rethrow;
    }
  }

  @override
  bool operator ==(Object other) => other is StoredPicture && other.id == id && other.small == small;

  @override
  int get hashCode => Object.hash(id, small);
}
