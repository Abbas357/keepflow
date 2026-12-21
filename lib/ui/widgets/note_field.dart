import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/note_search.dart';

/// Whatever is typed is the note: the list only fills it faster.
class NoteField extends StatefulWidget {
  final TextEditingController controller;
  final FocusNode focusNode;

  final List<String> notes;
  final String label;
  final String hint;
  final Widget? suffixIcon;

  const NoteField({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.notes,
    this.label = 'Notes',
    this.hint = 'What was it for?',
    this.suffixIcon,
  });

  @override
  State<NoteField> createState() => _NoteFieldState();
}

class _NoteFieldState extends State<NoteField> {
  static const _rowHeight = 44.0;
  static const _maxHeight = 284.0;
  static const _gap = 4.0;

  final _portal = OverlayPortalController(debugLabel: 'NoteField');
  final _keys = FocusNode(debugLabel: 'NoteField keys', canRequestFocus: false, skipTraversal: true);
  final _scroll = ScrollController();
  List<NoteMatch> _matches = const [];
  String? _text;
  int _highlight = -1;
  bool _closed = false;

  bool get _open => widget.focusNode.hasFocus && !_closed && _matches.isNotEmpty;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onText);
    widget.focusNode.addListener(_onFocus);
    _match();
    if (widget.focusNode.hasFocus) _portal.show();
  }

  @override
  void didUpdateWidget(NoteField old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller.removeListener(_onText);
      widget.controller.addListener(_onText);
    }
    if (old.focusNode != widget.focusNode) {
      old.focusNode.removeListener(_onFocus);
      widget.focusNode.addListener(_onFocus);
    }
    if (old.notes != widget.notes || old.controller != widget.controller) _match();
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onText);
    widget.focusNode.removeListener(_onFocus);
    _keys.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _match() {
    _text = widget.controller.text;
    _matches = matchNotes(widget.notes, _text!);
    _highlight = -1;
    // Can run during a build (new notes); scrolling then would notify the scrollbar mid-build.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _scroll.hasClients) _scroll.jumpTo(0);
    });
  }

  void _onText() {
    if (widget.controller.text == _text) return;
    setState(() {
      _match();
      _closed = false;
    });
  }

  void _onFocus() {
    if (widget.focusNode.hasFocus) {
      _closed = false;
      _portal.show();
    } else {
      _portal.hide();
    }
    setState(() {});
  }

  void _moveTo(int i) {
    setState(() => _highlight = i);
    if (i < 0 || !_scroll.hasClients) return;
    final top = i * _rowHeight;
    final at = _scroll.offset;
    final view = _scroll.position.viewportDimension;
    if (top < at) {
      _scroll.jumpTo(top);
    } else if (top + _rowHeight > at + view) {
      _scroll.jumpTo(top + _rowHeight - view);
    }
  }

  void _pick(String note) {
    widget.controller.value = TextEditingValue(
      text: note,
      selection: TextSelection.collapsed(offset: note.length),
    );
    setState(() => _closed = true);
    // On to the next field, past the buttons inside this one (the photo button).
    var node = widget.focusNode;
    for (var i = 0; i < 4 && node.nextFocus(); i++) {
      final now = node.nearestScope?.focusedChild;
      if (now == null || !now.ancestors.contains(_keys)) break;
      node = now;
    }
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent e) {
    if (e is KeyUpEvent) return KeyEventResult.ignored;
    final keys = HardwareKeyboard.instance;
    if (keys.isControlPressed || keys.isMetaPressed || keys.isAltPressed || keys.isShiftPressed) {
      return KeyEventResult.ignored;
    }
    final k = e.logicalKey;
    if (!_open) {
      if (k == LogicalKeyboardKey.arrowDown && _closed && _matches.isNotEmpty) {
        setState(() => _closed = false);
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    if (k == LogicalKeyboardKey.arrowDown) {
      _moveTo(math.min(_highlight + 1, _matches.length - 1));
    } else if (k == LogicalKeyboardKey.arrowUp) {
      if (_highlight < 0) return KeyEventResult.ignored;
      _moveTo(_highlight - 1);
    } else if ((k == LogicalKeyboardKey.enter || k == LogicalKeyboardKey.numpadEnter) && _highlight >= 0) {
      _pick(_matches[_highlight].note);
    } else if (k == LogicalKeyboardKey.escape) {
      setState(() => _closed = true);
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  Widget _overlay(BuildContext context, OverlayChildLayoutInfo info) {
    if (!_open || info.childPaintTransform.determinant() == 0) return const SizedBox.shrink();
    final field = info.childSize;
    final area = MediaQuery.paddingOf(context).deflateRect(
      MediaQuery.viewInsetsOf(context).deflateRect(Offset.zero & info.overlaySize),
    );
    final local = MatrixUtils.transformRect(info.childPaintTransform.clone()..invert(), area);
    final below = local.bottom - field.height - _gap;
    final above = -local.top - _gap;
    final wanted = math.min(_maxHeight, _matches.length * _rowHeight);
    // Below the field, unless it does not fit there and there is more room above (a phone keyboard).
    final up = below < wanted && above > below;
    final height = math.min(wanted, math.max(up ? above : below, _rowHeight));
    final y = up ? -_gap - height : field.height + _gap;
    return Transform(
      transform: info.childPaintTransform.clone()..translateByDouble(0, y, 0, 1),
      child: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: field.width,
          height: height,
          child: TextFieldTapRegion(child: ExcludeFocus(child: _list(context))),
        ),
      ),
    );
  }

  Widget _list(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final style = theme.textTheme.bodyLarge!;
    final bold = style.copyWith(fontWeight: FontWeight.w700, color: scheme.onSurface);
    return Material(
      elevation: 3,
      color: scheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppTheme.radius),
        side: BorderSide(color: scheme.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: Scrollbar(
        controller: _scroll,
        child: ListView.builder(
          controller: _scroll,
          padding: EdgeInsets.zero,
          itemExtent: _rowHeight,
          itemCount: _matches.length,
          itemBuilder: (context, i) {
            final m = _matches[i];
            return InkWell(
              onTap: () => _pick(m.note),
              child: Container(
                color: i == _highlight ? scheme.primary.withValues(alpha: 0.12) : null,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Row(
                  children: [
                    Icon(Icons.history_rounded, size: 18, color: scheme.onSurfaceVariant),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text.rich(
                        _spans(m, style.copyWith(color: scheme.onSurfaceVariant), bold),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  static TextSpan _spans(NoteMatch m, TextStyle plain, TextStyle bold) {
    final text = m.note.replaceAll('\n', ' ');
    final parts = <TextSpan>[];
    var at = 0;
    for (final (start, end) in m.bold) {
      if (start > at) parts.add(TextSpan(text: text.substring(at, start)));
      parts.add(TextSpan(text: text.substring(start, end), style: bold));
      at = end;
    }
    if (at < text.length) parts.add(TextSpan(text: text.substring(at)));
    return TextSpan(style: plain, children: parts);
  }

  @override
  Widget build(BuildContext context) {
    return OverlayPortal.overlayChildLayoutBuilder(
      controller: _portal,
      overlayChildBuilder: _overlay,
      child: Focus(
        focusNode: _keys,
        onKeyEvent: _onKey,
        child: TextField(
          controller: widget.controller,
          focusNode: widget.focusNode,
          textCapitalization: TextCapitalization.sentences,
          minLines: 1,
          maxLines: 3,
          decoration: InputDecoration(
            labelText: widget.label,
            hintText: widget.hint,
            suffixIcon: widget.suffixIcon,
          ),
        ),
      ),
    );
  }
}
