import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute;
import 'package:image_picker/image_picker.dart' show XFile;

import '../state/transfer/incoming.dart';
import '../state/transfer/keepflow_file.dart';
import '../state/transfer/takeout.dart';
import '../state/transfer/text_notes.dart';
import '../state/transfer/zip.dart';

/// The files a person picked to bring in, with every zip among them opened: one list of files by path. Nothing is
/// read but what is asked for.
class PickedFiles {
  final sizes = <String, int>{};
  final _read = <String, Future<Uint8List> Function()>{};
  final _changed = <String, DateTime>{};
  final _zipped = <String, ZipEntry>{};

  /// Names that more than one file has, each with other bytes.
  final _twice = <String>{};

  PickedFiles._();

  /// Text of a note is never near this: a bigger one is something else's.
  static const _mostText = 20 * 1024 * 1024;

  static Future<PickedFiles> open(List<XFile> files) async {
    final all = PickedFiles._();
    for (final f in files) {
      final length = await f.length();
      Future<Uint8List> read(int from, int to) async {
        final out = BytesBuilder(copy: false);
        if (to > from) await f.openRead(from, to).forEach(out.add);
        return out.takeBytes();
      }

      if (!ZipReader.isZip(await read(0, length < 4 ? length : 4))) {
        final name = f.name.split('/').last;
        all._add(name, length, () => read(0, length));
        try {
          final at = await f.lastModified();
          // 1970 is how a browser says that it does not know.
          if (at.millisecondsSinceEpoch > 0) all._changed[name] = at;
        } on Object {
          // Some browsers do not say.
        }
        continue;
      }
      final zip = await ZipReader.open(length, read);
      for (final e in zip.entries) {
        // What a Mac puts into a zip about its files, under their names.
        if (e.name.startsWith('__MACOSX/') || e.name.split('/').last.startsWith('._')) continue;
        // Takeout gives a big download in parts, and a part may be picked twice.
        final had = all._zipped[e.name];
        if (had != null && had.same(e)) continue;
        all
          .._add(e.name, e.size, e.read)
          .._zipped[e.name] = e;
      }
    }
    return all;
  }

  void _add(String path, int size, Future<Uint8List> Function() read) {
    if (sizes.containsKey(path)) {
      _twice.add(path);
      return;
    }
    sizes[path] = size;
    _read[path] = read;
  }

  Future<Uint8List> read(String path) => _read[path]!();

  /// Refuses two different files of one name among or beside [notes]; elsewhere, as with the pages about the download
  /// that Google puts in each part, they do not matter.
  void _onlyOnce(Iterable<String> notes) {
    if (_twice.isEmpty) return;
    final folders = {for (final p in notes) p.substring(0, p.lastIndexOf('/') + 1)};
    if (_twice.any((p) => folders.any(p.startsWith))) {
      throw const ZipProblem('Two of these files hold different things under one name. Bring them in one at a time.');
    }
  }

  /// What they hold, found out by looking inside. [onProgress] goes from 0 to 1.
  Future<Found> look({void Function(double part)? onProgress}) async {
    final export = [
      for (final p in sizes.keys)
        if (p.split('/').last == KeepFlowFile.name) p,
    ]..sort((a, b) => a.length.compareTo(b.length));
    if (export.isNotEmpty) {
      if (export.where((p) => p.split('/').length == export.first.split('/').length).length > 1) {
        throw const ZipProblem('Pick one KeepFlow export at a time.');
      }
      _onlyOnce(export.take(1));
      final json = await read(export.first);
      // Zipped again by a computer, everything is in one more folder.
      final folder = export.first.substring(0, export.first.length - KeepFlowFile.name.length);
      final beside = {
        for (final MapEntry(key: p, value: size) in sizes.entries)
          if (p.startsWith(folder)) p.substring(folder.length): size,
      };
      return FoundExport(await compute(_readExport, (json, beside)), folder);
    }

    final notes = <String, List<int>>{};
    final jsons = [
      for (final MapEntry(key: p, value: size) in sizes.entries)
        if (p.toLowerCase().endsWith('.json') && size < _mostText) p,
    ];
    for (final (i, p) in jsons.indexed) {
      final bytes = await read(p);
      final words = utf8.decode(bytes, allowMalformed: true);
      if (words.contains('"isTrashed"')) notes[p] = bytes;
      if (jsons.length == 1 && words.contains('"keepflow_backup"')) {
        throw const ZipProblem('This is a backup. Restore it on the Backup and restore page.');
      }
      if (i % 20 == 0) {
        onProgress?.call(i / jsons.length);
        // The screen is drawn in between.
        await Future<void>.delayed(Duration.zero);
      }
    }
    if (notes.isNotEmpty) {
      _twice.removeWhere((p) => p.endsWith('.txt') || p.endsWith('.html'));
      _onlyOnce(notes.keys);
      final others = {
        for (final MapEntry(key: p, value: size) in sizes.entries)
          if (!notes.containsKey(p)) p: size,
      };
      final read = await compute(_readTakeout, (notes, others));
      if (read.notes.isNotEmpty) return FoundTakeout(read);
    }

    final texts = <String, String>{
      for (final MapEntry(key: p, value: size) in sizes.entries)
        if ((isMarkdown(p) || isPlainText(p)) && size < _mostText) p: decodeText(await read(p)),
    };
    if (texts.isEmpty) {
      throw const ZipProblem(
        'No notes were found in this. Pick a Google Takeout zip with Keep in it, a KeepFlow export, or Markdown or '
        'text files.',
      );
    }
    _onlyOnce(texts.keys);
    return FoundTexts(await compute(_readTexts, (texts, sizes, _changed)));
  }
}

Incoming _readExport((Uint8List, Map<String, int>) from) => KeepFlowFile.read(decodeText(from.$1), from.$2);
Takeout _readTakeout((Map<String, List<int>>, Map<String, int>) from) => readTakeout(from.$1, from.$2);
Incoming _readTexts((Map<String, String>, Map<String, int>, Map<String, DateTime>) from) =>
    textsIn(from.$1, from.$2, from.$3);

sealed class Found {
  const Found();
}

class FoundTakeout extends Found {
  final Takeout notes;
  const FoundTakeout(this.notes);
}

class FoundTexts extends Found {
  final Incoming notes;
  const FoundTexts(this.notes);
}

class FoundExport extends Found {
  final Incoming notes;

  /// The folder of the zip that everything in it is in; empty at its top.
  final String folder;
  const FoundExport(this.notes, this.folder);
}
