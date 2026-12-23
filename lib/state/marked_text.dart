import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/widgets.dart' show StringCharacters;

/// The kinds of mark inside a line. A kind this version does not know is kept as it is and not shown.
abstract final class MarkKind {
  static const bold = 'bold';
  static const italic = 'italic';
  static const underline = 'underline';
  static const strike = 'strike';
  static const link = 'link';

  /// A link to another note: its `url` is that note's id, and the words under it are that note's title. It is one
  /// thing: a change inside it leaves plain words.
  static const note = 'note';

  /// Switched on and off over a selection, or before typing.
  static const styles = [bold, italic, underline, strike];
}

/// How the note a link points to is, where it is not simply there to open.
abstract final class LinkState {
  /// Not on this device: in a category this person does not have.
  static const closed = 'closed';
  static const trashed = 'trashed';
  static const gone = 'gone';
}

/// One mark: [kind] over the letters [start] to [end] (not included), and for a link its address.
class Mark {
  final String kind;
  final int start;
  final int end;
  final String? url;

  /// For a link to a note, its [LinkState]: worked out when a line is read (`LinkRepository`), and never stored.
  final String? state;

  const Mark(this.kind, this.start, this.end, [this.url, this.state]);

  Mark at(int start, int end) => Mark(kind, start, end, url, state);

  bool sameStyle(Mark o) => o.kind == kind && o.url == url;

  @override
  bool operator ==(Object other) =>
      other is Mark &&
      other.kind == kind &&
      other.start == start &&
      other.end == end &&
      other.url == url &&
      other.state == state;

  @override
  int get hashCode => Object.hash(kind, start, end, url, state);

  @override
  String toString() => 'Mark($kind, $start, $end${url == null ? '' : ', $url'})';
}

/// A line's words and the marks on them, apart from any screen. Offsets count letters as a person sees them
/// (one emoji, one letter with its marks), so a mark stays on the same letters in any script and on any device.
/// Marks of one kind never overlap or touch: they are joined.
class MarkedText {
  final String text;
  final List<Mark> marks;

  MarkedText._(this.text, this.marks);

  factory MarkedText(String text, [Iterable<Mark> marks = const []]) {
    final m = MarkedText._(text, const []);
    return marks.isEmpty ? m : MarkedText._(text, _normal(marks, m.length));
  }

  /// A block's `text` and `marks` as stored. Marks that cannot be read are left out; none is ever made up.
  factory MarkedText.parse(String text, String? marks) {
    if (marks == null || marks.isEmpty) return MarkedText(text);
    return MarkedText(text, _read(marks));
  }

  static List<Mark> _read(String marks) {
    try {
      final list = jsonDecode(marks);
      if (list is! List) return const [];
      return [
        for (final r in list)
          if (r is Map && r['kind'] is String && r['start'] is int && r['end'] is int)
            Mark(
              r['kind'] as String,
              r['start'] as int,
              r['end'] as int,
              r['url'] is String ? r['url'] as String : null,
              r['kind'] == MarkKind.note && r['state'] is String ? r['state'] as String : null,
            ),
      ];
    } on FormatException {
      return const [];
    }
  }

  /// The marks as stored in a block's `marks`: null when there are none.
  String? get json => marks.isEmpty
      ? null
      : jsonEncode([
          for (final m in marks) {'kind': m.kind, 'start': m.start, 'end': m.end, 'url': ?m.url, 'state': ?m.state},
        ]);

  late final int length = text.characters.length;

  /// Where each letter starts in [text]'s code units, and the text's end last.
  late final List<int> _bounds = () {
    final out = <int>[0];
    var at = 0;
    for (final c in text.characters) {
      at += c.length;
      out.add(at);
    }
    return out;
  }();

  /// The code unit offset where letter [letter] starts.
  int utf16(int letter) => letter <= 0 ? 0 : (letter >= length ? text.length : _bounds[letter]);

