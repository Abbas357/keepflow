import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/routing/app_router.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/responsive.dart';
import '../../core/utils/text_direction.dart';
import '../../data/models/models.dart';
import '../../data/repositories/version_repository.dart';
import '../../services/files.dart';
import '../../state/app_controller.dart';
import '../../state/marked_text.dart';
import '../../state/note_writers.dart';
import '../../state/versions.dart';
import '../lock/private_gate.dart';
import '../widgets/common.dart';
import 'marked_field.dart';

/// What a note said before each change: the versions, the newest first, and the one chosen with what changed
/// since. Pops true when a version was put back.
class HistoryPage extends StatefulWidget {
  final String noteId;

  const HistoryPage({super.key, required this.noteId});

  @override
  State<HistoryPage> createState() => _HistoryPageState();
}

class _HistoryPageState extends State<HistoryPage> {
  late final AppController _app = context.read<AppController>();
  late final Files? _files = context.read<Files?>();

  Note? _note;
  List<VersionHead> _heads = const [];
  Map<String, String> _names = const {};
  bool _loaded = false;
  int _arrivals = 0;

  String? _open;
  NoteVersion? _version;
  Map<String, NoteFile> _kept = const {};
  (String, List<VersionLine>) _now = ('', const []);
  bool _changes = true;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _arrivals = _app.arrivals;
    _app.addListener(_onApp);
    unawaited(_load());
  }

  @override
  void dispose() {
    _app.removeListener(_onApp);
    _app.lock.telling.remove(this);
    super.dispose();
  }

  /// Private, and private notes are closed.
  bool get _shut => (_note?.private ?? false) && !_app.lock.open;
  bool _wasShut = false;

  void _onApp() {
    if (_shut != _wasShut) setState(() => _wasShut = _shut);
    if (_app.arrivals == _arrivals) return;
    _arrivals = _app.arrivals;
    unawaited(_load());
  }

  Future<void> _load() async {
    final note = await _app.notes.note(widget.noteId);
    if (!mounted) return;
    if (note == null || note.deletedAt != null) return _leave();
    final heads = await _app.notes.versions.ofNote(note.id);
    final names = await _app.namesIn(note.accountId);
    if (!mounted) return;
    setState(() {
      _note = note;
      _heads = heads;
      _names = names;
      _loaded = true;
      _wasShut = _shut;
    });
    final open = _open;
    if (open != null && heads.any((h) => h.id == open)) {
      await _show(open);
    } else if (heads.isNotEmpty && context.isDesktop) {
      await _show(heads.first.id);
    } else if (open != null) {
      setState(() => _open = _version = null);
    }
  }

  Future<void> _show(String id) async {
    setState(() => _open = id);
    final v = await _app.notes.versions.find(id);
    if (v == null || !mounted || _open != id) return;
    final kept = await _app.filesOf(v);
    final now = await _app.noteNow(v.noteId);
    if (!mounted || _open != id) return;
    setState(() {
      _version = v;
      _kept = kept;
      _now = now;
    });
  }

  bool get _canPutBack =>
      _note != null && _note!.trashedAt == null && (_app.tree.account(_note!.accountId)?.canEdit ?? false);

  /// What an entry is: whose change it was kept before, or whose words lost.
  String _what(String madeBy, String reason) {
    final name = _names[madeBy];
    final you = name == 'You';
    return switch (reason) {
      VersionReason.conflict =>
        you
            ? 'Your words, which lost to a later change'
            : name != null
            ? 'Words of $name, which lost to a later change'
            : 'Words that lost to a later change',
      VersionReason.restore =>
        you
            ? 'Before you put a version back'
            : name != null
            ? 'Before $name put a version back'
            : 'Before a version was put back',
      VersionReason.import => 'Before an import',
      _ =>
        you
            ? 'Before your change'
            : name != null
            ? 'Before a change by $name'
            : 'Before a change',
    };
  }

  Future<void> _copy() async {
    final v = _version;
    if (v == null) return;
    final blocks = [for (final (k, l) in v.lines.indexed) l.toBlock(v.accountId, v.noteId, k)];
    final files = {
      for (final (k, l) in v.lines.indexed) blocks[k].id: ?_kept[l.file],
    };
    try {
      await Clipboard.setData(ClipboardData(text: noteToPlainText(v.title, blocks, files)));
    } on Object {
      // A browser may refuse the clipboard.
      if (mounted) toast(context, 'It could not be copied. Allow the clipboard for this page and try again.');
      return;
    }
    if (mounted) toast(context, 'Version copied');
  }

  /// No question first: what the note says now is kept as an entry, and Undo is offered at once.
  Future<void> _putBack() async {
    final v = _version;
    if (v == null || _busy) return;
    _busy = true;
    final done = await _app.putVersionBack(v.id);
    _busy = false;
    if (!mounted) return;
    if (!done) return toast(context, 'The note already says this.');
    final app = _app;
    final noteId = v.noteId;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: const Text('Version put back'),
          duration: const Duration(seconds: 6),
          action: SnackBarAction(
            label: 'Undo',
            onPressed: () async {
              final last = (await app.notes.versions.ofNote(noteId)).where((h) => h.reason == VersionReason.restore);
              if (last.isNotEmpty) await app.putVersionBack(last.first.id);
            },
          ),
        ),
      );
    _leave(true);
  }

  /// Back to where it was opened from; to Home when it was opened by its address.
  void _leave([bool? changed]) => context.canPop() ? context.pop(changed) : context.go(Routes.home);

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final tone = context.tone;
    // Beside the menu there is room for the list and a version side by side only on a wide screen.
    final wide = context.isDesktop;
    final note = _note;
    final title = (note?.title ?? '').trim();
    final reading = _open != null && !wide;
    if (note?.private ?? false) _app.lock.telling.add(this);
    if (_shut) {
      return Scaffold(
        appBar: AppBar(title: const Text('History')),
        body: PrivateGate(note: note!, ask: true),
      );
    }

    final list = !_loaded
        ? const Center(child: CircularProgressIndicator())
        : _heads.isEmpty
        ? const EmptyState(
            icon: Icons.history_rounded,
            title: 'No earlier versions yet',
            message: 'When this note is changed, what it said before is kept here.',
          )
        : ListView.builder(
            padding: const EdgeInsets.symmetric(vertical: 8).clearOfSystemBars(context),
            itemCount: _heads.length + 1,
            itemBuilder: (context, i) {
              if (i == _heads.length) {
                return Padding(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
                  child: Text(
                    'Up to ${Keeping.most} versions are kept for a note: all of the last day, then one a day for a '
                    'month, then one a week for a year.',
                    style: t.bodySmall?.copyWith(color: tone.muted),
                  ),
                );
              }
              final h = _heads[i];
              return _Entry(
                when: Fmt.due(h.madeAt),
                what: _what(h.madeBy, h.reason),
                conflict: h.reason == VersionReason.conflict,
                selected: wide && h.id == _open,
                first: i == 0,
                last: i == _heads.length - 1,
                onTap: () => unawaited(_show(h.id)),
              );
            },
          );

    final v = _version;
    final view = v == null || v.id != _open
        ? Center(
            child: _open == null
                ? Text('Choose a version to read it', style: t.bodyMedium?.copyWith(color: tone.muted))
                : const CircularProgressIndicator(),
          )
        : _VersionView(
            key: ValueKey(v.id),
            version: v,
            when: Fmt.due(v.madeAt),
            what: _what(v.madeBy, v.reason),
            now: _now,
            kept: _kept,
            files: _files,
            changes: _changes,
            onChanges: (on) => setState(() => _changes = on),
            onCopy: _copy,
            onPutBack: _canPutBack ? _putBack : null,
          );

    return PopScope(
      canPop: !reading,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && reading) setState(() => _open = _version = null);
      },
      child: Scaffold(
        appBar: AppBar(
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('History'),
              Text(
                title.isEmpty ? 'Untitled note' : title,
                style: t.bodySmall?.copyWith(color: tone.muted),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
        body: wide
            ? Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(width: 340, child: list),
                  VerticalDivider(width: 1, color: tone.hairline),
                  Expanded(child: view),
                ],
              )
            : (reading ? view : list),
      ),
    );
  }
}

