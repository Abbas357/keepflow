import 'dart:convert';

import '../data/models/models.dart';
import 'marked_text.dart';

/// "[Picture: the harbour]": what stands in copied text for what words cannot carry.
String _attached(Block b, Map<String, NoteFile> files) {
  final what = switch (b.kind) {
    BlockKind.image => 'Picture',
    BlockKind.video => 'Video',
    _ => 'File',
  };
  final name = files[b.id]?.name.trim() ?? '';
  final caption = b.text.trim();
  final says = b.kind == BlockKind.image ? caption : [name, caption].where((s) => s.isNotEmpty).join(', ');
  return says.isEmpty ? '[$what]' : '[$what: $says]';
}

/// A note as Markdown: the title as the top heading, headings a level under it, each line of text a paragraph,
/// lists nested by depth (items as task lists), and the marks inside lines. [blocks] are in the note's order, and
/// [files] are its pictures, videos and files by block. With [paths], where each of those is beside the note, it is
/// for a file: it links to them and keeps empty lines, so `readMarkdown` gives the same note back.
String noteToMarkdown(
  String title,
  List<Block> blocks, [
  Map<String, NoteFile> files = const {},
  Map<String, String>? paths,
]) {
  final whole = paths != null;
  final parts = <String>[];
  if (title.trim().isNotEmpty) parts.add('# ${_heading(_inline(MarkedText(title.trim()), whole: whole))}');
  final numbers = BlockKind.numbers([for (final b in blocks) (b.kind, b.indent)]);
  var list = <String>[];
  // The column where the words of the last line at each depth start: a line one level in starts there.
  final columns = <int>[];
  void endList() {
    if (list.isNotEmpty) parts.add(list.join('\n'));
    list = [];
    columns.clear();
  }

  for (final (k, b) in blocks.indexed) {
    final inline = _inline(MarkedText.parse(b.text, b.marks), whole: whole);
    final words = whole ? _keepEdges(inline) : inline.trim();
    if (BlockKind.listed(b.kind)) {
      final depth = b.indent.clamp(0, columns.length);
      final at = depth == 0 ? 0 : columns[depth - 1];
      final marker = switch (b.kind) {
        BlockKind.check => b.checked ? '- [x] ' : '- [ ] ',
        BlockKind.number => '${numbers[k]}. ',
        _ => '- ',
      };
      columns
        ..length = depth
        ..add(at + (b.kind == BlockKind.number ? marker.length : 2));
      list.add('${' ' * at}$marker${_guardStart(words)}'.trimRight());
      continue;
    }
    endList();
    if (BlockKind.attached(b.kind)) {
      final path = paths?[b.id];
      parts.add(path == null ? _escape(_attached(b, files)) : _linked(b, files[b.id], path));
      continue;
    }
    if (words.isEmpty && !whole) continue;
    parts.add(switch (b.kind) {
      BlockKind.h1 => '## ${_heading(words)}'.trimRight(),
      BlockKind.h2 => '### ${_heading(words)}'.trimRight(),
      _ when words.isEmpty => '<br>',
      _ => _guardStart(words),
    });
  }
  endList();
  return parts.isEmpty ? '' : '${parts.join('\n\n')}\n';
}

/// A picture as Markdown shows it, its caption in its place; a video or a file as a link with its name, its caption
/// as the link's title.
String _linked(Block b, NoteFile? f, String path) {
  final at = path.split('/').map((p) => p.replaceAllMapped(RegExp('[% #?()<>]'), (m) => Uri.encodeComponent(m[0]!)))
      .map((p) => p.replaceAll('(', '%28').replaceAll(')', '%29'))
      .join('/');
  if (b.kind == BlockKind.image) return '![${_escape(b.text)}]($at)';
  final name = f?.name.trim() ?? '';
  final caption = b.text.replaceAllMapped(RegExp(r'[\\"]'), (m) => '\\${m[0]}');
  return '[${_escape(name.isEmpty ? path.split('/').last : name)}]($at${caption.isEmpty ? '' : ' "$caption"'})';
}

/// Spaces at the ends of a line, which Markdown would drop, written so that they stay.
String _keepEdges(String s) {
  final words = s.trim();
  if (words.length == s.length) return s;
  String spaces(String x) => [for (final c in x.runes) '&#$c;'].join();
  if (words.isEmpty) return spaces(s);
  final at = s.indexOf(words);
  return '${spaces(s.substring(0, at))}$words${spaces(s.substring(at + words.length))}';
}

