import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/utils/text_direction.dart';
import '../../state/marked_text.dart';
import '../widgets/common.dart';
import '../widgets/found_text.dart';

/// Cmd on Apple's systems, Ctrl elsewhere: the key the formatting shortcuts are held with.
bool get appleKeys => defaultTargetPlatform == TargetPlatform.macOS || defaultTargetPlatform == TargetPlatform.iOS;

String get modKey => appleKeys ? 'Cmd' : 'Ctrl';

bool get modPressed =>
    appleKeys ? HardwareKeyboard.instance.isMetaPressed : HardwareKeyboard.instance.isControlPressed;

/// A link in a line as it shows: a mark with its address, or an address written in the words. Offsets are code
/// units.
class LinkHit {
  final int start;
  final int end;
  final String url;

  /// Kept in the line's marks, so it can be removed; an address written in the words cannot.
  final bool stored;

  /// To another note: [url] is its id, and [state] its [LinkState].
  final bool note;
  final String? state;

  const LinkHit(this.start, this.end, this.url, {required this.stored, this.note = false, this.state});

  @override
  bool operator ==(Object other) =>
      other is LinkHit && other.start == start && other.end == end && other.url == url && other.stored == stored && other.note == note && other.state == state;

  @override
  int get hashCode => Object.hash(start, end, url, stored, note, state);
}

/// Every link in [m]: its marks, then the addresses written in it that no mark covers.
List<LinkHit> linksIn(MarkedText m) {
  final stored = [
    for (final x in m.noteLinks)
      LinkHit(m.utf16(x.start), m.utf16(x.end), x.url!, stored: true, note: true, state: x.state),
    for (final x in m.marks)
      if (x.kind == MarkKind.link && x.url != null) LinkHit(m.utf16(x.start), m.utf16(x.end), x.url!, stored: true),
  ];
  return [
    ...stored,
    for (final w in findLinks(m.text))
      if (!stored.any((s) => s.start < w.end && w.start < s.end)) LinkHit(w.start, w.end, w.url, stored: false),
  ];
}

/// [base] made heavier for bold: a heading that is bold already goes heavier still.
FontWeight _heavier(FontWeight? base) => (base?.value ?? 400) >= 600 ? FontWeight.w800 : FontWeight.w700;

/// [m] as styled text on [base]: its marks, the addresses written in it as links, and [composing] (the word an
/// input method is still making) underlined.
TextSpan markedSpan(MarkedText m, TextStyle? base, {required Color link, TextRange composing = TextRange.empty}) {
  final text = m.text;
  final links = linksIn(m);
  final shownMarks = [
    for (final x in m.marks)
      if (MarkKind.styles.contains(x.kind)) (m.utf16(x.start), m.utf16(x.end), x.kind),
  ];
  final typing = composing.isValid && !composing.isCollapsed && composing.end <= text.length;
  if (shownMarks.isEmpty && links.isEmpty && !typing) return TextSpan(text: text, style: base);
  final cuts = <int>{
    0,
    text.length,
    for (final x in shownMarks) ...[x.$1, x.$2],
    for (final l in links) ...[l.start, l.end],
    if (typing) ...[composing.start, composing.end],
  }.where((c) => c >= 0 && c <= text.length).toList()..sort();
  final spans = <TextSpan>[];
  for (var c = 0; c < cuts.length - 1; c++) {
    final a = cuts[c];
    final b = cuts[c + 1];
    final kinds = {
      for (final x in shownMarks)
        if (x.$1 <= a && b <= x.$2) x.$3,
    };
    final hit = links.where((l) => l.start <= a && b <= l.end).firstOrNull;
    final linked = hit != null && hit.state == null;
    // A note that cannot be opened: struck through when it is gone or in the trash.
    final dull = hit?.state != null;
    final decorations = [
      if (base?.decoration case final d? when d != TextDecoration.none) d,
      if (kinds.contains(MarkKind.underline) || linked && !hit.note || (typing && composing.start <= a && b <= composing.end))
        TextDecoration.underline,
      if (kinds.contains(MarkKind.strike) || dull && hit!.state != LinkState.closed) TextDecoration.lineThrough,
    ];
    final style = (base ?? const TextStyle()).copyWith(
      fontWeight: kinds.contains(MarkKind.bold)
          ? _heavier(base?.fontWeight)
          : linked && hit.note && (base?.fontWeight?.value ?? 400) < 500
          ? FontWeight.w500
          : null,
      fontStyle: kinds.contains(MarkKind.italic) || hit?.state == LinkState.closed ? FontStyle.italic : null,
      color: linked
          ? link
          : dull
          ? (base?.color ?? link).withValues(alpha: 0.92)
          : null,
      backgroundColor: linked && hit.note ? link.withValues(alpha: 0.1) : null,
      decoration: decorations.isEmpty ? null : TextDecoration.combine(decorations),
      decorationColor: linked ? link : null,
    );
    spans.add(TextSpan(text: text.substring(a, b), style: style));
  }
  return TextSpan(style: base, children: spans);
}