  /// The letter at code unit [offset]: how many letters start before it.
  int letterOf(int offset) {
    if (offset <= 0) return 0;
    if (offset >= text.length) return length;
    var lo = 0;
    var hi = length;
    while (lo < hi) {
      final mid = (lo + hi + 1) >> 1;
      if (_bounds[mid] <= offset) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }
    return lo;
  }

  MarkedText _with(Iterable<Mark> marks) => MarkedText._(text, _normal(marks, length));

  static List<Mark> _normal(Iterable<Mark> marks, int length) {
    final kept = [
      for (final m in marks)
        if (math.min(m.end, length) > math.max(m.start, 0)) m.at(math.max(m.start, 0), math.min(m.end, length)),
    ]..sort(_byStyle);
    final out = <Mark>[];
    // Two links to notes side by side stay two, also when they are to the same one.
    var free = 0;
    for (final m in kept.where((m) => m.kind == MarkKind.note).toList()..sort((a, b) => a.start.compareTo(b.start))) {
      if (m.start < free || m.url == null) continue;
      free = m.end;
      out.add(m);
    }
    for (final m in kept) {
      if (m.kind == MarkKind.note) continue;
      final last = out.isEmpty ? null : out.last;
      if (last != null && last.sameStyle(m) && m.start <= last.end) {
        out[out.length - 1] = last.at(last.start, math.max(last.end, m.end));
      } else {
        out.add(m);
      }
    }
    return out..sort((a, b) => a.start != b.start ? a.start.compareTo(b.start) : _byStyle(a, b));
  }

  static int _byStyle(Mark a, Mark b) {
    final k = a.kind.compareTo(b.kind);
    if (k != 0) return k;
    final u = (a.url ?? '').compareTo(b.url ?? '');
    return u != 0 ? u : a.start.compareTo(b.start);
  }

  // ------------------------------------------------------------------ asking

  /// Whether [kind] is on every letter from [start] to [end].
  bool covers(String kind, int start, int end) =>
      start < end && marks.any((m) => m.kind == kind && m.start <= start && m.end >= end);

  /// What typing over [start] to [end] takes on: for a point, the marks it is inside of (not at their edges); for a
  /// selection, the marks over all of it.
  Set<String> over(int start, int end) => {
    for (final m in marks)
      if (m.kind != MarkKind.note && (start == end ? m.start < start && start < m.end : m.start <= start && m.end >= end)) m.kind,
  };

  Mark? markAt(String kind, int letter) =>
      marks.where((m) => m.kind == kind && m.start <= letter && letter < m.end).firstOrNull;

  Mark? linkAt(int letter) => markAt(MarkKind.link, letter);

  Iterable<Mark> get noteLinks => marks.where((m) => m.kind == MarkKind.note);

  // ------------------------------------------------------------------ changing

  MarkedText add(String kind, int start, int end, [String? url]) {
    if (start >= end) return this;
    final base = kind == MarkKind.link ? remove(kind, start, end) : this;
    return _with([...base.marks, Mark(kind, start, end, url)]);
  }

  /// [kind] off the letters [start] to [end]; a mark that goes past them keeps its other letters.
  MarkedText remove(String kind, int start, int end) {
    if (start >= end) return this;
    final out = <Mark>[];
    for (final m in marks) {
      if (m.kind != kind || m.end <= start || m.start >= end) {
        out.add(m);
        continue;
      }
      if (m.start < start) out.add(m.at(m.start, start));
      if (m.end > end) out.add(m.at(end, m.end));
    }
    return _with(out);
  }

  /// [kind] on every letter from [start] to [end], or off them all when it is on all of them already.
  MarkedText toggle(String kind, int start, int end) =>
      covers(kind, start, end) ? remove(kind, start, end) : add(kind, start, end);