/// One version in the list: a dot on a line of time, when it was kept, and what it is.
class _Entry extends StatelessWidget {
  final String when;
  final String what;
  final bool conflict;
  final bool selected;
  final bool first;
  final bool last;
  final VoidCallback onTap;

  const _Entry({
    required this.when,
    required this.what,
    required this.conflict,
    required this.selected,
    required this.first,
    required this.last,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final tone = context.tone;
    final dot = conflict ? tone.late : scheme.primary;
    Widget rail(bool shown) => Expanded(
      child: Container(width: 2, color: shown ? tone.hairline : Colors.transparent),
    );
    return Material(
      color: selected ? scheme.primary.withValues(alpha: 0.1) : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(width: 20),
              Column(
                children: [
                  rail(!first),
                  Container(
                    width: 12,
                    height: 12,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: selected ? dot : Colors.transparent,
                      border: Border.all(color: dot, width: 2),
                    ),
                  ),
                  rail(!last),
                ],
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(when, style: t.titleSmall?.copyWith(fontWeight: FontWeight.w600)),
                      const SizedBox(height: 2),
                      Text(what, style: t.bodySmall?.copyWith(color: tone.muted)),
                      if (conflict) ...[const SizedBox(height: 6), const _ConflictMark()],
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 16),
            ],
          ),
        ),
      ),
    );
  }
}

