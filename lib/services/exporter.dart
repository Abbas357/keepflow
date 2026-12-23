import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show debugPrint;

import '../data/models/models.dart';
import '../state/app_controller.dart';
import '../state/note_writers.dart';
import '../state/transfer/file_names.dart';
import '../state/transfer/keepflow_file.dart';
import '../state/transfer/zip.dart';
import 'files.dart';
import 'made_file.dart';

/// Notes chosen for an export, and what is known of it before it starts.
class ExportPlan {
  /// In the order they stand in their categories.
  final List<String> ids;

  /// Every sub-category that comes along, one with no notes too, and those above them.
  final List<Category> categories;
  final List<Account> tops;
  final int private;
  final int files;

  /// Files that are only in the cloud, which are fetched on the way, and their size.
  final int away;
  final int awayBytes;

  /// Files that are only on the device they were added on.
  final int missing;

  /// About how big the zip will be.
  final int bytes;

  const ExportPlan({
    required this.ids,
    required this.categories,
    required this.tops,
    required this.private,
    required this.files,
    required this.away,
    required this.awayBytes,
    required this.missing,
    required this.bytes,
  });

  bool get isEmpty => ids.isEmpty && categories.isEmpty;
}

/// A finished export.
class ExportResult {
  final MadeFile file;
  final int notes;

  /// Files that could not be had, by name and note.
  final int missing;

  const ExportResult(this.file, {required this.notes, required this.missing});
}

/// It was stopped, or everything here was wiped meanwhile: there is no file.
class ExportStopped {
  const ExportStopped();
}

class Exporter {
  final AppController app;
  final Files files;

  Exporter(this.app, this.files);

  /// [place] with everything under it, Home for everything, or the notes in [ids] alone. Archived notes are in it;
  /// the trash is not.
  Future<ExportPlan> plan({Place? place, List<String>? ids}) async {
    await app.writeOpenNotes();
    await files.open();
    final found = await app.notes.toExport(place: place, ids: ids);
    final tree = app.tree;
    final keep = <String>{};
    final tops = <String>{};
    void add(Place p) {
      for (final c in tree.path(p)) {
        if (c.place.categoryId case final id?) keep.add(id);
        tops.add(c.place.accountId!);
      }
    }

    if (place != null) {
      if (place.isHome) tops.addAll([for (final a in tree.tops) a.id]);
      if (!place.isHome) add(place);
      for (final c in tree.under(place)) {
        add(Place.sub(c.accountId, c.id));
      }
    }
    for (final n in found.places) {
      add(n);
    }
    var bytes = 0;
    var (away, awayBytes, missing, count) = (0, 0, 0, 0);
    for (final f in found.files) {
      count++;
      if (files.isHere(f.id)) {
        bytes += f.bytes;
      } else if (f.inCloud) {
        away++;
        awayBytes += f.bytes;
        bytes += f.bytes;
      } else {
        missing++;
      }
    }
    return ExportPlan(
      ids: found.ids,
      categories: [
        for (final c in tree.under(const Place.home()))
          if (keep.contains(c.id)) c,
      ],
      tops: [
        for (final a in tree.tops)
          if (tops.contains(a.id)) a,
      ],
      private: found.private,
      files: count,
      away: away,
      awayBytes: awayBytes,
      missing: missing,
      // Each note is there twice, once packed, with the facts about it.
      bytes: bytes + found.letters * 2 + found.ids.length * 900 + 400,
    );
  }

  /// Fetched for the export alone, a file goes back to where it was: a phone may have no room for all of them.
  Future<Uint8List?> _bytesOf(NoteFile f) async {
    final here = files.isHere(f.id);
    try {
      if (!here) await files.fetch(f, passing: true);
      return await files.read(f.id);
    } on Object {
      return null;
    } finally {
      if (!here && files.canLetGo(f)) await files.letGo(f, passing: true);
    }
  }

  static String fileName(String of, String ending, DateTime now) {
    String two(int n) => '$n'.padLeft(2, '0');
    return '${FileNames.safe(of, fallback: 'Notes')} ${now.year}-${two(now.month)}-${two(now.day)}.$ending';
  }

