import 'dart:convert';

import '../../core/theme/app_theme.dart' show TileColors;
import '../../data/models/models.dart';
import '../marked_text.dart';
import '../note_doc.dart';
import 'incoming.dart';

/// A Markdown file as a note: its title, where it says one, its lines, and what the file says of the note.
class MarkdownNote {
  final String? title;
  final List<IncomingLine> lines;

  /// The lines between the two "---" at its start that `noteFacts` writes, by name.
  final Map<String, String> facts;

  const MarkdownNote(this.title, this.lines, this.facts);
}

/// The file a link in the note points to, or null when it is not one that came along.
typedef FileAt = IncomingFile? Function(String path);

/// The facts this app writes, and what each may say. Anything else there is someone's own words.
final _known = <String, bool Function(String value)>{
  'title': (_) => true,
  'colour': TileColors.names.contains,
  'pinned': const {'yes', 'no'}.contains,
  'private': const {'yes', 'no'}.contains,
  'template': const {'yes', 'no'}.contains,
  for (final date in const ['archived', 'made', 'edited']) date: (v) => DateTime.tryParse(v) != null,
};

final _heading = RegExp(r'^ {0,3}(#{1,6})(?:[ \t]+(.*?))??(?:[ \t]+#+)?[ \t]*$');
final _list = RegExp(r'^([ \t]*)([-*+]|\d{1,9}[.)])(?:[ \t]+(.*))?$');
final _task = RegExp(r'^\[([ xX])\](?:[ \t]+(.*))?$');
final _rule = RegExp(r'^ {0,3}([-*_])([ \t]*\1){2,}[ \t]*$');
final _fence = RegExp(r'^ {0,3}(`{3,}|~{3,})');
final _alone = RegExp(r'^(!?)\[((?:\\.|[^\]\\])*)\]\(((?:\\.|[^)\\"])*?)(?:\s+"((?:\\.|[^"\\])*)")?\)$');

/// Reads what [noteToMarkdown] writes, and Markdown from other programs: headings, bold, italic, underline,
/// strikethrough, links, bullets, numbered lines, items and pictures. Whatever else is in it stays as the text it is.
MarkdownNote readMarkdown(String source, {FileAt? fileAt}) {
  final all = source.replaceFirst('\ufeff', '').replaceAll('\r\n', '\n').replaceAll('\r', '\n').split('\n');
  final (facts, from, rest) = _facts(all);
  final lines = <IncomingLine>[for (final r in rest) IncomingLine(r)];
  String? title;
  var started = false;

  // Where the marker of each list line around the next one starts.
  final depths = <int>[];
  // The words of the last list line, which the next line may go on with.
  String? open;
  void close() {
    depths.clear();
    open = null;
  }

  String? fence;
  void add(IncomingLine l) {
    started = true;
    lines.add(l);
  }

  for (final raw in all.skip(from)) {
    if (fence != null) {
      add(IncomingLine(raw));
      if (raw.trim().startsWith(fence) && raw.trim().replaceAll(fence[0], '').isEmpty) fence = null;
      continue;
    }
    final line = raw.trimRight();
    if (line.isEmpty) {
      open = null;
      continue;
    }
    if (line == '<br>') {
      close();
      add(const IncomingLine(''));
      continue;
    }
    if (_fence.firstMatch(line) case final f?) {
      close();
      fence = f[1];
      add(IncomingLine(raw));
      continue;
    }
    if (_heading.firstMatch(line) case final h?) {
      close();
      final words = readInline(h[2] ?? '');
      final said = facts['title'];
      if (!started && (said == null ? words.text.trim().isNotEmpty : h[1] == '#' && words.text == said.trim())) {
        started = true;
        title = words.text;
        continue;
      }
      add(IncomingLine.marked(words, kind: h[1]!.length <= 2 ? BlockKind.h1 : BlockKind.h2));
      continue;
    }
    if (_rule.hasMatch(line)) {
      close();
      add(IncomingLine(line));
      continue;
    }
    if (_list.firstMatch(line) case final l?) {
      final at = _column(l[1]!);
      while (depths.isNotEmpty && at <= depths.last) {
        depths.removeLast();
      }
      final indent = depths.length;
      final marker = l[2]!;
      final words = l[3] ?? '';
      final item = _task.firstMatch(words);
      if (marker.length > 1 && item == null) {
        final shown = int.parse(marker.substring(0, marker.length - 1));
        final fits = fitDepths([...lines, IncomingLine('', kind: BlockKind.number, indent: indent)]);
        final next = BlockKind.numbers([for (final x in fits) (x.kind, x.indent)]).last;
        // Many programs write "1." on every line. Any other number is not the one it would get here.
        if (shown != next && shown != 1) {
          close();
          add(IncomingLine.marked(readInline(line.trim())));
          continue;
        }
      }
      depths.add(at);
      open = item == null ? words : item[2] ?? '';
      add(
        IncomingLine.marked(
          readInline(open!),
          kind: item != null
              ? BlockKind.check
              : marker.length > 1
              ? BlockKind.number
              : BlockKind.bullet,
          checked: item != null && item[1] != ' ',
          indent: indent,
        ),
      );
      continue;
    }
    if (_alone.firstMatch(line.trim()) case final a?) {
      final f = fileAt?.call(_path(a[3]!));
      if (f != null) {
        close();
        final shown = a[1] == '!';
        final caption = _plain(shown ? a[2]! : a[4] ?? '');
        // A picture that is linked to and not shown was a file in its note.
        final kind = !shown && f.kind == BlockKind.image ? BlockKind.file : f.kind;
        add(IncomingLine(caption, kind: kind, file: _named(f, shown ? null : _plain(a[2]!))));
        continue;
      }
    }
    if (open != null && depths.isNotEmpty && _column(line) > depths.last) {
      // A list line that goes on, in one of its paragraphs.
      open = '$open ${line.trim()}';
      final was = lines.removeLast();
      add(IncomingLine.marked(readInline(open!), kind: was.kind, checked: was.checked, indent: was.indent));
      continue;
    }
    close();
    // Four spaces in is code in Markdown: it keeps them.
    add(_column(line) >= 4 ? IncomingLine(line) : IncomingLine.marked(readInline(line.trimLeft())));
  }
  final found = title ?? facts['title'];
  final fits = fitDepths(lines);
  return MarkdownNote(
    found ??
        fits
            .where((l) => BlockKind.heading(l.kind) && l.text.trim().isNotEmpty)
            .map((l) => l.text.trim())
            .where((t) => t.length <= NoteDoc.maxChars)
            .firstOrNull,
    fits,
    facts,
  );
}

