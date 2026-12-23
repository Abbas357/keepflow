import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/routing/app_router.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/responsive.dart';
import '../../core/utils/text_direction.dart';
import '../../data/models/models.dart';
import '../../data/repositories/link_repository.dart';
import '../../services/capture.dart';
import '../../services/capture_io.dart' if (dart.library.js_interop) '../../services/capture_web.dart';
import '../../services/files.dart';
import '../../state/app_controller.dart';
import '../../state/note_doc.dart';
import '../../state/shared_words.dart';
import '../navigation/app_menu.dart' show BrandMark;
import '../notes/link_picker.dart' show NoteRow;
import '../notes/note_actions.dart' show pickPlace, plural;

/// What another app shared: into a new note, or at the end of one there is. It stands alone, without the app around
/// it, and on a phone the app that shared shows again after Save.
class CapturePage extends StatefulWidget {
  const CapturePage({super.key});

  @override
  State<CapturePage> createState() => _CapturePageState();
}

class _CapturePageState extends State<CapturePage> {
  late final AppController _app = context.read<AppController>();
  final _find = TextEditingController();
  bool _reading = true;
  Shared? _shared;
  SharedWords? _words;
  Place? _to;
  bool _add = false;
  LinkedNote? _note;
  LinkPicks? _picks;
  bool _saving = false;

  /// One more was shared before this one was saved: it is read after.
  bool _again = false;
  String? _problem;

  @override
  void initState() {
    super.initState();
    sharedAgain.addListener(_read);
    unawaited(_read());
    unawaited(_readNotes());
  }

  @override
  void dispose() {
    sharedAgain.removeListener(_read);
    _find.dispose();
    super.dispose();
  }

  Future<void> _read() async {
    // Also while a save that failed waits for another try.
    if (_saving || _problem != null) {
      _again = true;
      return;
    }
    if (!_reading) setState(() => _reading = true);
    final shared = await takeShared();
    if (!mounted) return;
    setState(() {
      _reading = false;
      _shared = shared;
      _words = shared?.words;
      _problem = null;
    });
  }

  Future<void> _readNotes() async {
    final all = await _app.notes.links.all(accounts: [
      for (final a in _app.tree.tops)
        if (a.canEdit) a.id,
    ]);
    if (!mounted) return;
    setState(() => _picks = LinkPicks([
      for (final n in all)
        if (!n.private) n,
    ]));
  }

  bool get _empty {
    final (shared, words) = (_shared, _words);
    return shared == null ||
        words == null ||
        words.title.isEmpty && words.lines.isEmpty && shared.files.isEmpty && shared.lost == 0;
  }

  Place? get _place => _to ?? _app.newNotePlace;

  Future<void> _pickPlace() async {
    final to = await pickPlace(context, title: 'Save in', places: _app.writablePlaces(), current: _place);
    if (to != null && mounted) setState(() => _to = to);
  }

  Future<void> _save() async {
    final shared = _shared;
    final note = _add ? _note : null;
    final place = _place;
    if (shared == null || _saving || (_add ? note == null : place == null)) return;
    setState(() {
      _saving = true;
      _problem = null;
    });
    try {
      final (id, lost) = await saveShared(_app, context.read<Files>(), shared, to: place, noteId: note?.id);
      final where = note == null ? 'in "${_app.tree.name(place!)}"' : 'in "${note.title}"';
      await _leave(
        lost == 0 ? 'Saved $where' : 'Saved $where, without ${plural(lost, 'file')} that could not be taken',
        note: id,
      );
    } on LimitProblem catch (p) {
      _problem = p.message;
    } on FileProblem catch (p) {
      _problem = p.message;
    } on Object catch (e) {
      debugPrint('KeepFlow: what was shared was not saved (${e.runtimeType})');
      _problem = 'It could not be saved. Try again.';
    }
    if (mounted) setState(() => _saving = false);
  }

