import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/routing/app_router.dart';
import '../../core/utils/responsive.dart';
import '../../data/models/models.dart';
import '../../state/app_controller.dart';
import '../../state/settings_controller.dart';
import '../widgets/common.dart';
import 'archive_page.dart' show notePath;
import 'many_notes.dart';
import 'note_actions.dart';
import 'note_card.dart';
import 'note_frame.dart';
import 'templates.dart';

/// The templates of every category, each marked with where it lives.
class TemplatesPage extends StatelessWidget {
  final int page;
  final String? noteId;

  const TemplatesPage({super.key, this.page = 1, this.noteId});

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppController>();
    final settings = context.watch<SettingsController>();
    final pad = context.isPhone ? 12.0 : 24.0;

    void go({int? to, String? note}) => context.go(Routes.withNotes(Routes.templates, page: to ?? page, note: note));

    final list = Scaffold(
      appBar: AppBar(title: const Text('Templates')),
      body: PagedNotes(
        what: ('templates', page),
        list: ('templates', page),
        read: () => app.notes.templates(page: page),
        builder: (context, p) {
          if (p.total == 0) return const NoTemplates();
          return ListView(
            padding: EdgeInsets.fromLTRB(pad, 4, pad, 32).clearOfSystemBars(context),
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Row(
                  children: [
                    Expanded(child: Text(plural(p.total, 'template'), style: Theme.of(context).textTheme.titleMedium)),
                    const ViewButton(),
                  ],
                ),
              ),
              NoteCards(
                items: p.items,
                asList: settings.notesAsList,
                compact: settings.cardsCompact,
                showEdited: settings.showEdited,
                openId: noteId,
                path: (i) => notePath(app, i.note),
                top: (i) => app.tree.account(i.note.accountId)?.color,
                onOpen: (i) => go(note: i.note.id),
                onMenu: (i, at) => showNoteMenu(context, i.note, at: at),
              ),
              Pager(page: p, onPage: (n) => go(to: n)),
            ],
          );
        },
      ),
    );

    return NoteFrame(
      list: list,
      noteId: noteId,
      onClose: () => go(),
      onGo: (Place p) => context.go(Routes.place(p)),
    );
  }
}