/// A field's controller that keeps the marks in step with the words, and shows them. What typing puts on is
/// taken where the cursor is put down: the marks it is inside of, or over all of a selection. Switched on or off
/// there, it stays so while the person types on.
class MarkedController extends TextEditingController with FoundText {
  @override
  final FindMarks? finding;
  MarkedText _marked;
  Set<String> _typing = const {};

  /// A style was switched since the cursor was put down: typing over a selection then takes only what was chosen.
  bool _chosen = false;
  bool _own = false;

  /// The last change typed: letters [start] to [end] became the third. For telling a paste from KeepFlow.
  (int, int, String)? lastEdit;

  Color link = Colors.blue;

  MarkedController(MarkedText m, {this.finding}) : _marked = m, super(text: m.text);

  MarkedText get marked {
    if (_marked.text != text) _marked = _marked.edit(text);
    return _marked;
  }

  Set<String> get typing => _typing;

  (int, int) get _letters {
    final sel = selection;
    final m = marked;
    if (!sel.isValid) return (m.length, m.length);
    return (m.letterOf(sel.start), m.letterOf(sel.end));
  }

  @override
  set value(TextEditingValue v) {
    if (_own) {
      super.value = v;
      return;
    }
    final old = super.value;
    if (v.text != old.text) {
      final now = marked;
      final (s, e, put) = now.diff(v.text, cursor: v.selection.isValid ? v.selection.end : null);
      // A browser moves the cursor by itself and can tell of it only with the next letter: typing then takes
      // what is where the letter went, not where the cursor was last seen.
      if (old.selection.isValid && (now.letterOf(old.selection.end) < s || now.letterOf(old.selection.start) > e)) {
        _typing = now.over(s, s);
        _chosen = false;
      }
      final on = e > s && !_chosen ? {..._typing, ...now.over(s, e)} : _typing;
      lastEdit = (s, e, put);
      final next = now.replace(s, e, put, on: on);
      _marked = next.text == v.text ? next : now.edit(v.text);
    } else if (v.selection != old.selection && v.selection.isValid) {
      final m = marked;
      _typing = m.over(m.letterOf(v.selection.start), m.letterOf(v.selection.end));
      _chosen = false;
    }
    super.value = v;
  }

  /// [m] shown as the note holds it, with [selection] (else the cursor where it was, kept inside the words). What
  /// typing puts on stays as it was.
  void show(MarkedText m, {TextSelection? selection}) {
    final at = this.selection;
    final sel =
        selection ??
        (at.isValid
            ? TextSelection(
                baseOffset: at.baseOffset.clamp(0, m.text.length),
                extentOffset: at.extentOffset.clamp(0, m.text.length),
              )
            : TextSelection.collapsed(offset: m.text.length));
    final next = TextEditingValue(text: m.text, selection: sel);
    _own = true;
    final same = super.value.text == next.text && super.value.selection == next.selection;
    _marked = m;
    if (same) {
      notifyListeners();
    } else {
      super.value = next;
    }
    _own = false;
  }

  /// The cursor put down by the note itself, after Enter or a button: what typing puts on stays.
  void place(TextSelection s) {
    _own = true;
    selection = s;
    _own = false;
  }

  /// Whether [kind] is on: over the whole selection, or for what is typed next.
  bool isOn(String kind) {
    final sel = selection;
    if (!sel.isValid || sel.isCollapsed) return _typing.contains(kind);
    final (a, b) = _letters;
    return marked.covers(kind, a, b);
  }

  /// [kind] switched over the selection, or for what is typed next when nothing is selected. Gives the marks
  /// after, or null when only what is typed next changed.
  MarkedText? toggle(String kind) {
    final sel = selection;
    if (!sel.isValid || sel.isCollapsed) {
      _typing = _typing.contains(kind) ? ({..._typing}..remove(kind)) : {..._typing, kind};
      _chosen = true;
      notifyListeners();
      return null;
    }
    final (a, b) = _letters;
    _marked = marked.toggle(kind, a, b);
    _typing = _marked.over(a, b);
    notifyListeners();
    return _marked;
  }

  @override
  TextSpan buildTextSpan({required BuildContext context, TextStyle? style, required bool withComposing}) {
    final composing = withComposing && value.isComposingRangeValid ? value.composing : TextRange.empty;
    return withFound(context, markedSpan(marked, style, link: link, composing: composing));
  }
}

