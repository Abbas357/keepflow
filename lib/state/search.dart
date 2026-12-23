import '../core/utils/fold.dart';
import '../data/models/models.dart';
import 'marked_text.dart';

/// One thing asked for: a word by its start, or the words of a phrase together, whole.
class SearchTerm {
  /// As it stands in [foldWords]: " gro" for a word that starts so, " to buy " for a phrase.
  final String needle;

  const SearchTerm._(this.needle);

  bool get whole => needle.endsWith(' ');

  static SearchTerm? of(String text, {required bool whole}) {
    final words = foldWords(text).text.trim();
    if (words.isEmpty) return null;
    return SearchTerm._(whole ? ' $words ' : ' $words');
  }

  @override
  bool operator ==(Object other) => other is SearchTerm && other.needle == needle;

  @override
  int get hashCode => needle.hashCode;
}

/// What the search box holds, read: `milk -almond "to buy"` wants milk and "to buy", and no almond.
class SearchQuery {
  final String raw;
  final List<SearchTerm> want;
  final List<SearchTerm> without;

  const SearchQuery._(this.raw, this.want, this.without);

  static const none = SearchQuery._('', [], []);

  /// Each word is up to three parameters of one statement, and SQLite on older phones takes no more than 999. A long
  /// paste is searched by its first words.
  static const maxTerms = 32;

  static const _quotes = {'"', '“', '”', '„', '«', '»'};
  static final _space = RegExp(r'\s');

  factory SearchQuery.parse(String raw) {
    final want = <SearchTerm>{};
    final without = <SearchTerm>{};
    var i = 0;
    while (i < raw.length && want.length + without.length < maxTerms) {
      if (_space.hasMatch(raw[i])) {
        i++;
        continue;
      }
      final not = (raw[i] == '-' || raw[i] == '−') && i + 1 < raw.length && !_space.hasMatch(raw[i + 1]);
      if (not) i++;
      final quoted = _quotes.contains(raw[i]);
      if (quoted) i++;
      final start = i;
      while (i < raw.length && !_quotes.contains(raw[i]) && (quoted || !_space.hasMatch(raw[i]))) {
        i++;
      }
      // A quote not closed yet is still being typed, so its last word may be only begun.
      final term = SearchTerm.of(raw.substring(start, i), whole: quoted && i < raw.length);
      if (quoted) i++;
      if (term != null) (not ? without : want).add(term);
    }
    return SearchQuery._(raw, want.toList(), without.toList());
  }

  bool get isEmpty => want.isEmpty && without.isEmpty;

  bool matches(String text) {
    final words = foldWords(text).text;
    return want.every((t) => words.contains(t.needle)) && !without.any((t) => words.contains(t.needle));
  }

  /// Where [text] holds what is wanted, in order, none over another.
  List<(int, int)> ranges(String text) {
    if (want.isEmpty || text.isEmpty) return const [];
    final folded = foldWords(text);
    final found = <(int, int)>[];
    for (final t in want) {
      for (var k = folded.text.indexOf(t.needle); k >= 0; k = folded.text.indexOf(t.needle, k + 1)) {
        found.add(folded.source(k + 1, k + t.needle.length - (t.whole ? 1 : 0)));
      }
    }
    return _merged(found);
  }

  static List<(int, int)> _merged(List<(int, int)> found) {
    if (found.length < 2) return found;
    found.sort((a, b) => a.$1 != b.$1 ? a.$1 - b.$1 : a.$2 - b.$2);
    final out = [found.first];
    for (final (start, end) in found.skip(1)) {
      if (start < out.last.$2) {
        if (end > out.last.$2) out.last = (out.last.$1, end);
      } else {
        out.add((start, end));
      }
    }
    return out;
  }
}

/// Every place [text] holds [what] as typed, inside words too, whatever the capitals, accents and vowel marks.
List<(int, int)> findIn(String text, String what) {
  final needle = foldText(what).text;
  if (needle.isEmpty || text.isEmpty) return const [];
  final folded = foldText(text);
  final out = <(int, int)>[];
  for (var k = folded.text.indexOf(needle); k >= 0; k = folded.text.indexOf(needle, k + needle.length)) {
    final (start, end) = folded.source(k, k + needle.length);
    if (out.isEmpty || start >= out.last.$2) out.add((start, end));
  }
  return out;
}

/// A long line cut so that its first match shows on a card: "… and the milk for Sunday".
MarkedText snippet(MarkedText line, SearchQuery query, {int before = 30, int length = 300}) {
  final text = line.text;
  final first = query.ranges(text).firstOrNull?.$1 ?? 0;
  var from = 0;
  if (first > before + 10) {
    final gap = text.lastIndexOf(' ', first - before);
    from = gap < 0 || first - gap > before * 2 ? first - before : gap + 1;
    from = _whole(text, from);
  }
  final to = _whole(text, (from + length).clamp(0, text.length));
  if (from == 0 && to == text.length) return line;
  final cut = line.slice(line.letterOf(from), line.letterOf(to));
  return from > 0 ? MarkedText('… ') + cut : cut;
}