  /// The letters [start] to [end] become [inserted]. The marks around move with their letters, and the letters
  /// put in take [on]; by default what [over] gives. A mark the change sits inside, whose kind is not in [on], is
  /// cut in two around it.
  MarkedText replace(int start, int end, String inserted, {Set<String>? on}) {
    start = start.clamp(0, length);
    end = end.clamp(start, length);
    final styles = on ?? over(start, end);
    final result = text.substring(0, utf16(start)) + inserted + text.substring(utf16(end));
    final n = inserted.characters.length;
    final d = end - start;
    int mapStart(int x) => x < start ? x : (x >= end ? x - d + n : start + n);
    int mapEnd(int x) => x <= start ? x : (x > end ? x - d + n : start);
    final out = <Mark>[];
    for (final m in marks) {
      if (m.kind == MarkKind.note) {
        if (end <= m.start) {
          out.add(m.at(m.start - d + n, m.end - d + n));
        } else if (start >= m.end) {
          out.add(m);
        }
        continue;
      }
      final around = m.start < start && m.end > end;
      if (around && !styles.contains(m.kind)) {
        out
          ..add(m.at(m.start, start))
          ..add(m.at(start + n, m.end - d + n));
        continue;
      }
      final s = mapStart(m.start);
      final e = mapEnd(m.end);
      if (e > s) out.add(m.at(s, e));
    }
    if (n > 0) {
      for (final k in styles) {
        final from = markAt(k, start) ?? (start > 0 ? markAt(k, start - 1) : null);
        if (k == MarkKind.link && from == null) continue;
        out.add(Mark(k, start, start + n, from?.url));
      }
    }
    return MarkedText(result, out);
  }

  /// [by] in place of each of [found], code unit ranges in order, none over another. What is put in takes the marks
  /// that were on all of the words it replaces.
  MarkedText replaceAll(List<(int, int)> found, String by) {
    final words = StringBuffer();
    var at = 0;
    for (final (a, b) in found) {
      words
        ..write(text.substring(at, a))
        ..write(by);
      at = b;
    }
    words.write(text.substring(at));
    final next = words.toString();
    if (marks.isEmpty) return MarkedText(next);

    final out = StringBuffer();
    final kept = <Mark>[];
    var length = 0;
    var from = 0;
    void put(MarkedText m) {
      out.write(m.text);
      kept.addAll([for (final x in m.marks) x.at(x.start + length, x.end + length)]);
      length += m.length;
    }

    for (final (a, b) in found) {
      final s = letterOf(a);
      var e = letterOf(b);
      if (utf16(e) < b) e++;
      if (s < from) return edit(next);
      put(slice(from, s));
      // A match can end inside a letter (a Hindi vowel sign after it): the rest of the letter stays.
      final piece = '${text.substring(utf16(s), a)}$by${text.substring(b, utf16(e))}';
      put(MarkedText(piece, [
        for (final m in marks)
          if (m.kind != MarkKind.note && m.start <= s && m.end >= e) m.at(0, piece.characters.length),
      ]));
      from = e;
    }
    put(slice(from));
    final done = MarkedText(out.toString(), kept);
    return done.text == next && done.length == length ? done : edit(next);
  }

  /// What changed from this text to [next]: the letters [start] to [end] here became the third. [cursor], a code
  /// unit offset in [next] just after the change, settles where it sits when the same letters repeat.
  (int, int, String) diff(String next, {int? cursor}) {
    if (next == text) return (length, length, '');
    final a = text.characters.toList();
    final b = next.characters.toList();
    final most = math.min(a.length, b.length);
    var p = 0;
    var s = 0;
    if (cursor == null) {
      while (p < most && a[p] == b[p]) {
        p++;
      }
      while (s < most - p && a[a.length - 1 - s] == b[b.length - 1 - s]) {
        s++;
      }
    } else {
      var before = 0;
      var units = 0;
      while (before < b.length && units + b[before].length <= cursor) {
        units += b[before].length;
        before++;
      }
      final cap = math.min(most, b.length - before);
      while (s < cap && a[a.length - 1 - s] == b[b.length - 1 - s]) {
        s++;
      }
      while (p < most - s && a[p] == b[p]) {
        p++;
      }
    }
    return (p, a.length - s, b.sublist(p, b.length - s).join());
  }

