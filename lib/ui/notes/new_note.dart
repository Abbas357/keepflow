import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/routing/app_router.dart';
import '../../data/models/models.dart';
import '../../state/app_controller.dart';

/// The browser keeps Ctrl+N for a new window, so the web says Alt+N; both work wherever they reach the app.
const newNoteKey = kIsWeb ? 'Alt+N' : 'Ctrl+N';

/// A new note that starts as a list. The browser keeps Ctrl+L for its address bar.
const newListKey = kIsWeb ? 'Alt+L' : 'Ctrl+L';

/// Opens a new note in [place], or, from Home or a place this person cannot write in, in the category last
/// written in. [page] is the page of notes the person was on, kept for when the note closes. [list]: its first
/// line is a checklist item.
void startNote(BuildContext context, Place place, {int page = 1, bool list = false}) {
  final app = context.read<AppController>();
  final here = !place.isHome && app.canWriteNotes(place);
  if (!here && app.newNotePlace == null) return;
  final id = app.startNote(list: list);
  context.go(Routes.place(here ? place : const Place.home(), page: here ? page : 1, note: id));
}

/// Ctrl+N (Cmd+N) and Alt+N from anywhere in the app; Ctrl+L and Alt+L for a list.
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
    final keys = HardwareKeyboard.instance;
    final ctrl = keys.isControlPressed || keys.isMetaPressed;
    if (keys.isShiftPressed || !(ctrl ^ keys.isAltPressed)) return false;
    // Not while a dialog or a sheet is over the page.
    if (!(ModalRoute.of(context)?.isCurrent ?? true)) return false;
    final uri = GoRouter.of(context).routerDelegate.currentConfiguration.uri;
    final parts = uri.pathSegments;
    final place = parts.length >= 2 && parts.first == 'c'
        ? (parts.length == 2 ? Place.top(parts[1]) : Place.sub(parts[1], parts[2]))
        : const Place.home();
    startNote(context, place, page: int.tryParse(uri.queryParameters['page'] ?? '') ?? 1, list: list);
    return true;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
