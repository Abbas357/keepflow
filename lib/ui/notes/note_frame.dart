import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';

import '../../core/routing/app_router.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/responsive.dart';
import '../../data/models/models.dart';
import '../../state/search.dart';
import 'note_editor.dart';

/// A list with its open note: a page of its own below [Breakpoints.pane], a pane beside the list from there.
class NoteFrame extends StatelessWidget {
  final Widget list;
  final String? noteId;

  /// Where a note begun here goes.
  final Place? newIn;

  /// The search the note was opened from: it opens at its first match.
  final SearchQuery? find;

  /// The line to open it at.
  final String? line;
  final VoidCallback onClose;
  final ValueChanged<Place> onGo;

  const NoteFrame({
    super.key,
    required this.list,
    required this.noteId,
    required this.onClose,
    required this.onGo,
    this.newIn,
    this.find,
    this.line,
  });

  @override
  Widget build(BuildContext context) {
    final id = noteId;
    Uri uri() => GoRouter.of(context).routerDelegate.currentConfiguration.uri;
    final linked = id != null && Routes.before(uri()) != null;
    // A note opened from a link goes back to the note it was opened from.
    void close() {
      final before = Routes.before(uri());
      before == null ? onClose() : context.go(before);
    }

    final wide = MediaQuery.sizeOf(context).width >= Breakpoints.pane;
    // One shape with a note open or not: the list keeps its place (scroll, search) under a note opened on a
    // phone, and the note keeps its editor when the window crosses the pane's width.
    return Scaffold(
      body: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        // Esc from the list beside it closes the note too.
        onKeyEvent: (_, e) {
          if (id == null || e is! KeyDownEvent || e.logicalKey != LogicalKeyboardKey.escape) {
            return KeyEventResult.ignored;
          }
          close();
          return KeyEventResult.handled;
        },
        child: LayoutBuilder(
          builder: (context, box) {
            final pane = id == null
                ? 0.0
                : wide
                ? math.min(640.0, math.max(380.0, box.maxWidth * 0.45))
                : box.maxWidth;
            final hidden = id != null && !wide;
            return Stack(
              children: [
                Positioned(
                  left: 0,
                  top: 0,
                  bottom: 0,
                  right: wide && id != null ? pane + 1 : 0,
                  child: ExcludeFocus(
                    excluding: hidden,
                    child: Offstage(
                      offstage: hidden,
                      child: TickerMode(enabled: !hidden, child: list),
                    ),
                  ),
                ),
                if (id != null) ...[
                  if (wide)
                    Positioned(
                      key: const ValueKey('divider'),
                      right: pane,
                      top: 0,
                      bottom: 0,
                      width: 1,
                      child: ColoredBox(color: context.tone.hairline),
                    ),
                  Positioned(
                    key: const ValueKey('note'),
                    right: 0,
                    top: 0,
                    bottom: 0,
                    width: pane,
                    child: NoteEditor(
                      key: ValueKey(id),
                      noteId: id,
                      newIn: newIn,
                      find: find,
                      line: line,
                      pane: wide,
                      linked: linked,
                      onClose: close,
                      onGo: onGo,
                      onOpenNote: (note) => context.go(Routes.linked(uri(), note)),
                    ),
                  ),
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}