  /// This text changed to [next] as typing changes it: see [replace] for [on].
  MarkedText edit(String next, {int? cursor, Set<String>? on}) {
    if (next == text) return this;
    if (marks.isEmpty && (on == null || on.isEmpty)) return MarkedText(next);
    final (s, e, inserted) = diff(next, cursor: cursor);
    return replace(s, e, inserted, on: on);
  }

  /// The marks of [piece] in place of every mark over its letters, from [at]: for words pasted with their marks.
  MarkedText paint(int at, MarkedText piece) {
    final end = at + piece.length;
    final out = <Mark>[];
    for (final m in marks) {
      if (m.end <= at || m.start >= end) {
        out.add(m);
        continue;
      }
      if (m.kind == MarkKind.note) continue;
      if (m.start < at) out.add(m.at(m.start, at));
      if (m.end > end) out.add(m.at(end, m.end));
    }
    return _with([...out, for (final m in piece.marks) m.at(m.start + at, m.end + at)]);
  }

  MarkedText slice(int start, [int? end]) {
    final e = (end ?? length).clamp(0, length);
    final s = start.clamp(0, e);
    final t = text.substring(utf16(s), utf16(e));
    return MarkedText(t, [
      for (final m in marks)
        if (m.kind == MarkKind.note ? m.start >= s && m.end <= e : m.end > s && m.start < e)
          m.at(math.max(m.start, s) - s, math.min(m.end, e) - s),
    ]);
  }

  (MarkedText, MarkedText) split(int at) => (slice(0, at), slice(at));

  MarkedText operator +(MarkedText other) => MarkedText(text + other.text, [
    ...marks,
    for (final m in other.marks) m.at(m.start + length, m.end + length),
  ]);

  /// [marks] as a file or a row holds them: without how the notes that are linked to happen to be here.
  static String? stateless(String? marks) => marks == null || !marks.contains('"state"')
      ? marks
      : MarkedText._('', [
          for (final m in MarkedText._read(marks)) Mark(m.kind, m.start, m.end, m.url),
        ]).json;

  /// The words under each link to a note made what [title] gives for it, with its [LinkState]. One [title] knows
  /// nothing of stays as it is.
  MarkedText named((String words, String? state)? Function(String id) title) {
    final links = [
      for (final m in noteLinks)
        if (title(m.url!) case final t?) (m, t.$1, t.$2),
    ];
    if (links.isEmpty) return this;
    final words = StringBuffer();
    // Each link's old letters and how many it has now.
    final cuts = <(int, int, int)>[];
    var from = 0;
    for (final (m, now, _) in links) {
      words
        ..write(text.substring(utf16(from), utf16(m.start)))
        ..write(now);
      cuts.add((m.start, m.end, now.characters.length));
      from = m.end;
    }
    words.write(text.substring(utf16(from)));
    int shift(int x, {required bool end}) {
      var by = 0;
      for (final (a, b, n) in cuts) {
        if (x <= a) break;
        if (x < b) return a + by + (end ? n : 0);
        by += n - (b - a);
      }
      return x + by;
    }

    final states = {for (final (m, _, state) in links) m: state};
    return MarkedText(words.toString(), [
      for (final m in marks)
        Mark(
          m.kind,
          shift(m.start, end: false),
          shift(m.end, end: true),
          m.url,
          states.containsKey(m) ? states[m] : m.state,
        ),
    ]);
  }

  /// The link to a note that letters [start] to [end] are a part of, but not the whole: taking them out takes it out.
  Mark? linkAround(int start, int end) => start >= end
      ? null
      : noteLinks.where((m) => m.start <= start && end <= m.end && end - start < m.end - m.start).firstOrNull;

  static final _breaks = RegExp(r'\r\n|\r|\n');