/// The facts at the start of the file, the line its words start at, and the lines among the facts that are not known
/// here, which stay as text.
(Map<String, String>, int, List<String>) _facts(List<String> all) {
  if (all.first.trimRight() != '---') return (const {}, 0, const []);
  final end = all.indexWhere((l) => l.trimRight() == '---' || l.trimRight() == '...', 1);
  if (end < 0) return (const {}, 0, const []);
  final facts = <String, String>{};
  final rest = <String>[];
  for (final l in all.sublist(1, end)) {
    final m = RegExp(r'^(\w+):\s*(.*?)\s*$').firstMatch(l);
    var value = m?[2] ?? '';
    if (value.startsWith('"')) {
      try {
        value = jsonDecode(value) as String;
      } on Object {
        // Not as this app writes it: it stays as it is.
      }
    }
    if (m == null || facts.containsKey(m[1]) || !(_known[m[1]]?.call(value) ?? false)) {
      if (l.trim().isNotEmpty) rest.add(l.trimRight());
      continue;
    }
    facts[m[1]!] = value;
  }
  return (facts, end + 1, rest);
}

int _column(String s) {
  var at = 0;
  for (final c in s.codeUnits) {
    if (c == 0x20) {
      at++;
    } else if (c == 0x09) {
      at += 4 - at % 4;
    } else {
      break;
    }
  }
  return at;
}

IncomingFile _named(IncomingFile f, String? name) => name == null || name.trim().isEmpty
    ? f
    : IncomingFile(
        at: f.at,
        kind: f.kind,
        name: name,
        mime: f.mime,
        bytes: f.bytes,
        width: f.width,
        height: f.height,
        durationMs: f.durationMs,
      );

String _path(String written) {
  final w = written.trim();
  final inside = w.startsWith('<') && w.endsWith('>') ? w.substring(1, w.length - 1) : w;
  try {
    return Uri.decodeComponent(inside);
  } on Object {
    return inside;
  }
}

const _signs = r'''!"#$%&'()*+,-./:;<=>?@[\]^_`{|}~''';

bool _isSign(String c) => _signs.contains(c);

String _plain(String s) => _unescape(s);

String _unescape(String s) => s.replaceAllMapped(RegExp(r'\\(.)'), (m) => _isSign(m[1]!) ? m[1]! : m[0]!);

