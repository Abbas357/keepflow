import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/routing/app_router.dart';
import '../../core/theme/app_theme.dart';
import '../../data/models/models.dart';
import '../../state/app_controller.dart';
import 'templates.dart';

/// The browser keeps Ctrl+N for a new window, so the web says Alt+N; both work wherever they reach the app.
const newNoteKey = kIsWeb ? 'Alt+N' : 'Ctrl+N';

/// A new note that starts as a list. The browser keeps Ctrl+L for its address bar.
const newListKey = kIsWeb ? 'Alt+L' : 'Ctrl+L';

/// A new note from a template. The browser keeps Ctrl+Shift+N for a private window.
const newFromTemplateKey = kIsWeb ? 'Alt+Shift+N' : 'Ctrl+Shift+N';

/// Opens a new note in [place], or, from Home or a place this person cannot write in, in the category last
/// written in. [page] is the page of notes the person was on, kept for when the note closes. [list]: its first
/// line is a checklist item. [over]: the list it opens over, where that is not a place.
void startNote(BuildContext context, Place place, {int page = 1, bool list = false, String? over}) {
  final app = context.read<AppController>();
  final here = !place.isHome && app.canWriteNotes(place);
  if (!here && app.newNotePlace == null) return;
  final id = app.startNote(list: list);
  if (over != null) return context.go(Routes.withNotes(over, page: page, note: id));
  context.go(Routes.place(here ? place : const Place.home(), page: here ? page : 1, note: id));
}

/// Ctrl+N (Cmd+N) and Alt+N from anywhere in the app; Ctrl+L and Alt+L for a list; with Shift, N is from a template.
class NewNoteKeys extends StatefulWidget {
  final Widget child;

  const NewNoteKeys({super.key, required this.child});

  @override
  State<NewNoteKeys> createState() => _NewNoteKeysState();
}

class _NewNoteKeysState extends State<NewNoteKeys> {
  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    super.dispose();
  }

  bool _onKey(KeyEvent e) {
    final list = e.logicalKey == LogicalKeyboardKey.keyL;
    if (e is! KeyDownEvent || !(list || e.logicalKey == LogicalKeyboardKey.keyN) || !mounted) return false;
    if (context.read<AppController>().lock.locked) return false;
    final keys = HardwareKeyboard.instance;
    final ctrl = keys.isControlPressed || keys.isMetaPressed;
    final template = keys.isShiftPressed;
    if (template && list || !(ctrl ^ keys.isAltPressed)) return false;
    // Not while a dialog or a sheet is over the page.
    if (!(ModalRoute.of(context)?.isCurrent ?? true)) return false;
    final uri = GoRouter.of(context).routerDelegate.currentConfiguration.uri;
    final parts = uri.pathSegments;
    final place = parts.length >= 2 && parts.first == 'c'
        ? (parts.length == 2 ? Place.top(parts[1]) : Place.sub(parts[1], parts[2]))
        : const Place.home();
    final over = uri.path == Routes.notes ? Routes.notes : null;
    if (template) {
      unawaited(newFromTemplate(context, place, page: Routes.pageIn(uri), over: over));
    } else {
      startNote(context, place, page: Routes.pageIn(uri), list: list, over: over);
    }
    return true;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// New note and New list, at the foot of a list on a phone. New note held is New from template.
class NewNoteButtons extends StatelessWidget {
  final VoidCallback onNote;
  final VoidCallback onList;
  final VoidCallback onTemplate;

  const NewNoteButtons({super.key, required this.onNote, required this.onList, required this.onTemplate});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        FloatingActionButton(
          heroTag: 'new list',
          tooltip: 'New list',
          onPressed: onList,
          backgroundColor: scheme.secondaryContainer,
          foregroundColor: scheme.onSecondaryContainer,
          child: const Icon(Icons.checklist_rounded),
        ),
        const SizedBox(width: 12),
        // No tooltip: holding it down would show that in place of the templates.
        GestureDetector(
          onLongPress: () {
            unawaited(HapticFeedback.selectionClick());
            onTemplate();
          },
          child: FloatingActionButton.extended(
            heroTag: 'new note',
            onPressed: onNote,
            icon: const Icon(Icons.edit_outlined),
            label: const Text('New note'),
          ),
        ),
      ],
    );
  }
}

/// The line above the cards that begins a note, on a wide screen.
class TakeANote extends StatelessWidget {
  final VoidCallback onTap;
  final VoidCallback onList;
  final VoidCallback onTemplate;

  const TakeANote({super.key, required this.onTap, required this.onList, required this.onTemplate});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final muted = context.tone.muted;
    return Tooltip(
      message: 'New note ($newNoteKey)',
      child: Material(
        color: scheme.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: context.tone.hairline),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 8, 6),
            child: Row(
              children: [
                Icon(Icons.edit_outlined, color: scheme.primary, size: 20),
                const SizedBox(width: 12),
                Expanded(
                  child: Text('Take a note', style: Theme.of(context).textTheme.bodyLarge?.copyWith(color: muted)),
                ),
                IconButton(
                  tooltip: 'New list ($newListKey)',
                  visualDensity: VisualDensity.compact,
                  onPressed: onList,
                  icon: Icon(Icons.checklist_rounded, color: scheme.primary),
                ),
                IconButton(
                  tooltip: 'New from template ($newFromTemplateKey)',
                  visualDensity: VisualDensity.compact,
                  onPressed: onTemplate,
                  icon: Icon(Icons.arrow_drop_down_rounded, color: scheme.primary),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
