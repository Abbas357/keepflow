import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/routing/app_router.dart';
import '../../core/utils/responsive.dart';
import '../../data/models/models.dart';
import '../../state/app_controller.dart';
import '../lock/lock_actions.dart';
import '../widgets/common.dart';
import 'link_picker.dart' show NoteRow;
import 'note_actions.dart';

/// A new note with the words of [template], in [to], or where the template is.
Future<void> useTemplate(BuildContext context, Note template, {Place? to, String? over, int page = 1}) async {
  if (!await mayRead(context, template) || !context.mounted) return;
  final app = context.read<AppController>();
  final router = GoRouter.of(context);
  final id = await app.fromTemplate(template.id, to: to);
  final made = id == null ? null : await app.notes.note(id);
  if (made == null) {
    if (context.mounted) toast(context, 'There is no category here you can write in');
    return;
  }
  router.go(
    over != null
        ? Routes.withNotes(over, page: page, note: made.id)
        : Routes.place(made.place, page: made.place == to ? page : 1, note: made.id),
  );
}

/// Asks which template, then makes a new note of it: in [place], or, from Home, where the template is.
Future<void> newFromTemplate(BuildContext context, Place place, {String? over, int page = 1}) async {
  final app = context.read<AppController>();
  if (app.newNotePlace == null) return;
  Widget choice(BuildContext ctx) => _Choice(onPick: (n) => Navigator.of(ctx).pop(n));
  final chosen = context.isPhone
      ? await showModalBottomSheet<Note>(
          context: context,
          showDragHandle: true,
          isScrollControlled: true,
          builder: (ctx) => SafeArea(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.8),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                    child: Text('New from template', style: Theme.of(ctx).textTheme.titleMedium),
                  ),
                  Flexible(child: choice(ctx)),
                ],
              ),
            ),
          ),
        )
      : await showDialog<Note>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('New from template'),
            contentPadding: const EdgeInsets.symmetric(vertical: 8),
            content: SizedBox(width: 400, height: 360, child: choice(ctx)),
            actions: [TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Cancel'))],
          ),
        );
  if (chosen == null || !context.mounted) return;
  await useTemplate(
    context,
    chosen,
    to: !place.isHome && app.canWriteNotes(place) ? place : null,
    over: over,
    page: page,
  );
}

class _Choice extends StatefulWidget {
  final ValueChanged<Note> onPick;

  const _Choice({required this.onPick});

  @override
  State<_Choice> createState() => _ChoiceState();
}

class _ChoiceState extends State<_Choice> {
  late final AppController _app = context.read<AppController>();
  List<NoteItem>? _all;

  @override
  void initState() {
    super.initState();
    unawaited(_read());
  }

  Future<void> _read() async {
    final p = await _app.notes.templates();
    if (mounted) setState(() => _all = p.items);
  }

  @override
  Widget build(BuildContext context) {
    final all = _all;
    if (all == null) return const SizedBox(height: 120);
    if (all.isEmpty) return SizedBox(height: 340, child: NoTemplates(onAdded: _read));
    return ListView(
      shrinkWrap: true,
      children: [
        for (final i in all)
          NoteRow(
            note: (
              id: i.note.id,
              title: i.note.private ? 'Private note' : titleOf(i),
              place: i.note.place,
              private: i.note.private,
            ),
            icon: Icons.file_copy_outlined,
            onTap: () => widget.onPick(i.note),
          ),
      ],
    );
  }

  static String titleOf(NoteItem i) {
    final title = i.note.title.trim();
    return title.isEmpty ? 'Untitled' : title;
  }
}

/// Where there is no template yet: what one is, and the four KeepFlow offers.
class NoTemplates extends StatefulWidget {
  final VoidCallback? onAdded;

  const NoTemplates({super.key, this.onAdded});

  @override
  State<NoTemplates> createState() => _NoTemplatesState();
}

class _NoTemplatesState extends State<NoTemplates> {
  bool _adding = false;

  Future<void> _add() async {
    setState(() => _adding = true);
    await context.read<AppController>().addStarterTemplates();
    if (!mounted) return;
    setState(() => _adding = false);
    widget.onAdded?.call();
  }

  @override
  Widget build(BuildContext context) => EmptyState(
    icon: Icons.file_copy_outlined,
    title: 'No templates yet',
    message:
        'A template is a note kept to make new ones from. Choose Keep as template in the menu of any note, '
        'or start with four: Shopping list, To do, Meeting notes and Packing list.',
    action: context.read<AppController>().newNotePlace == null
        ? null
        : FilledButton.icon(
            onPressed: _adding ? null : _add,
            icon: const Icon(Icons.add_rounded),
            label: const Text('Add starter templates'),
          ),
  );
}

/// Kept as a template, or a note like the others again, with Undo.
Future<void> toggleTemplate(BuildContext context, Note n) async {
  final app = context.read<AppController>();
  final messenger = ScaffoldMessenger.of(context);
  await app.setTemplate(n, !n.template);
  showUndo(
    messenger,
    n.template ? 'A note again, in "${app.tree.name(app.nearest(n.place))}"' : 'Kept in Templates, in the menu',
    () => app.setTemplate(n, n.template),
  );
}

/// Another note of the same words beside it.
Future<void> duplicateNote(BuildContext context, Note n) async {
  final app = context.read<AppController>();
  final messenger = ScaffoldMessenger.of(context);
  final router = GoRouter.of(context);
  final id = await app.duplicateNote(n);
  if (id == null) return;
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text('Duplicated in "${app.tree.name(app.nearest(n.place))}"'),
        duration: const Duration(seconds: 6),
        action: SnackBarAction(
          label: 'Open',
          onPressed: () => router.go(
            n.template ? Routes.withNotes(Routes.templates, note: id) : Routes.place(app.nearest(n.place), note: id),
          ),
        ),
      ),
    );
}