  /// Everything in [plan] as one zip: a Markdown file for each note, in folders that follow the categories, its
  /// pictures and files in a folder beside it, and `keepflow.json`.
  Future<Object> zip(
    ExportPlan plan, {
    required String name,
    required void Function(int done) onProgress,
    required bool Function() stopped,
  }) async {
    final out = await MadeFile.start(fileName(name, 'zip', DateTime.now()), 'application/zip');
    var whole = false;
    try {
      final zip = ZipWriter(out.write);
      final names = FileNames()..keep('', KeepFlowFile.name);
      final folders = <Place, String>{};
      for (final a in plan.tops) {
        folders[Place.top(a.id)] = names.folder('', a.name);
      }
      // Each comes after the one it sits in.
      for (final c in plan.categories) {
        final p = Place.sub(c.accountId, c.id);
        final up = folders[app.tree.parentOf(p)] ?? folders[Place.top(c.accountId)];
        if (up != null) folders[p] = names.folder(up, c.name);
      }
      for (final f in folders.values) {
        await zip.add(f, const []);
      }

      final all = <Uint8List>[utf8.encode(KeepFlowFile.start(DateTime.now(), plan.tops, plan.categories))];
      var notes = 0;
      var missing = 0;
      var failed = 0;
      for (final (i, id) in plan.ids.indexed) {
        if (stopped()) return const ExportStopped();
        final n = await app.notes.note(id);
        // Moved or deleted since: the folders are of what was asked for.
        final folder = n == null || n.deletedAt != null || n.trashedAt != null ? null : folders[n.place];
        if (folder == null) continue;
        final blocks = await app.notes.blocks(id);
        final its = await app.notes.files.ofNote(id);
        final reminders = await app.reminders.toExport(id);
        final stem = names.note(folder, n!.title.trim().isEmpty ? _firstWords(n, blocks) : n.title);
        final beside = '${FileNames.filesOf(stem)}/';
        final paths = <String, String>{};
        for (final b in blocks) {
          final f = its[b.id];
          if (f == null || !BlockKind.attached(b.kind)) continue;
          // Offline each one would take its time to say so.
          final bytes = failed >= 3 && !files.isHere(f.id) ? null : await _bytesOf(f);
          if (bytes == null) {
            missing++;
            // One that never reached the cloud says nothing of the connection.
            if (f.inCloud) failed++;
            continue;
          }
          failed = 0;
          final at = names.file('$folder$beside', f.name.isEmpty ? f.kind : f.name, mime: f.mime);
          await zip.add(at, [bytes], at: n.editedAt);
          paths[b.id] = at.substring(folder.length);
        }
        await zip.add(
          '$folder$stem.md',
          [utf8.encode(noteFacts(n) + noteToMarkdown(n.title, blocks, its, paths))],
          pack: true,
          at: n.editedAt,
        );
        all.add(
          utf8.encode(
            '${notes == 0 ? '' : ','}\n'
            '${KeepFlowFile.note(n, blocks, its, paths.map((k, v) => MapEntry(k, '$folder$v')), reminders)}',
          ),
        );
        notes++;
        onProgress(i + 1);
        if (i % 10 == 9) await Future<void>.delayed(Duration.zero);
      }
      all.add(utf8.encode(KeepFlowFile.end));
      await zip.add(KeepFlowFile.name, all);
      await zip.finish();
      if (stopped()) return const ExportStopped();
      whole = true;
      return ExportResult(out, notes: notes, missing: missing);
    } on Object catch (e) {
      debugPrint('KeepFlow: an export ended early (${e.runtimeType})');
      throw const FileProblem('The export could not be written. Is there room on this device?');
    } finally {
      await out.close();
      if (!whole) await MadeFile.clear();
    }
  }

  /// A note with no title goes by its first words, as its card does; a private one never.
  static String _firstWords(Note n, List<Block> blocks) => n.private
      ? 'Private note'
      : blocks.map((b) => b.text.trim()).firstWhere((t) => t.isNotEmpty, orElse: () => 'Untitled note');

  /// One note as a file by itself, from [bytes].
  static Future<ExportResult> single(Note n, List<Block> blocks, String ending, String mime, Uint8List bytes) async {
    final title = n.title.trim().isEmpty ? _firstWords(n, blocks) : n.title;
    final out = await MadeFile.start('${FileNames.safe(title)}.$ending', mime);
    await out.write(bytes);
    await out.close();
    return ExportResult(out, notes: 1, missing: 0);
  }
}