final _entity = RegExp(r'&(?:#(\d{1,7})|(nbsp|amp|lt|gt|quot));');
const _entities = {'nbsp': '\u00a0', 'amp': '&', 'lt': '<', 'gt': '>', 'quot': '"'};
final _address = RegExp(
  r'''(?<![\w@.])(?:https?://|www\.)[^\s<>"'`\\*]+|(?<![\w.%+-])[\w.%+-]+@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}''',
  caseSensitive: false,
);
final _autolink = RegExp(r'<((?:https?://|mailto:)[^\s<>]+|[\w.%+-]+@[\w-]+(?:\.[\w-]+)+)>', caseSensitive: false);

/// A piece of the words read so far: plain, or a sign that may turn a style on or off.
class _Piece {
  String text;

  /// For a sign: the styles it turns.
  final Set<String> turns;

  _Piece(this.text, [this.turns = const {}]);
}

/// What a run of [n] stars turns: one is italic, two bold, three both. Four and five end one where the other goes on.
const _runs = {
  1: {MarkKind.italic},
  2: {MarkKind.bold},
  3: {MarkKind.italic, MarkKind.bold},
  4: {MarkKind.bold},
  5: {MarkKind.italic},
};

/// The words of one line with their marks.
MarkedText readInline(String s) {
  final pieces = <_Piece>[];
  final words = StringBuffer();
  // A link's words so far, with where its address ends.
  final links = <(int, int, String, int)>[];
  (int, int, String)? link;
  final on = <String, int>{};
  final underscores = <String>{};

  void flush() {
    if (words.isEmpty) return;
    pieces.add(_Piece('$words'));
    words.clear();
  }

  String before(int i) => i == 0 ? ' ' : s[i - 1];
  String after(int i) => i >= s.length ? ' ' : s[i];
  bool blank(String c) => c.trim().isEmpty;
  bool letter(String c) => !blank(c) && !_isSign(c);

  /// The sign [text] at [i] turns [kinds] when each may be turned there; else it is words.
  bool turn(String text, Set<String> kinds, {required bool opens, required bool closes}) {
    if (!kinds.every((k) => on.containsKey(k) ? closes : opens)) return false;
    flush();
    pieces.add(_Piece(text, kinds));
    for (final k in kinds) {
      if (on.remove(k) == null) on[k] = pieces.length - 1;
    }
    return true;
  }

  var i = 0;
  while (i < s.length) {
    if (link != null && i == link.$2) {
      flush();
      links.add((link.$1, pieces.length, link.$3, 0));
      i = _linkEnd(s, link.$2)!.$2;
      link = null;
      continue;
    }
    final c = s[i];
    if (c == r'\' && i + 1 < s.length && _isSign(s[i + 1])) {
      words.write(s[i + 1]);
      i += 2;
      continue;
    }
    if (c == '&') {
      if (_entity.matchAsPrefix(s, i) case final m?) {
        final code = int.tryParse(m[1] ?? '');
        if (code == null || code > 0 && code <= 0x10ffff && (code < 0xd800 || code > 0xdfff)) {
          words.write(code == null ? _entities[m[2]] : String.fromCharCode(code));
          i = m.end;
          continue;
        }
      }
    }
    if (link == null) {
      if (_address.matchAsPrefix(s, i) case final m?) {
        var end = i + 1;
        while (end < m.end && !_endsAddress(s, end)) {
          end++;
        }
        words.write(s.substring(i, end));
        i = end;
        continue;
      }
      if (_autolink.matchAsPrefix(s, i) case final m?) {
        words.write(m[1]);
        i = m.end;
        continue;
      }
      if (c == '[') {
        final close = _closing(s, i);
        final to = close == null ? null : _linkEnd(s, close);
        final url = to == null ? null : openableLink(to.$1);
        if (to != null && url != null && close! > i + 1) {
          flush();
          link = (pieces.length, close, to.$1);
          i++;
          continue;
        }
      }
    }
    if (c == '`') {
      // Code keeps its marks and everything between them as it is.
      var n = 1;
      while (after(i + n) == '`') {
        n++;
      }
      final marks = '`' * n;
      final end = s.indexOf(marks, i + n);
      final to = end < 0 || link != null && end >= link.$2 ? i + n : end + n;
      words.write(s.substring(i, to));
      i = to;
      continue;
    }
    if (c == '<') {
      final m = RegExp(r'</?u>', caseSensitive: false).matchAsPrefix(s, i);
      if (m != null) {
        final opens = m[0]!.length == 3;
        if (turn(m[0]!, const {MarkKind.underline}, opens: opens, closes: !opens)) {
          i = m.end;
          continue;
        }
      }
    }
    if (c == '~' && after(i + 1) == '~') {
      if (turn('~~', const {MarkKind.strike}, opens: !blank(after(i + 2)), closes: !blank(before(i)))) {
        i += 2;
        continue;
      }
    }
    if (c == '*' || c == '_') {
      var n = 1;
      while (after(i + n) == c) {
        n++;
      }
      final kinds = _runs[n];
      final (was, next) = (before(i), after(i + n));
      // A "_" inside a word is a letter of it, and one that opens is closed by its own kind.
      final own = kinds != null && kinds.every((k) => !on.containsKey(k) || underscores.contains(k) == (c == '_'));
      if (own &&
          turn(
            c * n,
            kinds,
            opens: !blank(next) && (c == '*' || !letter(was)),
            closes: !blank(was) && (c == '*' || !letter(next)),
          )) {
        for (final k in kinds) {
          c == '_' && on.containsKey(k) ? underscores.add(k) : underscores.remove(k);
        }
        i += n;
        continue;
      }
      words.write(c * n);
      i += n;
      continue;
    }
    words.write(c);
    i++;
  }
  flush();

  // A style that is never closed was no style: the sign that opened it is words, and turns nothing.
  final dead = on.values.toSet();
  final out = StringBuffer();
  final starts = <int>[];
  final since = <String, int>{};
  final marks = <(String, int, int, String?)>[];
  for (final (k, p) in pieces.indexed) {
    starts.add(out.length);
    if (p.turns.isEmpty) {
      out.write(p.text);
      continue;
    }
    final lost = {
      for (final t in p.turns)
        if (on[t] == k) t,
    };
    if (dead.contains(k) && lost.isNotEmpty) {
      final sign = p.text.startsWith('*') || p.text.startsWith('_') ? p.text[0] : null;
      out.write(sign == null || lost.length == p.turns.length ? p.text : sign * (lost.contains(MarkKind.bold) ? 2 : 1));
    }
    for (final t in p.turns.difference(lost)) {
      final from = since.remove(t);
      if (from == null) {
        since[t] = out.length;
      } else {
        marks.add((t, from, out.length, null));
      }
    }
  }
  starts.add(out.length);
  for (final (from, to, url, _) in links) {
    marks.add((MarkKind.link, starts[from], starts[to], url));
  }
  final plain = MarkedText('$out');
  return MarkedText(plain.text, [
    for (final (kind, from, to, url) in marks) Mark(kind, plain.letterOf(from), plain.letterOf(to), url),
  ]);
}

