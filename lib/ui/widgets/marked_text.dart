import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';

/// [text] with each of [ranges] marked, the one that starts at [now] more than the others. [composing] is what a
/// keyboard is still putting together, which stays underlined.
TextSpan markedSpan(
  Tone tone,
  String text,
  List<(int, int)> ranges, {
  TextStyle? style,
  int? now,
  TextRange composing = TextRange.empty,
}) {
  if (ranges.isEmpty) return TextSpan(text: text, style: style);
  final cuts = {
    0,
    text.length,
    for (final (a, b) in ranges) ...[a, b],
    if (composing.isValid) ...[composing.start, composing.end],
  }.where((c) => c >= 0 && c <= text.length).toList()..sort();
  var r = 0;
  final parts = <TextSpan>[];
  for (var i = 0; i + 1 < cuts.length; i++) {
    final from = cuts[i];
    while (r < ranges.length && ranges[r].$2 <= from) {
      r++;
    }
    final marked = r < ranges.length && ranges[r].$1 <= from;
    final swatch = !marked ? null : (ranges[r].$1 == now ? tone.markNow : tone.mark);
    final under = composing.isValid && from >= composing.start && from < composing.end;
    parts.add(
      TextSpan(
        text: text.substring(from, cuts[i + 1]),
        style: swatch == null && !under
            ? null
            : TextStyle(
                backgroundColor: swatch?.fill,
                color: swatch?.ink,
                decoration: under ? TextDecoration.underline : null,
              ),
      ),
    );
  }
  return TextSpan(style: style, children: parts);
}

/// What the find bar looks for, shared by every field of the open note.
class FindMarks {
  /// The matches in a text, in order; null while the bar is closed. A new function for each new search.
  List<(int, int)> Function(String text)? find;

  /// The match the person is at: its field and where it starts.
  (NoteText, int)? now;
}

/// The text of one field of a note, its matches marked.
class NoteText extends TextEditingController {
  final FindMarks marks;

  NoteText(this.marks, {super.text});

  (String, Object?)? _for;
  List<(int, int)> _ranges = const [];

  List<(int, int)> get ranges {
    final find = marks.find;
    if (find == null) return const [];
    if (_for != (text, find)) {
      _ranges = find(text);
      _for = (text, find);
    }
    return _ranges;
  }

  @override
  TextSpan buildTextSpan({required BuildContext context, TextStyle? style, required bool withComposing}) {
    final found = ranges;
    if (found.isEmpty) return super.buildTextSpan(context: context, style: style, withComposing: withComposing);
    final now = marks.now;
    return markedSpan(
      context.tone,
      text,
      found,
      style: style,
      now: now != null && now.$1 == this ? now.$2 : null,
      composing: withComposing && value.isComposingRangeValid ? value.composing : TextRange.empty,
    );
  }
}
