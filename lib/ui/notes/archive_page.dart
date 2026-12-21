import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/routing/app_router.dart';
import '../../core/utils/responsive.dart';
import '../../data/models/models.dart';
import '../../state/app_controller.dart';
import '../../state/settings_controller.dart';
import '../widgets/common.dart';
import 'note_actions.dart';
import 'note_card.dart';
import 'note_frame.dart';

/// Where a note sits, as "Work > Meetings".
String notePath(AppController app, Note n) => app.tree.path(app.nearest(n.place)).map((c) => c.name).join(' > ');

/// The archived notes of every category, each marked with where it lives.
class ArchivePage extends StatelessWidget {
  final int page;
  final String? noteId;

  const ArchivePage({super.key, this.page = 1, this.noteId});

  @override
  Widget build(BuildContext context) {
    final app = context.read<AppController>();
    final asList = context.select<SettingsController, bool>((s) => s.notesAsList);
    void go({int? to, String? note}) => context.go(Routes.withNotes(Routes.archive, page: to ?? page, note: note));
    final pad = context.isPhone ? 12.0 : 24.0;

    final list = Scaffold(
      appBar: AppBar(title: const Text('Archive')),
      body: PagedNotes(
        what: ('archive', page),
        read: () => app.notes.archived(page: page),
        builder: (context, p) {
          if (p.total == 0) {
            return const EmptyState(
              icon: Icons.archive_outlined,
              title: 'Nothing archived',
              message: 'An archived note leaves its category and waits here. Unarchive puts it back.',
            );
          }
          return ListView(
            padding: EdgeInsets.fromLTRB(pad, 12, pad, 32).clearOfSystemBars(context),
            children: [
              NoteCards(
                items: p.items,
                asList: asList,
                openId: noteId,
                path: (i) => notePath(app, i.note),
                onOpen: (i) => go(note: i.note.id),
                onMenu: (i, at) => showNoteMenu(context, i.note, at: at),
                onTick: (i, l) => context.read<AppController>().tickItem(i.note.id, l.id),
              ),
              Pager(
                page: p,
                onPage: (n) => go(to: n),
              ),
            ],
          );
        },
      ),
    );

    return NoteFrame(list: list, noteId: noteId, onClose: () => go(), onGo: (p) => context.go(Routes.place(p)));
  }
}
