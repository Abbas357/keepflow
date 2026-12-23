import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/responsive.dart';

/// Under the top of an open note: what to find, where the person is among the matches, and what to put in place.
class FindBar extends StatelessWidget {
  final TextEditingController find;
  final FocusNode findFocus;
  final TextEditingController by;
  final FocusNode byFocus;

  /// How many matches, and which one the person is at, from 0.
  final int count;
  final int at;

  /// Null for someone who may not write in the note.
  final VoidCallback? onReplacing;
  final bool replacing;
  final VoidCallback onText;
  final ValueChanged<int> onStep;
  final VoidCallback onReplace;
  final VoidCallback onReplaceAll;
  final VoidCallback onClose;

  /// A click beside the bar.
  final VoidCallback onLeave;

  const FindBar({
    super.key,
    required this.find,
    required this.findFocus,
    required this.by,
    required this.byFocus,
    required this.count,
    required this.at,
    required this.onReplacing,
    required this.replacing,
    required this.onText,
    required this.onStep,
    required this.onReplace,
    required this.onReplaceAll,
    required this.onClose,
    required this.onLeave,
  });

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final any = count > 0;
    final where = find.text.isEmpty ? '' : (any ? '${at + 1} of $count' : 'None');

    InputDecoration box(String hint, {Widget? end}) => InputDecoration(
      isDense: true,
      hintText: hint,
      filled: true,
      fillColor: scheme.surface,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      suffixIcon: end,
      suffixIconConstraints: const BoxConstraints(),
    );
    IconButton button(String tip, IconData icon, VoidCallback? onPressed, {bool on = false}) => IconButton(
      tooltip: tip,
      isSelected: on,
      visualDensity: VisualDensity.compact,
      onPressed: onPressed,
      icon: Icon(icon),
    );

    final tight = TextButton.styleFrom(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      minimumSize: const Size(0, 40),
    );
    final large = context.textGrowth > 1.3;
    final put = TextField(
      controller: by,
      focusNode: byFocus,
      style: t.bodyMedium,
      decoration: box('Replace with'),
      onTapOutside: (_) => onLeave(),
      onEditingComplete: () {},
      onSubmitted: (_) => any ? onReplace() : null,
    );
    final buttons = [
      TextButton(style: tight, onPressed: any ? onReplace : null, child: const Text('Replace')),
      TextButton(style: tight, onPressed: any ? onReplaceAll : null, child: const Text('Replace all')),
    ];
    // A click on its buttons leaves the cursor in the box.
    return TextFieldTapRegion(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 6, 8, 2),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: find,
                    focusNode: findFocus,
                    style: t.bodyMedium,
                    textInputAction: TextInputAction.search,
                    decoration: box(
                      'Find in note',
                      end: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        child: Semantics(
                          liveRegion: true,
                          child: Text(where, style: t.labelMedium?.copyWith(color: context.tone.muted)),
                        ),
                      ),
                    ),
                    onChanged: (_) => onText(),
                    // The cursor stays in the box, for the next Enter.
                    onTapOutside: (_) => onLeave(),
                    onEditingComplete: () {},
                    onSubmitted: (_) => onStep(1),
                  ),
                ),
                const SizedBox(width: 4),
                button('Previous match (Shift+Enter)', Icons.keyboard_arrow_up_rounded, any ? () => onStep(-1) : null),
                button('Next match (Enter)', Icons.keyboard_arrow_down_rounded, any ? () => onStep(1) : null),
                if (onReplacing != null)
                  button('Replace (Ctrl+H)', Icons.find_replace_rounded, onReplacing, on: replacing),
                button('Close find (Esc)', Icons.close_rounded, onClose),
              ],
            ),
            if (replacing && onReplacing != null) ...[
              const SizedBox(height: 6),
              if (large) ...[
                put,
                Align(alignment: AlignmentDirectional.centerEnd, child: Wrap(children: buttons)),
              ] else
                Row(children: [Expanded(child: put), const SizedBox(width: 4), ...buttons]),
            ],
          ],
        ),
      ),
    );
  }
}
