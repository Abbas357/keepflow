import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/responsive.dart';
import '../notes/new_note.dart';
import '../widgets/common.dart';

/// Every shortcut, by where it works. Two ways to one thing are parted by " or ".
const shortcutGroups = <(String, List<(String keys, String what)>)>[
  ('Anywhere', [
    (newNoteKey, 'New note'),
    (newListKey, 'New list'),
    (newFromTemplateKey, 'New from template'),
    ('Ctrl+K or /', 'Search, and go to a category or a page'),
    ('Ctrl+B', 'Open or close the sidebar'),
    ('?', 'This page'),
  ]),
  ('In a category or a list of notes', [
    ('Ctrl+F', 'Search in this category'),
    ('Ctrl+A', 'Choose every note on the page'),
    ('Ctrl+click', 'Choose a note'),
    ('Shift+click', 'Choose every note in between'),
    ('Delete', 'Delete the chosen notes'),
    ('Alt+Up or Esc', 'Up to the category above'),
    ('Esc', 'Clear the choice, or close the search or the note'),
  ]),
  ('On a tile or a card', [
    ('Tab or Shift+Tab', 'To the next one, or the one before'),
    ('Enter', 'Open it'),
    ('Shift+F10', 'Its menu, as the menu key does'),
    ('Ctrl+Space', 'Choose a note, or let it go'),
    ('Ctrl+Shift+Left or Ctrl+Shift+Right', 'Move it one place, in the order by hand'),
  ]),
  ('In a note', [
    ('Alt+P', 'Pin or unpin'),
    ('Alt+R', 'Reminders'),
    ('Alt+C', 'Colour'),
    ('Alt+M', 'Move to another category'),
    ('Alt+A', 'Archive or unarchive'),
    ('Alt+I', 'Add files'),
    ('Alt+D', 'Duplicate'),
    ('Alt+T', 'Keep as template, or make it a note again'),
    ('Alt+H', 'History'),
    ('Alt+Enter', 'Note details'),
    ('Alt+Delete', 'Delete'),
    ('Ctrl+F', 'Find in the note'),
    ('Ctrl+H', 'Find and replace'),
    ('Enter or Shift+Enter', 'In the find box: the next match, or the one before'),
    ('Ctrl+Z', 'Undo'),
    ('Ctrl+Y or Ctrl+Shift+Z', 'Redo'),
    ('Esc', 'Close the note, or go back to the one a link came from'),
  ]),
  ('While writing', [
    ('[[', 'Link to another note: Up and Down choose, Enter puts it in, Esc closes the list'),
    ('Ctrl+B', 'Bold'),
    ('Ctrl+I', 'Italic'),
    ('Ctrl+U', 'Underline'),
    ('Ctrl+Shift+X', 'Strikethrough'),
    ('Ctrl+K', 'Link to an address'),
    ('Ctrl+click', 'Open a web address'),
    ('Ctrl+Alt+1 or Ctrl+Alt+2', 'Heading, or a smaller one'),
    ('Ctrl+Shift+8', 'Bullets'),
    ('Ctrl+Shift+7', 'Numbers'),
    ('Ctrl+Shift+C', 'Turn the line into an item, or back'),
    ('Ctrl+Enter', 'Tick or untick the item'),
    ('Tab or Shift+Tab', 'Move an item in or out'),
    ('Alt+Up or Alt+Down', 'Move the line up or down'),
    ('Ctrl+A', 'Select the line, and again the whole note'),
  ]),
  ('A picture or a video that is open', [
    ('Left or Right', 'The one before, or the next'),
    ('Space', 'Play or pause a video'),
    ('Esc', 'Close'),
  ]),
];

class ShortcutsPage extends StatelessWidget {
  const ShortcutsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final mac = defaultTargetPlatform == TargetPlatform.macOS || defaultTargetPlatform == TargetPlatform.iOS;
    return Scaffold(
      appBar: AppBar(title: const Text('Keyboard shortcuts')),
      body: PageBody(
        maxWidth: 680,
        children: [
          Text(
            'Press ? to open this page whenever the cursor is not in a text.'
            '${mac ? ' On a Mac, Cmd takes the place of Ctrl, and Option of Alt.' : ''}',
            style: t.bodyMedium?.copyWith(color: context.tone.muted),
          ),
          for (final (where, keys) in shortcutGroups) ...[
            const SizedBox(height: 20),
            Text(where, style: t.titleMedium),
            const SizedBox(height: 8),
            SectionCard(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              child: Column(
                children: [
                  for (final (i, (key, what)) in keys.indexed) ...[
                    if (i > 0) Divider(height: 1, color: context.tone.hairline),
                    _Line(keys: key, what: what),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _Line extends StatelessWidget {
  final String keys;
  final String what;

  const _Line({required this.keys, required this.what});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final muted = context.tone.muted;
    final ways = keys.split(' or ');
    return MergeSemantics(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 9),
        child: Row(
          children: [
            SizedBox(
              width: context.isPhone ? 150 : 250,
              child: Wrap(
                spacing: 6,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  for (final (i, way) in ways.indexed) ...[
                    if (i > 0) Text('or', style: t.bodySmall?.copyWith(color: muted)),
                    _Keys(way),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 12),
            Expanded(child: Text(what, style: t.bodyMedium)),
          ],
        ),
      ),
    );
  }
}

class _Keys extends StatelessWidget {
  final String keys;

  const _Keys(this.keys);

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(
      color: context.tone.canvas,
      borderRadius: BorderRadius.circular(6),
      border: Border.all(color: context.tone.hairline),
    ),
    child: Text(keys, style: Theme.of(context).textTheme.labelMedium),
  );
}
