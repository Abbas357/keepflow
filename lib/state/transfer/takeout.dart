import 'dart:convert';

import '../../data/models/models.dart';
import '../file_rules.dart';
import '../marked_text.dart';
import '../note_order.dart';
import 'incoming.dart';

/// A note as Google Takeout writes it, a file of its own beside its pictures.
class TakeoutNote {
  final String key;
  final String title;
  final List<IncomingLine> lines;
  final String? color;
  final bool pinned;
  final bool archived;
  final bool trashed;
  final DateTime? createdAt;
  final DateTime? editedAt;
  final List<String> labels;

  const TakeoutNote({
    required this.key,
    required this.title,
    required this.lines,
    required this.color,
    required this.pinned,
    required this.archived,
    required this.trashed,
    required this.createdAt,
    required this.editedAt,
    required this.labels,
  });

  bool get isEmpty => title.trim().isEmpty && lines.every((l) => l.file == null && l.text.trim().isEmpty);
}

/// The notes of a Takeout file, and what in it could not be read.
class Takeout {
  final List<TakeoutNote> notes;

  /// Note files that are damaged.
  final int unreadable;

  /// Pictures and files a note names that are not in the file, and those too big to keep.
  final int missing;
  final int tooBig;

  const Takeout(this.notes, {this.unreadable = 0, this.missing = 0, this.tooBig = 0});
}

const _colours = {
  'RED': 'berry',
  'ORANGE': 'ember',
  'YELLOW': 'amber',
  'GREEN': 'fern',
  'TEAL': 'lagoon',
  'BLUE': 'harbor',
  'CERULEAN': 'iris',
  'PURPLE': 'plum',
  'PINK': 'berry',
  'BROWN': 'olive',
  'GRAY': 'pebble',
};

/// Whether [json], a file of the zip, is a note: the folder it is in has a name in the person's own language.
bool _isNote(Object? json) =>
    json is Map &&
    json['isTrashed'] is bool &&
    (json.containsKey('userEditedTimestampUsec') || json.containsKey('createdTimestampUsec'));

/// Reads the notes of a Takeout file. [notes] holds its `.json` files by path, and [sizes] every other file in it.
Takeout readTakeout(Map<String, List<int>> notes, Map<String, int> sizes) {
  final out = <TakeoutNote>[];
  final times = <String, int>{};
  var unreadable = 0;
  var missing = 0;
  var tooBig = 0;
  for (final path in notes.keys.toList()..sort()) {
    final Object? json;
    try {
      json = jsonDecode(utf8.decode(notes[path]!));
    } on FormatException {
      unreadable++;
      continue;
    }
    if (!_isNote(json)) continue;
    final n = (json! as Map).cast<String, Object?>();
    final folder = path.substring(0, path.lastIndexOf('/') + 1);

    final files = <IncomingLine>[];
    for (final a in _maps(n['attachments'])) {
      final named = '${a['filePath'] ?? ''}';
      final at = _find(folder, named, sizes);
      if (at == null) {
        missing++;
        continue;
      }
      if (sizes[at]! > FileRules.maxBytes) {
        tooBig++;
        continue;
      }
      final mime = FileRules.mimeOf(at, a['mimetype'] is String ? a['mimetype']! as String : null);
      final kind = FileRules.kindOf(mime);
      final name = at.substring(folder.length);
      files.add(
        IncomingLine(
          '',
          kind: kind,
          file: IncomingFile(at: at, kind: kind, name: name, mime: mime, bytes: sizes[at]!),
        ),
      );
    }
    // As they stood on the note: pictures at the top, a recording after the words.
    final top = [
      for (final f in files)
        if (f.kind == BlockKind.image) f,
    ];
    final foot = [
      for (final f in files)
        if (f.kind != BlockKind.image) f,
    ];

    final words = <IncomingLine>[];
    final text = n['textContent'];
    if (text is String && text.isNotEmpty) {
      words.addAll([for (final l in _lines(text)) IncomingLine(l)]);
    }
    for (final item in _maps(n['listContent'])) {
      final lines = _lines('${item['text'] ?? ''}');
      words
        ..add(IncomingLine(lines.first, kind: BlockKind.check, checked: item['isChecked'] == true))
        ..addAll([for (final l in lines.skip(1)) IncomingLine(l)]);
    }
    final said = words.map((l) => l.text).join('\n');
    for (final a in _maps(n['annotations'])) {
      final url = a['url'];
      if (url is! String || url.isEmpty || said.contains(url) || openableLink(url) == null) continue;
      final name = '${a['title'] ?? ''}'.replaceAll(RegExp(r'\s+'), ' ').trim();
      words.add(
        IncomingLine.marked(name.isEmpty ? MarkedText(url) : MarkedText(name).add(MarkKind.link, 0, 1 << 30, url)),
      );
    }

    final created = _time(n['createdTimestampUsec']);
    final edited = _time(n['userEditedTimestampUsec']);
    // The moment it was made is the one thing about a note that never changes. Two made at once go by their files.
    final made = '${n['createdTimestampUsec'] ?? ''}';
    final base = created == null ? 'file $path' : 'made $made';
    final nth = times[base] = (times[base] ?? 0) + 1;
    out.add(
      TakeoutNote(
        key: nth == 1 ? base : '$base $nth',
        title: '${n['title'] ?? ''}'.replaceAll(RegExp(r'\s*\n\s*'), ' ').trim(),
        lines: [...top, ...words, ...foot],
        color: _colours[n['color']],
        pinned: n['isPinned'] == true,
        archived: n['isArchived'] == true,
        trashed: n['isTrashed'] == true,
        createdAt: created ?? edited,
        editedAt: edited ?? created,
        labels: _names(n['labels']),
      ),
    );
  }
  return Takeout(out, unreadable: unreadable, missing: missing, tooBig: tooBig);
}

