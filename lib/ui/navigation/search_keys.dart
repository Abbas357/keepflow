import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/routing/app_router.dart';
import '../../core/utils/responsive.dart';
import '../../state/app_controller.dart';
import '../notes/note_editor.dart';

/// Puts the cursor in the search box of the place on screen, or in Home's from a page that has none.
void openSearch(BuildContext context) {
  final app = context.read<AppController>();
  final router = GoRouter.of(context);
  final uri = router.routerDelegate.currentConfiguration.uri;
  final place = Routes.isPlace(uri.path);
  // On a narrow screen an open note covers the box.
  final covered = Routes.noteIn(uri) != null && context.width < Breakpoints.pane;
  if (place && !covered) return app.searchAsked();
  router.go(place ? Routes.withNotes(uri.path, page: Routes.pageIn(uri)) : Routes.home);
  WidgetsBinding.instance.addPostFrameCallback((_) => app.searchAsked());
}

/// From anywhere in the app: Ctrl+K and / for the search box, Ctrl+F to find in the open note, or for the box when
/// no note is open, and ? for the page of shortcuts.
class SearchKeys extends StatefulWidget {
  final Widget child;

  const SearchKeys({super.key, required this.child});

  @override
  State<SearchKeys> createState() => _SearchKeysState();
}

class _SearchKeysState extends State<SearchKeys> {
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

  /// Typed into a field, a slash is a slash.
  bool get _writing {
    final field = FocusManager.instance.primaryFocus?.context?.findAncestorStateOfType<EditableTextState>();
    return field != null && !field.widget.readOnly;
  }

  static const _shortcuts = '?';

  bool _onKey(KeyEvent e) {
    if (e is! KeyDownEvent || !mounted || context.read<AppController>().lock.locked) return false;
    final keys = HardwareKeyboard.instance;
    final ctrl = keys.isControlPressed || keys.isMetaPressed;
    final slash = e.character == '/' && !ctrl && !keys.isAltPressed;
    final chord = ctrl && !keys.isShiftPressed && !keys.isAltPressed;
    final find = chord && e.logicalKey == LogicalKeyboardKey.keyF;
    if (e.character == _shortcuts && !ctrl && !keys.isAltPressed) {
      if (_writing || !(ModalRoute.of(context)?.isCurrent ?? true)) return false;
      final router = GoRouter.of(context);
      final on = router.routerDelegate.currentConfiguration;
      if (on.last.matchedLocation != Routes.shortcuts) unawaited(router.push<void>(Routes.shortcuts));
      return true;
    }
    if (!slash && !find && !(chord && e.logicalKey == LogicalKeyboardKey.keyK)) return false;
    if (slash && _writing) return false;
    // In a line of a note Ctrl+K is for a link.
    if (e.logicalKey == LogicalKeyboardKey.keyK && NoteEditor.takes(e.logicalKey)) return false;
    // Not while a dialog or a sheet is over the page.
    if (!(ModalRoute.of(context)?.isCurrent ?? true)) return false;
    if (find) {
      final uri = GoRouter.of(context).routerDelegate.currentConfiguration.uri;
      if (Routes.noteIn(uri) != null) {
        context.read<AppController>().findAsked();
        return true;
      }
      // A page of text, such as Help, is left to the browser's own find.
      if (!Routes.isPlace(uri.path)) return false;
    }
    openSearch(context);
    return true;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
