import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../../core/theme/app_theme.dart' show TileColors;
import '../file_rules.dart';
import 'incoming.dart';
import 'markdown_reader.dart';

/// The words of a text file, however it was saved.
String decodeText(List<int> bytes) {
  if (bytes.length >= 2 && (bytes[0] == 0xff && bytes[1] == 0xfe || bytes[0] == 0xfe && bytes[1] == 0xff)) {
    final little = bytes[0] == 0xff;
    return String.fromCharCodes([
      for (var i = 2; i + 1 < bytes.length; i += 2)
        little ? bytes[i] | bytes[i + 1] << 8 : bytes[i] << 8 | bytes[i + 1],
    ]);
  }
  try {
    return utf8.decode(bytes).replaceFirst('\ufeff', '');
  } on FormatException {
    return latin1.decode(bytes);
  }
}

bool isMarkdown(String path) => const {'md', 'markdown', 'mdown', 'mkd'}.contains(FileRules.extension(path));
bool isPlainText(String path) => const {'txt', 'text'}.contains(FileRules.extension(path));

/// Markdown and plain text files, one note each. [sizes] are the other files that came along, which a Markdown file
/// may show or link to, and [changed] when each file was last changed, where that is known.
Incoming textsIn(Map<String, String> texts, Map<String, int> sizes, Map<String, DateTime> changed) {
  final notes = <IncomingNote>[];
  var empty = 0;
  for (final MapEntry(key: path, value: text) in texts.entries) {
    final name = path.split('/').last;
    final stem = name.substring(0, name.length - FileRules.extension(name).length - 1);
    // Its name and its words are all there is to know it by.
    final key = 'text ${sha256.convert(utf8.encode('$name\n$text'))}';
    if (isMarkdown(path)) {
      final read = readMarkdown(text, fileAt: (to) => _beside(path, to, sizes));
      if (read.lines.isEmpty && (read.title ?? '').trim().isEmpty) {
        empty++;
        continue;
      }
      DateTime? date(String fact) => DateTime.tryParse(read.facts[fact] ?? '')?.toUtc();
      final made = date('made') ?? changed[path];
      final color = read.facts['colour'];
      notes.addAll(
        IncomingNote(
          key: key,
          title: read.title ?? stem,
          color: color != null && TileColors.names.contains(color) ? color : null,
          pinned: read.facts['pinned'] == 'yes',
          private: read.facts['private'] == 'yes',
          template: read.facts['template'] == 'yes',
          archivedAt: date('archived'),
          createdAt: made,
          editedAt: date('edited') ?? made,
          lines: read.lines,
        ).fitted(),
      );
      continue;
    }
    if (text.trim().isEmpty) {
      empty++;
      continue;
    }
    final lines = text.replaceAll('\r\n', '\n').replaceAll('\r', '\n').trimRight().split('\n');
    notes.addAll(
      IncomingNote(
        key: key,
        title: stem,
        createdAt: changed[path],
        editedAt: changed[path],
        lines: [for (final l in lines) IncomingLine(l)],
      ).fitted(),
    );
  }
  return Incoming(notes: notes, skipped: {if (empty > 0) 'with nothing in them': empty});
}

/// The file that [to], written in the file at [path], points to: beside it, or by name alone among files picked
/// one by one, which have no folders.
IncomingFile? _beside(String path, String to, Map<String, int> sizes) {
  if (to.contains('://')) return null;
  final parts = path.split('/')..removeLast();
  for (final p in to.split('/')) {
    if (p == '..') {
      if (parts.isEmpty) return null;
      parts.removeLast();
    } else if (p.isNotEmpty && p != '.') {
      parts.add(p);
    }
  }
  final at = parts.join('/');
  final name = to.split('/').last;
  final found = sizes.containsKey(at)
      ? at
      : sizes.containsKey(name)
      ? name
      : null;
  if (found == null || sizes[found]! > FileRules.maxBytes) return null;
  final mime = FileRules.mimeOf(found);
  return IncomingFile(at: found, kind: FileRules.kindOf(mime), name: name, mime: mime, bytes: sizes[found]!);
}