/// What a note is, ahead of its words in a file of its own: the lines between two "---", as other programs that
/// read Markdown have them.
String noteFacts(Note n) => [
  '---',
  'title: ${jsonEncode(n.title)}',
  if (n.color != null) 'colour: ${n.color}',
  'pinned: ${n.pinned ? 'yes' : 'no'}',
  if (n.archivedAt != null) 'archived: ${toIso(n.archivedAt!)}',
  if (n.private) 'private: yes',
  if (n.template) 'template: yes',
  'made: ${toIso(n.createdAt)}',
  'edited: ${toIso(n.editedAt)}',
  '---',
  '',
].join('\n');

/// A note as plain text: the title, a blank line, then a line for each block. Items show `[ ]` or `[x]`, bullets
/// `•` and numbered lines their number, two spaces in for each level; a link on words is followed by its address.
String noteToPlainText(String title, List<Block> blocks, [Map<String, NoteFile> files = const {}]) {
  final numbers = BlockKind.numbers([for (final b in blocks) (b.kind, b.indent)]);
  final lines = <String>[];
  for (final (k, b) in blocks.indexed) {
    final words = _plain(MarkedText.parse(b.text, b.marks));
    final pad = '  ' * (BlockKind.listed(b.kind) ? b.indent.clamp(0, BlockKind.maxIndent) : 0);
    lines.add(switch (b.kind) {
      BlockKind.check => '$pad[${b.checked ? 'x' : ' '}] $words',
      BlockKind.bullet => '$pad• $words',
      BlockKind.number => '$pad${numbers[k]}. $words',
      final kind when BlockKind.attached(kind) => _attached(b, files),
      _ => words,
    });
  }
  final body = lines.join('\n').trimRight();
  final head = title.trim();
  if (head.isEmpty) return body;
  return body.isEmpty ? head : '$head\n\n$body';
}

String _plain(MarkedText m) {
  var out = m.text;
  for (final l in m.marks.reversed) {
    if (l.kind != MarkKind.link || l.url == null) continue;
    final words = m.text.substring(m.utf16(l.start), m.utf16(l.end));
    final shown = l.url!.startsWith('mailto:') ? l.url!.substring(7) : l.url!;
    if (words.trim() == shown) continue;
    final at = m.utf16(l.end);
    out = '${out.substring(0, at)} (${l.url})${out.substring(at)}';
  }
  return out;
}

const _known = {MarkKind.link, MarkKind.bold, MarkKind.italic, MarkKind.strike, MarkKind.underline};

/// Openers and closers, in the order they nest when they start together.
const _open = {
  MarkKind.link: '[',
  MarkKind.bold: '**',
  MarkKind.italic: '*',
  MarkKind.strike: '~~',
  MarkKind.underline: '<u>',
};
const _close = {MarkKind.bold: '**', MarkKind.italic: '*', MarkKind.strike: '~~', MarkKind.underline: '</u>'};

class _Span {
  final String kind;
  final int start;
  final int end;
  final String? url;
  final bool whole;

  const _Span(this.kind, this.start, this.end, this.url, this.whole);

  String get opener => _open[kind]!;
  String get closer => kind == MarkKind.link ? '](${(whole ? _sameUrl : _url)(url ?? '')})' : _close[kind]!;
}

enum _T { open, close, text }

String _url(String url) =>
    url.replaceAll(' ', '%20').replaceAll('(', '%28').replaceAll(')', '%29').replaceAll('<', '%3C').replaceAll('>', '%3E');

/// The address letter for letter: between "<" and ">" where it holds what would end it.
String _sameUrl(String url) => url.contains(RegExp(r'[\s()<>\\]'))
    ? '<${url.replaceAllMapped(RegExp(r'[<>\\]'), (m) => '\\${m[0]}')}>'
    : url;

bool _space(String c) => c == ' ' || c == '\t' || c == '\u00a0';