Iterable<Map<Object?, Object?>> _maps(Object? list) =>
    list is List ? list.whereType<Map<Object?, Object?>>() : const [];

List<String> _lines(String text) {
  final lines = text.replaceAll('\r\n', '\n').replaceAll('\r', '\n').split('\n');
  while (lines.length > 1 && lines.last.trim().isEmpty) {
    lines.removeLast();
  }
  return lines;
}

/// In the app's order of names, each once whatever its capitals.
List<String> _names(Object? labels) {
  final seen = <String>{};
  return [
    for (final l in _maps(labels))
      if ('${l['name'] ?? ''}'.trim() case final name when name.isNotEmpty && seen.add(name.toLowerCase())) name,
  ]..sort((a, b) => compareNatural(a, b, a, b));
}

DateTime? _time(Object? usec) {
  final n = usec is num ? usec : num.tryParse('$usec');
  if (n == null || n <= 0 || n > 253402300799000000) return null;
  return DateTime.fromMillisecondsSinceEpoch(n ~/ 1000, isUtc: true);
}

/// The attachment [name]: Takeout often names a picture `.jpeg` in the note and `.jpg` in the zip.
String? _find(String folder, String name, Map<String, int> sizes) {
  if (name.isEmpty) return null;
  if (sizes.containsKey('$folder$name')) return '$folder$name';
  final dot = name.lastIndexOf('.');
  final stem = dot > 0 ? name.substring(0, dot) : name;
  for (final ext in const ['jpg', 'jpeg', 'png', 'gif', 'webp', '3gp', 'amr', 'm4a', 'aac', 'mp3']) {
    if (sizes.containsKey('$folder$stem.$ext')) return '$folder$stem.$ext';
  }
  return null;
}

/// [t] as notes and sub-categories to add. With [subs] a label is a sub-category: a note goes into the first of its
/// labels by name, and the others are its last line. Without, all of them are.
Incoming takeoutIn(Takeout t, {bool subs = true, bool trash = false}) {
  final categories = <String, IncomingCategory>{};
  final notes = <IncomingNote>[];
  var trashed = 0;
  var empty = 0;
  var several = 0;
  for (final n in t.notes) {
    if (n.trashed && !trash) {
      trashed++;
      continue;
    }
    if (n.isEmpty) {
      empty++;
      continue;
    }
    if (n.labels.length > 1) several++;
    final own = subs ? n.labels.firstOrNull : null;
    if (own != null) {
      final key = labelKey(own);
      categories[key] ??= IncomingCategory(key: key, name: own);
    }
    final more = n.labels.skip(own == null ? 0 : 1).join(', ');
    notes.addAll(
      IncomingNote(
        key: n.key,
        title: n.title,
        color: n.color,
        pinned: n.pinned,
        createdAt: n.createdAt,
        editedAt: n.editedAt,
        archivedAt: n.archived ? n.editedAt : null,
        trashed: n.trashed,
        lines: [...n.lines, if (more.isNotEmpty) IncomingLine('${own == null ? 'Labelled' : 'Also labelled'}: $more')],
        category: own == null ? null : labelKey(own),
      ).fitted(),
    );
  }
  // The last edited first, as they stand in a new place.
  notes.sort((a, b) {
    final by = (b.editedAt ?? DateTime(0)).compareTo(a.editedAt ?? DateTime(0));
    return by != 0 ? by : a.key.compareTo(b.key);
  });
  return Incoming(
    categories: categories.values.toList()..sort((a, b) => compareNatural(a.name, b.name, a.key, b.key)),
    notes: notes,
    severalLabels: several,
    skipped: {
      if (trashed > 0) 'in the trash there': trashed,
      if (empty > 0) 'with nothing in them': empty,
      if (t.unreadable > 0) 'that could not be read': t.unreadable,
    },
  );
}

String labelKey(String label) => 'label ${label.trim().toLowerCase()}';