/// Opens [url] outside the app, when it is an address KeepFlow opens.
Future<void> openLink(BuildContext context, String url) async {
  final uri = openableLink(url);
  if (uri == null) {
    toast(context, 'This link cannot be opened.');
    return;
  }
  final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
  if (!ok && context.mounted) toast(context, 'The link could not be opened.');
}

/// How an address shows: an email without "mailto:".
String shownAddress(String url) => url.startsWith('mailto:') ? url.substring(7) : url;

Future<void> copyAddress(BuildContext context, String url) async {
  await Clipboard.setData(ClipboardData(text: shownAddress(url)));
  if (context.mounted) toast(context, 'Address copied');
}

/// The address of a link, or the title of the note it is to, with Open, Copy and, for a link put on words, Remove.
class LinkCard extends StatelessWidget {
  final String url;
  final bool note;
  final VoidCallback? onOpen;
  final VoidCallback? onCopy;
  final VoidCallback? onRemove;

  const LinkCard({super.key, required this.url, this.note = false, this.onOpen, this.onCopy, this.onRemove});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    return Material(
      elevation: 3,
      color: scheme.surfaceContainerHigh,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 2, 2, 2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(note ? Icons.sticky_note_2_outlined : Icons.link_rounded, size: 18, color: scheme.primary),
            const SizedBox(width: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 260),
              child: Text(
                shownAddress(url),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textDirection: note ? directionOf(url, Directionality.of(context)) : TextDirection.ltr,
                style: t.bodyMedium,
              ),
            ),
            const SizedBox(width: 4),
            if (onOpen != null)
              IconButton(
                tooltip: 'Open',
                icon: Icon(note ? Icons.arrow_forward_rounded : Icons.open_in_new_rounded, size: 20),
                onPressed: onOpen,
              ),
            if (onCopy != null)
              IconButton(tooltip: 'Copy address', icon: const Icon(Icons.copy_rounded, size: 20), onPressed: onCopy),
            if (onRemove != null)
              IconButton(tooltip: 'Remove link', icon: const Icon(Icons.link_off_rounded, size: 20), onPressed: onRemove),
          ],
        ),
      ),
    );
  }
}

/// What the link dialog gives: an address (with words to put in, when nothing was selected), or the link taken
/// away.
class LinkChoice {
  final String? url;
  final String words;
  final bool remove;

  const LinkChoice.set(this.url, [this.words = '']) : remove = false;
  const LinkChoice.remove() : url = null, words = '', remove = true;
}

/// Asks for a link's address; [askWords] also asks for the words, when nothing is selected.
Future<LinkChoice?> askLink(BuildContext context, {String? current, required bool askWords}) {
  return showDialog<LinkChoice>(
    context: context,
    builder: (ctx) => _LinkDialog(current: current, askWords: askWords),
  );
}

class _LinkDialog extends StatefulWidget {
  final String? current;
  final bool askWords;

  const _LinkDialog({this.current, required this.askWords});

  @override
  State<_LinkDialog> createState() => _LinkDialogState();
}

class _LinkDialogState extends State<_LinkDialog> {
  late final _address = TextEditingController(text: widget.current == null ? '' : shownAddress(widget.current!));
  final _words = TextEditingController();
  String? _problem;

  @override
  void dispose() {
    _address.dispose();
    _words.dispose();
    super.dispose();
  }

  void _save() {
    final url = linkAddress(_address.text);
    if (url == null) {
      setState(() => _problem = 'Type a web address, an email or a phone number.');
      return;
    }
    final words = _words.text.trim();
    Navigator.pop(context, LinkChoice.set(url, words.isEmpty ? shownAddress(url) : words));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.current == null ? 'Add a link' : 'Edit link'),
      content: SizedBox(
        width: 400,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.askWords) ...[
              TextField(
                controller: _words,
                autofocus: true,
                decoration: const InputDecoration(labelText: 'Words to show'),
                textInputAction: TextInputAction.next,
              ),
              const SizedBox(height: 12),
            ],
            TextField(
              controller: _address,
              autofocus: !widget.askWords,
              keyboardType: TextInputType.url,
              autocorrect: false,
              decoration: InputDecoration(labelText: 'Address', hintText: 'example.com', errorText: _problem),
              onChanged: (_) {
                if (_problem != null) setState(() => _problem = null);
              },
              onSubmitted: (_) => _save(),
            ),
          ],
        ),
      ),
      actions: [
        if (widget.current != null)
          TextButton(onPressed: () => Navigator.pop(context, const LinkChoice.remove()), child: const Text('Remove link')),
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: _save, child: const Text('Save')),
      ],
    );
  }
}