  /// Closes the sheet: back to the app that shared, or, in a browser, into the note that was made.
  Future<void> _leave(String? message, {String? note}) async {
    final router = GoRouter.of(context);
    final messenger = ScaffoldMessenger.of(context);
    await forgetShared();
    if (_again && mounted) {
      setState(() {
        _again = _saving = _add = false;
        _note = _problem = null;
      });
      if (message != null) messenger.showSnackBar(SnackBar(content: Text(message)));
      return _read();
    }
    final went = await backToSharer(message);
    if (went && router.canPop()) return router.pop();
    final at = note == null ? null : (await _app.notes.note(note))?.place;
    router.go(went || at == null ? Routes.home : Routes.place(at, note: note));
    if (!went && message != null) messenger.showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final phone = context.isPhone;
    final scheme = Theme.of(context).colorScheme;
    final sheet = Material(
      color: scheme.surface,
      elevation: 2,
      clipBehavior: Clip.antiAlias,
      borderRadius: phone ? const BorderRadius.vertical(top: Radius.circular(24)) : BorderRadius.circular(20),
      child: SafeArea(
        top: false,
        child: Padding(padding: const EdgeInsets.fromLTRB(20, 16, 20, 16), child: _body(context)),
      ),
    );
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && !_saving) unawaited(_leave(null));
      },
      child: Scaffold(
        backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        body: Align(
          alignment: phone ? Alignment.bottomCenter : Alignment.center,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: 520, maxHeight: MediaQuery.sizeOf(context).height * 0.92),
            child: sheet,
          ),
        ),
      ),
    );
  }

  Widget _body(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final muted = context.tone.muted;
    final place = _place;
    final cancel = TextButton(onPressed: _saving ? null : () => _leave(null), child: Text(_empty ? 'Close' : 'Cancel'));
    final head = Row(
      children: [
        const BrandMark(size: 26),
        const SizedBox(width: 10),
        Expanded(child: Text('Save to KeepFlow', style: t.titleLarge)),
      ],
    );
    if (_reading || _empty || place == null) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          head,
          const SizedBox(height: 20),
          if (_reading)
            const Center(child: CircularProgressIndicator())
          else
            Text(
              place == null
                  ? 'There is no category here you can write in.'
                  : 'There is nothing here to save. Share something from another app.',
            ),
          const SizedBox(height: 16),
          Align(alignment: AlignmentDirectional.centerEnd, child: cancel),
        ],
      );
    }
    final ready = !_saving && (!_add || _note != null);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        head,
        const SizedBox(height: 12),
        Flexible(
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _Preview(shared: _shared!, words: _words!),
                const SizedBox(height: 14),
                SegmentedButton<bool>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: false, icon: Icon(Icons.edit_outlined), label: Text('New note')),
                    ButtonSegment(value: true, icon: Icon(Icons.playlist_add_rounded), label: Text('Add to a note')),
                  ],
                  selected: {_add},
                  onSelectionChanged: _saving ? null : (s) => setState(() => _add = s.single),
                ),
                const SizedBox(height: 8),
                if (_add)
                  ..._notes(context)
                else
                  ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                    leading: const Icon(Icons.folder_outlined),
                    title: Text(NoteRow.where(_app, place), maxLines: 2, overflow: TextOverflow.ellipsis),
                    subtitle: const Text('Category'),
                    trailing: const Icon(Icons.expand_more_rounded),
                    onTap: _saving ? null : _pickPlace,
                  ),
              ],
            ),
          ),
        ),
        if (_problem != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(_problem!, style: t.bodyMedium?.copyWith(color: Theme.of(context).colorScheme.error)),
          )
        else if (_shared!.lost > 0)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              '${plural(_shared!.lost, 'file')} could not be read or is bigger than 50 MB.',
              style: t.bodySmall?.copyWith(color: muted),
            ),
          ),
        const SizedBox(height: 12),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            cancel,
            const SizedBox(width: 8),
            FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size(96, 44)),
              onPressed: ready ? _save : null,
              child: Text(_saving ? 'Saving' : 'Save'),
            ),
          ],
        ),
      ],
    );
  }

  List<Widget> _notes(BuildContext context) {
    final picks = _picks;
    if (picks == null) return const [SizedBox(height: 56)];
    final found = picks.of(_find.text, most: 5);
    return [
      TextField(
        controller: _find,
        enabled: !_saving,
        decoration: const InputDecoration(
          hintText: 'Find a note',
          prefixIcon: Icon(Icons.search_rounded),
          isDense: true,
        ),
        onChanged: (_) => setState(() => _note = null),
      ),
      const SizedBox(height: 6),
      if (found.isEmpty)
        Padding(
          padding: const EdgeInsets.all(12),
          child: Text(
            picks.all.isEmpty ? 'There is no note to add to yet.' : 'No note with that title.',
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: context.tone.muted),
          ),
        ),
      for (final n in found)
        ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: Semantics(
            selected: _note?.id == n.id,
            child: NoteRow(
              note: n,
              chosen: _note?.id == n.id,
              onTap: () => _saving ? null : setState(() => _note = n),
            ),
          ),
        ),
    ];
  }
}

class _Preview extends StatelessWidget {
  final Shared shared;
  final SharedWords words;

  const _Preview({required this.shared, required this.words});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final fallback = Directionality.of(context);
    final text = words.lines.take(6).join('\n');
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: context.tone.canvas,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: context.tone.hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (words.title.isNotEmpty)
            Text(
              words.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textDirection: directionOf(words.title, fallback),
              style: t.titleMedium,
            ),
          if (words.title.isNotEmpty && text.isNotEmpty) const SizedBox(height: 4),
          if (text.isNotEmpty)
            Text(
              text,
              maxLines: 6,
              overflow: TextOverflow.ellipsis,
              textDirection: directionOf(text, fallback),
              style: t.bodyMedium,
            ),
          if (shared.files.isNotEmpty)
            Padding(
              padding: EdgeInsets.only(top: words.title.isEmpty && text.isEmpty ? 0 : 8),
              child: Row(
                children: [
                  Icon(Icons.image_outlined, size: 18, color: context.tone.muted),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      shared.files.length == 1 ? shared.files.single.name : plural(shared.files.length, 'picture'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: t.bodyMedium,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