  /// One piece for each line, at each line break.
  List<MarkedText> lines() {
    if (marks.isEmpty) return [for (final l in text.split(_breaks)) MarkedText(l)];
    final out = <MarkedText>[];
    var from = 0;
    var i = 0;
    for (final c in text.characters) {
      if (c == '\n' || c == '\r' || c == '\r\n') {
        out.add(slice(from, i));
        from = i + 1;
      }
      i++;
    }
    out.add(slice(from));
    return out;
  }

  static MarkedText joinLines(Iterable<MarkedText> lines) {
    MarkedText? out;
    for (final l in lines) {
      out = out == null ? l : out + MarkedText('\n') + l;
    }
    return out ?? MarkedText('');
  }

  @override
  bool operator ==(Object other) =>
      other is MarkedText && other.text == text && other.marks.length == marks.length && _same(other.marks);

  bool _same(List<Mark> o) {
    for (var i = 0; i < marks.length; i++) {
      if (marks[i] != o[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(text, Object.hashAll(marks));

  @override
  String toString() => 'MarkedText("$text", $marks)';
}

/// An address written in a line: it shows as a link with nothing stored.
class WebLink {
  /// Code unit offsets in the line.
  final int start;
  final int end;
  final String url;

  const WebLink(this.start, this.end, this.url);
}

final _webAddress = RegExp(
  r'''(?<![\w@.])(?:https?://|www\.)[^\s<>"'`]+|(?<![\w.%+-])[\w.%+-]+@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}''',
  caseSensitive: false,
);

/// The addresses written in [text]: http, https, www and email. Punctuation that ends a sentence is left out.
List<WebLink> findLinks(String text) {
  if (!text.contains('.')) return const [];
  final out = <WebLink>[];
  for (final m in _webAddress.allMatches(text)) {
    var end = m.end;
    while (end > m.start) {
      final c = text[end - 1];
      final open = c == ')' && '('.allMatches(text.substring(m.start, end)).length < ')'.allMatches(text.substring(m.start, end)).length;
      if ('.,;:!?]}*'.contains(c) || open) {
        end--;
      } else {
        break;
      }
    }
    final written = text.substring(m.start, end);
    if (written.toLowerCase() == 'www.' || written.endsWith('://')) continue;
    final url = written.contains('@') && !written.contains('/')
        ? 'mailto:$written'
        : written.toLowerCase().startsWith('www.')
        ? 'https://$written'
        : written;
    out.add(WebLink(m.start, end, url));
  }
  return out;
}

const _openable = {'http', 'https', 'mailto', 'tel'};

/// The address to keep for what a person typed as a link's address, or null when it is not one: http, https,
/// email and phone only. A bare name gets https, one with @ is an email, and digits with + ( ) - . or spaces
/// between them are a phone number.
String? linkAddress(String typed) {
  final t = typed.trim();
  final ip = RegExp(r'^\d{1,3}(\.\d{1,3}){3}$').hasMatch(t);
  if (!ip && RegExp(r'^\+?[\d\s().-]+$').hasMatch(t) && RegExp(r'\d').allMatches(t).length >= 3) {
    return 'tel:${t.startsWith('+') ? '+' : ''}${t.replaceAll(RegExp(r'\D'), '')}';
  }
  if (t.isEmpty || t.contains(RegExp(r'\s'))) return null;
  final scheme = RegExp(r'^([a-zA-Z][a-zA-Z0-9+.-]*):').firstMatch(t)?.group(1)?.toLowerCase();
  if (scheme != null && _openable.contains(scheme)) return t;
  if (scheme != null && t.substring(scheme.length + 1).startsWith('//')) return null;
  if (RegExp(r'^[\w.%+-]+@[\w-]+(\.[\w-]+)+$').hasMatch(t)) return 'mailto:$t';
  if (!t.contains('.')) return null;
  return 'https://$t';
}

/// [url] as something to open, or null when it is not an address KeepFlow opens (a mark from another device may
/// hold anything).
Uri? openableLink(String url) {
  final u = Uri.tryParse(url.trim());
  if (u == null || !_openable.contains(u.scheme.toLowerCase())) return null;
  return u;
}
