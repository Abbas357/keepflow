import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';

/// [span] with each of [ranges] of its text marked, the one that starts at [now] more than the others. The span is
/// flat, as a field or a card makes it, and keeps its own styles (bold, a link) under the mark.
TextSpan foundSpan(Tone tone, TextSpan span, List<(int, int)> ranges, {int? now}) {
  if (ranges.isEmpty) return span;
  final pieces = [if (span.text != null) TextSpan(text: span.text), ...?span.children?.cast<TextSpan>()];
  final parts = <TextSpan>[];
  var r = 0;
  var at = 0;
  for (final piece in pieces) {
    final text = piece.text ?? '';
    final end = at + text.length;
    var from = at;
    while (from < end) {
      while (r < ranges.length && ranges[r].$2 <= from) {
        r++;
      }
      final marked = r < ranges.length && ranges[r].$1 <= from;
      final next = r == ranges.length ? end : (marked ? ranges[r].$2 : ranges[r].$1);
      final to = next < end ? next : end;
      final swatch = !marked ? null : (ranges[r].$1 == now ? tone.markNow : tone.mark);
      parts.add(
        TextSpan(
          text: text.substring(from - at, to - at),
          style: swatch == null
              ? piece.style
              : (piece.style ?? const TextStyle()).copyWith(
                  backgroundColor: swatch.fill,
                  color: swatch.ink,
                  decorationColor: swatch.ink,
                ),
        ),
      );
      from = to;
    }
    at = end;
  }
  return TextSpan(style: span.style, children: parts);
}

/// What the find bar looks for, shared by every field of the open note.
class FindMarks {
  /// The matches in a text, in order; null while the bar is closed. A new function for each new search.
  List<(int, int)> Function(String text)? find;

  /// The match the person is at: its field and where it starts.
  (FoundText, int)? now;
}

/// A field of a note that marks what the find bar finds in it, over whatever else it shows.
mixin FoundText on TextEditingController {
  FindMarks? get finding;

  (String, Object?)? _for;
  List<(int, int)> _ranges = const [];

  List<(int, int)> get ranges {
    final find = finding?.find;
    if (find == null) return const [];
    if (_for != (text, find)) {
      _ranges = find(text);
      _for = (text, find);
    }
    return _ranges;
  }

  TextSpan withFound(BuildContext context, TextSpan span) {
    final now = finding?.now;
    return foundSpan(context.tone, span, ranges, now: now != null && now.$1 == this ? now.$2 : null);
  }
}

/// The title's field.
class TitleText extends TextEditingController with FoundText {
  @override
  final FindMarks finding;

  TitleText(this.finding);

  @override
  TextSpan buildTextSpan({required BuildContext context, TextStyle? style, required bool withComposing}) =>
      withFound(context, super.buildTextSpan(context: context, style: style, withComposing: withComposing));
}