/// [i], or one before it when it would cut a character in two.
int _whole(String text, int i) =>
    i > 0 && i < text.length && text.codeUnitAt(i) >= 0xDC00 && text.codeUnitAt(i) <= 0xDFFF ? i - 1 : i;

enum EditedWhen { today, week, month, range }

/// Which notes with a file: any, or those with one kind.
enum FileFilter {
  any(''),
  pictures(BlockKind.image),
  video(BlockKind.video),
  files(BlockKind.file);

  final String kind;
  const FileFilter(this.kind);
}

/// What the chips under the search box ask for. Each narrows the others, and the words.
class SearchFilter {
  /// `(name,)`, with a null name for notes with no colour.
  final (String?,)? color;
  final bool hasList;

  /// A reminder of this person's, or for everyone, that is not done.
  final bool hasReminder;

  /// A picture, a video or a file in it; null for any note.
  final FileFilter? file;
  final bool pinned;
  final bool archived;

  /// Only notes in the trash; without it none of them.
  final bool trashed;

  /// Only templates; without it none of them, but for those in the trash.
  final bool template;
  final EditedWhen? edited;

  /// The first and the last day of [EditedWhen.range].
  final (DateTime, DateTime)? days;

  /// A person's id.
  final String? writtenBy;

  const SearchFilter({
    this.color,
    this.hasList = false,
    this.hasReminder = false,
    this.file,
    this.pinned = false,
    this.archived = false,
    this.trashed = false,
    this.template = false,
    this.edited,
    this.days,
    this.writtenBy,
  });

  static const none = SearchFilter();

  bool get isEmpty => this == none;

  SearchFilter withColor((String?,)? v) => _copy(color: () => v);
  SearchFilter withList(bool v) => _copy(hasList: v);
  SearchFilter withReminder(bool v) => _copy(hasReminder: v);
  SearchFilter withFile(FileFilter? v) => _copy(file: () => v);
  SearchFilter withPinned(bool v) => _copy(pinned: v);
  SearchFilter withArchived(bool v) => _copy(archived: v);
  SearchFilter withTrashed(bool v) => _copy(trashed: v);
  SearchFilter withTemplate(bool v) => _copy(template: v);
  SearchFilter withEdited(EditedWhen? v, [(DateTime, DateTime)? days]) => _copy(edited: () => v, days: () => days);
  SearchFilter withWriter(String? v) => _copy(writtenBy: () => v);

  SearchFilter _copy({
    (String?,)? Function()? color,
    bool? hasList,
    bool? hasReminder,
    FileFilter? Function()? file,
    bool? pinned,
    bool? archived,
    bool? trashed,
    bool? template,
    EditedWhen? Function()? edited,
    (DateTime, DateTime)? Function()? days,
    String? Function()? writtenBy,
  }) => SearchFilter(
    color: color == null ? this.color : color(),
    hasList: hasList ?? this.hasList,
    hasReminder: hasReminder ?? this.hasReminder,
    file: file == null ? this.file : file(),
    pinned: pinned ?? this.pinned,
    archived: archived ?? this.archived,
    trashed: trashed ?? this.trashed,
    template: template ?? this.template,
    edited: edited == null ? this.edited : edited(),
    days: days == null ? this.days : days(),
    writtenBy: writtenBy == null ? this.writtenBy : writtenBy(),
  );

  /// The moments [edited] runs between, the second not included, by the calendar where the person is.
  (DateTime, DateTime)? bounds(DateTime now, int weekStart) {
    DateTime day(DateTime d, [int add = 0]) => DateTime(d.year, d.month, d.day + add);
    switch (edited) {
      case null:
        return null;
      case EditedWhen.today:
        return (day(now), day(now, 1));
      case EditedWhen.week:
        final start = day(now, -((now.weekday - weekStart + 7) % 7));
        return (start, day(start, 7));
      case EditedWhen.month:
        return (DateTime(now.year, now.month), DateTime(now.year, now.month + 1));
      case EditedWhen.range:
        final d = days;
        return d == null ? null : (day(d.$1), day(d.$2, 1));
    }
  }

  @override
  bool operator ==(Object other) =>
      other is SearchFilter &&
      other.color == color &&
      other.hasList == hasList &&
      other.hasReminder == hasReminder &&
      other.file == file &&
      other.pinned == pinned &&
      other.archived == archived &&
      other.trashed == trashed &&
      other.template == template &&
      other.edited == edited &&
      other.days == days &&
      other.writtenBy == writtenBy;

  @override
  int get hashCode => 
      Object.hash(color, hasList, hasReminder, file, pinned, archived, trashed, template, edited, days, writtenBy);
}
