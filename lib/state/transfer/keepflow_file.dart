import 'dart:convert';

import '../../data/models/models.dart';
import '../file_rules.dart';
import '../marked_text.dart';
import '../note_doc.dart';
import 'incoming.dart';
import 'zip.dart';

/// `keepflow.json` in an export: every note, category and reminder exactly, for reading back into KeepFlow.
abstract final class KeepFlowFile {
  static const name = 'keepflow.json';
  static const _format = 'keepflow_export';
  static const _version = 1;

  static String start(DateTime madeAt, List<Account> tops, List<Category> categories) {
    final body = jsonEncode({
      'format': _format,
      'version': _version,
      'made_at': toIso(madeAt),
      'tops': [
        for (final a in tops) {'id': a.id, 'name': a.name, 'icon': a.icon, 'color': a.color},
      ],
      'categories': [
        for (final c in categories)
          {'id': c.id, 'top': c.accountId, 'parent': c.parentId, 'name': c.name, 'icon': c.icon, 'color': c.color},
      ],
    });
    return '${body.substring(0, body.length - 1)},\n"notes":[';
  }

  static const end = '\n]}\n';

  /// [paths]: where each file is in the zip, by its block. One that could not be had is left out of it.
  static String note(
    Note n,
    List<Block> blocks,
    Map<String, NoteFile> files,
    Map<String, String> paths,
    List<Map<String, Object?>> reminders,
  ) => jsonEncode({
    'id': n.id,
    'top': n.accountId,
    'category': n.categoryId,
    'title': n.title,
    'color': n.color,
    'pinned': n.pinned,
    'checked_mode': n.checkedMode,
    'private': n.private,
    if (n.template) 'template': true,
    'created_at': toIso(n.createdAt),
    'edited_at': toIso(n.editedAt),
    'archived_at': n.archivedAt == null ? null : toIso(n.archivedAt!),
    'lines': [
      for (final b in blocks)
        {
          'id': b.id,
          'kind': b.kind,
          'text': b.text,
          'marks': ?MarkedText.stateless(b.marks),
          if (b.checked) 'checked': true,
          if (b.indent > 0) 'indent': b.indent,
          if (files[b.id] case final f? when paths.containsKey(b.id))
            'file': {
              'at': paths[b.id],
              'kind': f.kind,
              'name': f.name,
              'mime': f.mime,
              'width': f.width,
              'height': f.height,
              'duration_ms': f.durationMs,
            },
        },
    ],
    if (reminders.isNotEmpty) 'reminders': reminders,
  });

  static const reminderColumns = ['at', 'repeat', 'until', 'clock', 'zone', 'done_at'];

  /// Everything in an export. [sizes] are the files in its zip. Throws [ZipProblem].
  static Incoming read(String json, Map<String, int> sizes) {
    try {
      return _read((jsonDecode(json) as Map).cast<String, Object?>(), sizes);
    } on ZipProblem {
      rethrow;
    } on Object {
      throw ZipProblem.damaged;
    }
  }

  static List<Map<String, Object?>> _rows(Object? list) => [
    for (final r in list as List? ?? const []) (r as Map).cast<String, Object?>(),
  ];

  static DateTime? _date(Object? iso) => iso is String ? DateTime.tryParse(iso)?.toUtc() : null;

  static String? _iso(Object? iso) => switch (_date(iso)) {
    final at? => toIso(at),
    null => null,
  };

  static Incoming _read(Map<String, Object?> all, Map<String, int> sizes) {
    if (all['format'] != _format) throw const ZipProblem('This is not a KeepFlow export.');
    if ((all['version']! as int) > _version) {
      throw const ZipProblem('This export was made by a newer KeepFlow. Update this one first.');
    }
    final tops = [
      for (final r in _rows(all['tops']))
        IncomingTop(
          key: r['id']! as String,
          name: r['name']! as String,
          icon: r['icon'] as String?,
          color: r['color'] as String?,
        ),
    ];
    final known = {for (final t in tops) t.key};
    final waiting = {
      for (final r in _rows(all['categories']))
        if (known.contains(r['top'])) r['id']! as String: r,
    };
    final categories = <IncomingCategory>[];
    final placed = <String>{};
    void place(String id, Set<String> above) {
      final r = waiting[id];
      if (r == null || placed.contains(id) || !above.add(id)) return;
      final parent = r['parent'] as String?;
      if (parent != null) place(parent, above);
      if (!placed.add(id)) return;
      categories.add(
        IncomingCategory(
          key: id,
          top: r['top']! as String,
          parent: placed.contains(parent) ? parent : null,
          name: r['name']! as String,
          icon: r['icon'] as String?,
          color: r['color'] as String?,
        ),
      );
    }

    for (final id in waiting.keys) {
      place(id, {});
    }

    var lost = 0;
    IncomingLine? line(Map<String, Object?> r) {
      final kind = r['kind'] as String? ?? BlockKind.text;
      final text = r['text'] as String? ?? '';
      final f = (r['file'] as Map?)?.cast<String, Object?>();
      final size = sizes[f?['at']];
      if (BlockKind.attached(kind) && (f == null || size == null || size > FileRules.maxBytes)) {
        lost++;
        return text.isEmpty ? null : IncomingLine(text, marks: r['marks'] as String?);
      }
      return IncomingLine(
        text,
        kind: kind,
        marks: r['marks'] as String?,
        checked: r['checked'] == true,
        indent: ((r['indent'] as num?)?.toInt() ?? 0).clamp(0, BlockKind.maxIndent),
        key: r['id'] as String? ?? '',
        file: !BlockKind.attached(kind)
            ? null
            : IncomingFile(
                at: f!['at']! as String,
                kind: kind,
                name: f['name'] as String? ?? '',
                mime: f['mime'] as String? ?? '',
                bytes: size!,
                width: (f['width'] as num?)?.toInt(),
                height: (f['height'] as num?)?.toInt(),
                durationMs: (f['duration_ms'] as num?)?.toInt(),
              ),
      );
    }

    final notes = [
      for (final n in _rows(all['notes']))
        if (known.contains(n['top']))
          ..._whole(
            IncomingNote(
              key: n['id']! as String,
              top: n['top']! as String,
              category: placed.contains(n['category']) ? n['category']! as String : null,
              title: n['title'] as String? ?? '',
              color: n['color'] as String?,
              pinned: n['pinned'] == true,
              checkedMode: CheckedMode.known(n['checked_mode'] as String?),
              private: n['private'] == true,
              template: n['template'] == true,
              createdAt: _date(n['created_at']),
              editedAt: _date(n['edited_at']),
              archivedAt: _date(n['archived_at']),
              lines: _rows(n['lines']).map(line).nonNulls.toList(),
              reminders: [
                for (final r in _rows(n['reminders']))
                  if (_iso(r['at']) case final at?)
                    {
                      for (final c in reminderColumns) c: r[c] as String?,
                      'at': at,
                      'done_at': _iso(r['done_at']),
                      'line': r['line'] as String?,
                      'everyone': r['everyone'] == true,
                    },
              ],
            ),
          ),
    ];
    return Incoming(tops: tops, categories: categories, notes: notes, skipped: {if (lost > 0) lostFiles: lost});
  }

  /// Two devices together may have written more lines than a note may have: the rest goes on in another note.
  static List<IncomingNote> _whole(IncomingNote n) => n.lines.length > NoteDoc.maxBlocks ? n.fitted() : [n];

  static const lostFiles = 'pictures and files that are not in this export';
}