class _ConflictMark extends StatelessWidget {
  const _ConflictMark();

  @override
  Widget build(BuildContext context) {
    final s = context.tone.removed;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: s.fill, borderRadius: BorderRadius.circular(6)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.call_split_rounded, size: 14, color: s.ink),
          const SizedBox(width: 4),
          Text(
            'Conflict',
            style: Theme.of(context).textTheme.labelSmall?.copyWith(color: s.ink, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }
}

/// A version, read only: as it was, or with what changed since marked in it.
class _VersionView extends StatelessWidget {
  final NoteVersion version;
  final String when;
  final String what;
  final (String, List<VersionLine>) now;
  final Map<String, NoteFile> kept;
  final Files? files;
  final bool changes;
  final ValueChanged<bool> onChanges;
  final VoidCallback onCopy;
  final VoidCallback? onPutBack;

  const _VersionView({
    super.key,
    required this.version,
    required this.when,
    required this.what,
    required this.now,
    required this.kept,
    required this.files,
    required this.changes,
    required this.onChanges,
    required this.onCopy,
    required this.onPutBack,
  });

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final tone = context.tone;
    final v = version;
    final fallback = Directionality.of(context);

    final compared = lineChanges(v.lines, now.$2);
    final titleRuns = v.title == now.$1 ? const <WordRun>[] : wordChanges(v.title, now.$1);
    final differs = titleRuns.isNotEmpty || compared.any((c) => c.change != Change.same);
    final shown = changes ? compared : [for (final l in v.lines) LineChange(Change.same, was: l, now: l)];
    final numbers = BlockKind.numbers([
      for (final c in shown) ((c.was ?? c.now!).kind, (c.was ?? c.now!).indent),
    ]);

    TextSpan runs(List<WordRun> words, TextStyle? base) => TextSpan(
      style: base,
      children: [
        for (final w in words)
          TextSpan(
            text: w.text,
            style: switch (w.change) {
              Change.added => TextStyle(
                backgroundColor: tone.added.fill,
                color: tone.added.ink,
                decoration: TextDecoration.underline,
                decorationColor: tone.added.ink,
              ),
              Change.removed => TextStyle(
                backgroundColor: tone.removed.fill,
                color: tone.removed.ink,
                decoration: TextDecoration.lineThrough,
                decorationColor: tone.removed.ink,
              ),
              _ => null,
            },
          ),
      ],
    );

    final titleStyle = t.titleLarge?.copyWith(fontWeight: FontWeight.w600);
    final title = v.title.isEmpty && (!changes || titleRuns.isEmpty)
        ? null
        : Text.rich(
            changes && titleRuns.isNotEmpty ? runs(titleRuns, titleStyle) : TextSpan(text: v.title, style: titleStyle),
            textDirection: directionOf(v.title.isEmpty ? now.$1 : v.title, fallback),
          );