/// Whether an address in the words stops at [i]: a mark, a link or a written-out space starts there.
bool _endsAddress(String s, int i) => switch (s[i]) {
  '~' => s.startsWith('~~', i),
  '&' => s.startsWith('&#', i),
  '[' => switch (_closing(s, i)) {
    final close? => openableLink(_linkEnd(s, close)?.$1 ?? '') != null,
    null => false,
  },
  _ => false,
};

/// The "]" that closes the "[" at [i], where "(" follows it.
int? _closing(String s, int i) {
  var deep = 0;
  for (var k = i; k < s.length; k++) {
    if (s[k] == r'\') {
      k++;
    } else if (s[k] == '[') {
      deep++;
    } else if (s[k] == ']' && --deep == 0) {
      return k + 1 < s.length && s[k + 1] == '(' ? k : null;
    }
  }
  return null;
}

/// The address after the "]" at [close], and where the link ends.
(String, int)? _linkEnd(String s, int close) {
  var k = close + 2;
  final url = StringBuffer();
  if (k < s.length && s[k] == '<') {
    for (k++; k < s.length && s[k] != '>'; k++) {
      if (s[k] == r'\' && k + 1 < s.length) k++;
      url.write(s[k]);
    }
    k++;
  } else {
    var deep = 0;
    for (; k < s.length && s[k].trim().isNotEmpty; k++) {
      if (s[k] == r'\' && k + 1 < s.length && _isSign(s[k + 1])) {
        k++;
      } else if (s[k] == '(') {
        deep++;
      } else if (s[k] == ')' && --deep < 0) {
        break;
      }
      url.write(s[k]);
    }
  }
  // A title after the address is no words of the line.
  final title = RegExp(r'''\s*(?:"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*')?\s*\)''')
      .matchAsPrefix(s, k > s.length ? s.length : k);
  return title == null || url.isEmpty ? null : ('$url', title.end);
}
