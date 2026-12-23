import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart' show XFile;
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart' show ShareParams, SharePlus;

import '../../data/models/models.dart';
import '../../services/file_open_io.dart' if (dart.library.js_interop) '../../services/file_open_web.dart';
import '../../services/files.dart';
import '../../state/app_controller.dart';
import '../../state/file_rules.dart';
import '../widgets/common.dart';

/// Sending a file needs the device's share sheet; Linux has none.
bool get canSendFiles => kIsWeb || defaultTargetPlatform != TargetPlatform.linux;

/// Runs [work], and says in words what went wrong.
Future<bool> _trying(BuildContext context, String failed, Future<void> Function() work) async {
  try {
    await work();
    return true;
  } on FileProblem catch (p) {
    if (context.mounted) toast(context, p.message);
  } on Object catch (e) {
    debugPrint('KeepFlow: a file was not opened, saved or sent (${e.runtimeType})');
    if (context.mounted) toast(context, failed);
  }
  return false;
}

/// Brings it to this device if it is not here yet.
Future<bool> keepHere(BuildContext context, Files files, NoteFile f) =>
    _trying(context, 'It could not be fetched.', () => files.fetch(f));

/// In the device's own app for its type; the web downloads it.
Future<void> openFile(BuildContext context, Files files, NoteFile f) async {
  if (kIsWeb) return saveCopy(context, files, f);
  if (FileRules.canRun(f.name)) {
    final ok = await confirm(
      context,
      title: 'Open this program?',
      message: 'This file can run on your device. Open it only if you trust who added it.',
      confirmLabel: 'Open',
    );
    if (!ok || !context.mounted) return;
  }
  await _trying(context, 'It could not be opened.', () async {
    await files.fetch(f);
    final at = await files.address(f);
    if (at == null) throw const FileProblem('It is not on this device.');
    if (!await openOutside(at, f.mime)) {
      throw const FileProblem('No app on this device opens this type of file. Save a copy instead.');
    }
  });
}

Future<Uint8List> _bytes(Files files, NoteFile f) async {
  await files.fetch(f);
  return await files.read(f.id) ?? (throw const FileProblem('It is not on this device.'));
}

Future<void> saveCopy(BuildContext context, Files files, NoteFile f) async {
  Uri? saved;
  final lock = context.read<AppController>().lock;
  final done = await _trying(context, 'It could not be saved.', () async {
    final bytes = await _bytes(files, f);
    saved = await lock.errand(
      () => FilePicker.saveFile(
        fileName: kIsWeb ? FileRules.withEnding(FileRules.safeName(f.name), f.mime) : FileRules.safeName(f.name),
        bytes: bytes,
        mimeType: f.mime.isEmpty ? 'application/octet-stream' : f.mime,
      ),
    );
  });
  if (done && saved != null && context.mounted) toast(context, 'Saved');
}

Future<void> sendFile(BuildContext context, Files files, NoteFile f) async {
  final lock = context.read<AppController>().lock;
  final box = context.findRenderObject();
  final from = box is RenderBox && box.hasSize ? box.localToGlobal(Offset.zero) & box.size : null;
  await _trying(context, 'It could not be sent.', () async {
    final name = FileRules.safeName(f.name);
    final XFile file;
    if (kIsWeb) {
      file = XFile.fromData(await _bytes(files, f), name: name, mimeType: f.mime);
    } else {
      await files.fetch(f);
      final at = await files.address(f);
      if (at == null) throw const FileProblem('It is not on this device.');
      file = XFile(at.toFilePath(), mimeType: f.mime);
    }
    await lock.errand(
      () => SharePlus.instance.share(ShareParams(files: [file], fileNameOverrides: [name], sharePositionOrigin: from)),
    );
  });
}

String nameOf(NoteFile f) => f.name.isEmpty
    ? switch (f.kind) {
        BlockKind.image => 'Picture',
        BlockKind.video => 'Video',
        _ => 'File',
      }
    : f.name;

IconData fileIcon(NoteFile f) => switch (f.kind) {
  BlockKind.image => Icons.image_outlined,
  BlockKind.video => Icons.movie_outlined,
  _ => switch (FileRules.lookOf(f.name, f.mime)) {
    FileLook.document => Icons.description_outlined,
    FileLook.sheet => Icons.table_chart_outlined,
    FileLook.slides => Icons.co_present_outlined,
    FileLook.pdf => Icons.picture_as_pdf_outlined,
    FileLook.archive => Icons.folder_zip_outlined,
    FileLook.sound => Icons.audiotrack_outlined,
    FileLook.other => Icons.insert_drive_file_outlined,
  },
};