    var direction = directionOf(v.title, fallback);
    final lines = <Widget>[];
    for (final (k, c) in shown.indexed) {
      final l = c.was ?? c.now!;
      direction = directionOf(l.text, direction);
      lines.add(
        _VersionLine(
          line: l,
          change: c.change,
          span: c.words.isNotEmpty
              ? (base) => runs(c.words, base)
              : (base) => markedSpan(MarkedText.parse(l.text, l.marks), base, link: scheme.primary),
          since: c.since,
          number: numbers[k],
          direction: direction,
          file: kept[l.file],
          files: files,
        ),
      );
    }

    final actions = Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Tooltip(
          message: 'Mark what the note has got and lost since this version',
          child: InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () => onChanges(!changes),
            child: Padding(
              padding: const EdgeInsetsDirectional.only(start: 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('Show changes', style: t.labelLarge),
                  const SizedBox(width: 4),
                  Switch(value: changes, onChanged: onChanges),
                ],
              ),
            ),
          ),
        ),
        Tooltip(
          message: 'Copy this version as plain text',
          child: OutlinedButton.icon(
            onPressed: onCopy,
            icon: const Icon(Icons.copy_rounded, size: 18),
            label: const Text('Copy'),
          ),
        ),
        if (onPutBack != null)
          Tooltip(
            message: 'The note says this again. What it says now is kept in History.',
            child: FilledButton.icon(
              onPressed: onPutBack,
              icon: const Icon(Icons.restore_rounded, size: 18),
              label: const Text('Put this version back'),
            ),
          ),
      ],
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 12),
          decoration: BoxDecoration(border: Border(bottom: BorderSide(color: tone.hairline))),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Flexible(child: Text(when, style: t.titleMedium?.copyWith(fontWeight: FontWeight.w600))),
                  if (v.isConflict) ...[const SizedBox(width: 10), const _ConflictMark()],
                ],
              ),
              const SizedBox(height: 2),
              Text(what, style: t.bodyMedium?.copyWith(color: tone.muted)),
              const SizedBox(height: 10),
              actions,
            ],
          ),
        ),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 48).clearOfSystemBars(context),
            child: MaxWidth(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (changes)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 14),
                      child: differs
                          ? Wrap(
                              spacing: 16,
                              runSpacing: 6,
                              children: [
                                _Legend(swatch: tone.removed, mark: '−', label: 'Here then, gone since'),
                                _Legend(swatch: tone.added, mark: '+', label: 'Not here then, added since'),
                              ],
                            )
                          : Text(
                              'The note says the same now.',
                              style: t.bodyMedium?.copyWith(color: tone.muted),
                            ),
                    ),
                  ?title,
                  if (title != null) const SizedBox(height: 10),
                  ...lines,
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _Legend extends StatelessWidget {
  final Swatch swatch;
  final String mark;
  final String label;

  const _Legend({required this.swatch, required this.mark, required this.label});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 20,
          height: 20,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: swatch.fill, borderRadius: BorderRadius.circular(5)),
          child: Text(mark, style: t.labelLarge?.copyWith(color: swatch.ink, fontWeight: FontWeight.w700, height: 1)),
        ),
        const SizedBox(width: 8),
        Text(label, style: t.bodySmall?.copyWith(color: context.tone.muted)),
      ],
    );
  }
}

/// One line of a version as the note shows it, which nothing here can change.
class _VersionLine extends StatelessWidget {
  final VersionLine line;
  final Change change;
  final TextSpan Function(TextStyle? base) span;

  /// What else differs in the note now: a tick, the kind of line, its depth or its style.
  final String since;
  final int number;
  final TextDirection direction;

  /// Null where the line is no file, or where its file is gone for good.
  final NoteFile? file;
  final Files? files;

