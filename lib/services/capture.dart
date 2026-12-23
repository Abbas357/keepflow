import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart' show XFile;

import '../data/models/models.dart';
import '../data/repositories/app_repository.dart';
import '../state/app_controller.dart';
import '../state/note_doc.dart';
import '../state/shared_words.dart';
import 'files.dart';

/// What another app shared into KeepFlow.
class Shared {
  final String subject;
  final String text;

  /// A web page's own address, where the browser gives it apart from the text.
  final String address;
  final List<XFile> files;

  /// Files that could not be read, or are too big.
  final int lost;

  const Shared({this.subject = '', this.text = '', this.address = '', this.files = const [], this.lost = 0});

  SharedWords get words => sharedWords(text, subject: subject, address: address);
}

/// One more was shared while the sheet of the last one is still open: it takes its place.
final sharedAgain = ValueNotifier(0);

/// Writes what was shared on this device: a new note in [to], or the end of note [noteId]. Gives the note's id and how
/// many of the files are not in it. Throws [LimitProblem] or [FileProblem] with nothing written.
Future<(String, int)> saveShared(AppController app, Files files, Shared shared, {Place? to, String? noteId}) async {
  final words = shared.words;
  final note = noteId == null ? null : await app.notes.note(noteId);
  final gone = note == null || note.deletedAt != null || note.trashedAt != null || !app.canWriteNotes(note.place);
  if (noteId != null && gone) throw const FileProblem('This note cannot be changed any more. Choose another.');
  final id = note?.id ?? AppRepository.newId();
  final account = note?.accountId ?? to!.accountId!;

  final kept = <(String block, NoteFile file)>[];
  var lost = shared.lost;
  FileProblem? why;
  for (final f in shared.files) {
    try {
      final ready = await Files.prepare(f);
      final block = AppRepository.newId();
      kept.add((block, await files.keep(ready, accountId: account, noteId: id, blockId: block)));
    } on FileProblem catch (p) {
      why = p;
      lost++;
    }
  }
  final lines = note == null || words.title.isEmpty ? words.lines : [words.title, ...words.lines];
  if (lines.isEmpty && kept.isEmpty && words.title.isEmpty) {
    throw why ?? const FileProblem('There is nothing in this that a note can hold.');
  }

  void write(NoteDoc doc) {
    if (note == null) doc.setTitle(words.title);
    final last = doc.blocks.last;
    var rest = lines;
    // An empty last line is the place to go on in.
    if (lines.isNotEmpty && !last.isAttached && last.text.isEmpty) {
      doc
        ..setKind(doc.blocks.length - 1, BlockKind.text)
        ..setText(doc.blocks.length - 1, lines.first);
      rest = lines.sublist(1);
    }
    for (final l in rest) {
      doc.insert(doc.blocks.length, text: l);
    }
    for (final (block, file) in kept) {
      final end = doc.blocks.length - 1;
      doc.insertAttached(end, doc.blocks[end].text.isEmpty ? 0 : NoteDoc.below, id: block, kind: file.kind);
    }
  }

  try {
    if (note != null) {
      await app.writeOpenNotes();
      await app.changeNote(id, write);
    } else {
      final doc = NoteDoc.fresh(id: id, accountId: account, categoryId: to!.categoryId, newId: AppRepository.newId);
      write(doc);
      await app.saveDoc(doc.takeSave()!, sitting: true);
    }
  } on Object {
    for (final (_, file) in kept) {
      await app.notes.files.remove(file.id);
    }
    rethrow;
  }
  return (id, lost);
}