/// A line's words with its marks as Markdown. A mark's spaces at its edges go outside it, as Markdown needs; an
/// address written in the words stays as it is, so it is still a link.
String _inline(MarkedText m, {bool whole = false}) {
  final text = m.text;
  if (text.isEmpty) return '';
  final spans = <_Span>[];
  for (final mk in m.marks) {
    if (!_known.contains(mk.kind) || (mk.kind == MarkKind.link && mk.url == null)) continue;
    var s = m.utf16(mk.start);
    var e = m.utf16(mk.end);
    if (mk.kind != MarkKind.link) {
      while (s < e && _space(text[s])) {
        s++;
      }
      while (e > s && _space(text[e - 1])) {
        e--;
      }
    }
    if (s < e) spans.add(_Span(mk.kind, s, e, mk.url, whole));
  }
  final links = [for (final s in spans) if (s.kind == MarkKind.link) s];
  final written = [
    for (final w in findLinks(text))
      if (!links.any((l) => l.start < w.end && w.start < l.end) && (!whole || _readsBack(text, w, spans))) w,
  ];
  final cuts = <int>{0, text.length, for (final s in spans) ...[s.start, s.end], for (final w in written) ...[w.start, w.end]}
      .toList()
    ..sort();

  final tokens = <(_T, String)>[];
  final open = <_Span>[];
  for (var c = 0; c < cuts.length - 1; c++) {
    final a = cuts[c];
    final b = cuts[c + 1];
    final first = open.indexWhere((s) => s.end <= a);
    if (first >= 0) {
      final again = <_Span>[];
      for (var k = open.length - 1; k >= first; k--) {
        final s = open.removeAt(k);
        tokens.add((_T.close, s.closer));
        if (s.end > a) again.insert(0, s);
      }
      for (final s in again) {
        // A link is never cut: what was opened inside it closes first.
        tokens.add((_T.open, s.opener));
        open.add(s);
      }
    }
    final starting = [
      for (final s in spans)
        if (s.start <= a && s.end >= b && !open.contains(s)) s,
    ]..sort((x, y) => x.end != y.end ? y.end.compareTo(x.end) : _order(x.kind).compareTo(_order(y.kind)));
    for (final s in starting) {
      tokens.add((_T.open, s.opener));
      open.add(s);
    }
    final piece = text.substring(a, b);
    final raw = written.any((w) => w.start <= a && b <= w.end);
    tokens.add((_T.text, raw ? piece : _escape(piece)));
  }
  for (final s in open.reversed) {
    tokens.add((_T.close, s.closer));
  }
  return _spacesOutside(tokens);
}

/// Whether an address can stand in a line as it is and be read back so: with a mark that starts or ends inside it, or
/// a sign that would be taken for a mark, it is escaped like any other words.
bool _readsBack(String text, WebLink w, List<_Span> spans) =>
    !text.substring(w.start, w.end).contains(RegExp(r'[\\*]|~~|~$|&#|\]\(')) &&
    !spans.any((s) => s.start > w.start && s.start < w.end || s.end > w.start && s.end < w.end);

int _order(String kind) => _open.keys.toList().indexOf(kind);

/// Spaces that start a piece go before the openers just ahead of it, and spaces that end one after the closers
/// just behind it: "**a **" is not bold in Markdown, "**a** " is.
String _spacesOutside(List<(_T, String)> tokens) {
  final t = [...tokens];
  for (var i = 0; i < t.length; i++) {
    if (t[i].$1 != _T.text) continue;
    final s = t[i].$2;
    final lead = s.length - s.trimLeft().length;
    var j = i;
    while (j > 0 && t[j - 1].$1 == _T.open && !t[j - 1].$2.startsWith('[')) {
      j--;
    }
    if (lead > 0 && j < i) {
      t[i] = (_T.text, s.substring(lead));
      t.insert(j, (_T.text, s.substring(0, lead)));
      i++;
    }
    final now = t[i].$2;
    final trail = now.length - now.trimRight().length;
    var k = i;
    while (k < t.length - 1 && t[k + 1].$1 == _T.close && !t[k + 1].$2.startsWith(']')) {
      k++;
    }
    if (trail > 0 && k > i) {
      t[i] = (_T.text, now.substring(0, now.length - trail));
      t.insert(k + 1, (_T.text, now.substring(now.length - trail)));
    }
  }
  // A mark that was over spaces only has nothing left in it: "****" is no bold.
  t.removeWhere((x) => x.$1 == _T.text && x.$2.isEmpty);
  for (var i = 0; i < t.length - 1; i++) {
    final style = _open.entries.where((e) => e.value == t[i].$2 && t[i].$1 == _T.open).firstOrNull?.key;
    if (style == null || t[i + 1].$1 != _T.close || t[i + 1].$2 != _close[style]) continue;
    t.removeRange(i, i + 2);
    i = i < 2 ? -1 : i - 2;
  }
  return t.map((x) => x.$2).join();
}

final _special = RegExp(r'[\\`*_\[\]<~]|&(?=#?\w+;)');

String _escape(String s) => s.replaceAllMapped(_special, (m) => '\\${m[0]}');

/// What would start a heading, a quote, a list or a rule at the start of a line is written as itself.
String _guardStart(String s) {
  final number = RegExp(r'^(\d{1,9})([.)])').firstMatch(s);
  if (number != null) return '${number[1]}\\${s.substring(number[1]!.length)}';
  return RegExp(r'^[#>+\-=]').hasMatch(s) ? '\\$s' : s;
}

/// Hashes that end a heading's words would be taken for its closing marks.
String _heading(String s) => s.replaceFirstMapped(RegExp(r'(^|\s)(#+)$'), (m) => '${m[1]}\\${m[2]}');