  const _VersionLine({
    required this.line,
    required this.change,
    required this.span,
    this.since = '',
    required this.number,
    required this.direction,
    required this.file,
    required this.files,
  });

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final tone = context.tone;
    final l = line;
    final swatch = switch (change) {
      Change.added => tone.added,
      Change.removed => tone.removed,
      _ => null,
    };
    final ink = swatch?.ink ?? Theme.of(context).colorScheme.onSurface;
    final body = t.bodyLarge?.copyWith(height: 1.45, color: ink);
    final ticked = l.kind == BlockKind.check && l.checked;
    final style = switch (l.kind) {
      BlockKind.h1 => body?.copyWith(fontSize: 22, fontWeight: FontWeight.w700, height: 1.3),
      BlockKind.h2 => body?.copyWith(fontSize: 18.5, fontWeight: FontWeight.w700, height: 1.35),
      _ => ticked ? body?.copyWith(color: ink.withValues(alpha: 0.6), decoration: TextDecoration.lineThrough) : body,
    };
    final lead = switch (l.kind) {
      BlockKind.check => Padding(
        padding: const EdgeInsets.only(top: 3),
        child: Icon(
          ticked ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded,
          size: 20,
          color: ink.withValues(alpha: 0.7),
        ),
      ),
      BlockKind.bullet => Text('•', style: style),
      BlockKind.number => Text(
        '$number.',
        style: style?.copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
      ),
      _ => null,
    };
    final words = l.text.isEmpty && !l.isAttached
        ? Text(' ', style: style)
        : Text.rich(span(style), textDirection: directionOf(l.text, direction));
    final content = l.isAttached
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _Attached(kind: l.kind, file: file, files: files),
              if (l.text.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: words),
            ],
          )
        : words;
    final depth = BlockKind.listed(l.kind) ? l.indent.clamp(0, BlockKind.maxIndent) : 0;
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 1),
      padding: EdgeInsetsDirectional.only(start: 4, end: 8, top: BlockKind.heading(l.kind) ? 6 : 2, bottom: 2),
      decoration: BoxDecoration(color: swatch?.fill, borderRadius: BorderRadius.circular(6)),
      child: Directionality(
        textDirection: directionOf(l.text, direction),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 18,
              child: swatch == null
                  ? null
                  : Tooltip(
                      message: change == Change.added ? 'Added since this version' : 'Gone since this version',
                      child: Text(
                        change == Change.added ? '+' : '−',
                        style: body?.copyWith(fontWeight: FontWeight.w700),
                      ),
                    ),
            ),
            SizedBox(width: 28.0 * depth),
            if (lead != null) ...[lead, const SizedBox(width: 10)],
            Expanded(child: content),
            if (since.isNotEmpty)
              Container(
                margin: const EdgeInsetsDirectional.only(start: 10, top: 2),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  border: Border.all(color: tone.hairline),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(since, style: t.labelSmall?.copyWith(color: tone.muted)),
              ),
          ],
        ),
      ),
    );
  }
}

/// A picture, a video or a file of a version: shown if it is still kept, else a line that says it is gone.
class _Attached extends StatelessWidget {
  final String kind;
  final NoteFile? file;
  final Files? files;

  const _Attached({required this.kind, required this.file, required this.files});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final tone = context.tone;
    final f = file;
    final what = switch (kind) {
      BlockKind.image => 'picture',
      BlockKind.video => 'video',
      _ => 'file',
    };
    Widget box(IconData icon, String text, {String? more}) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        border: Border.all(color: tone.hairline),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 20, color: tone.muted),
          const SizedBox(width: 10),
          Flexible(child: Text(text, style: t.bodyMedium, overflow: TextOverflow.ellipsis)),
          if (more != null) ...[const SizedBox(width: 10), Text(more, style: t.bodySmall?.copyWith(color: tone.muted))],
        ],
      ),
    );
    if (f == null) return box(Icons.hide_image_outlined, 'This $what is gone');
    final store = files;
    if (f.isPicture && store != null) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 220, maxWidth: 360),
          child: Image(
            image: StoredPicture(store, f.id, small: true),
            fit: BoxFit.cover,
            gaplessPlayback: true,
            semanticLabel: f.name,
            errorBuilder: (context, _, _) => box(Icons.image_outlined, f.name.isEmpty ? 'Picture' : f.name),
          ),
        ),
      );
    }
    return box(
      switch (kind) {
        BlockKind.image => Icons.image_outlined,
        BlockKind.video => Icons.movie_outlined,
        _ => Icons.insert_drive_file_outlined,
      },
      f.name.isEmpty ? 'A $what' : f.name,
      more: Fmt.size(f.bytes),
    );
  }
}
