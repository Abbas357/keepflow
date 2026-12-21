import 'package:flutter/material.dart';

import '../widgets/common.dart';

class HelpTopic {
  final IconData icon;
  final String title;
  final List<String> steps;

  const HelpTopic(this.icon, this.title, this.steps);
}

const helpTopics = [
  HelpTopic(Icons.grid_view_rounded, 'Categories', [
    'Home shows your categories as tiles, like the apps on a phone. A new person starts with one, "My notes".',
    'The plus at the top adds a category. Give it a name, an icon and a colour.',
    'Open a category to see what is in it. The plus inside adds a sub-category, and sub-categories can hold their own, as deep as you like.',
    'The path at the top shows where you are. Tap a part of it, the back arrow, or Esc to go up.',
    'Two categories in the same place cannot share a name; in different places they can.',
  ]),
  HelpTopic(Icons.drag_indicator_rounded, 'Arranging tiles', [
    'On a phone, hold a tile and drag it to a new place. On a computer, drag it with the mouse.',
    'The order of sub-categories is the same on every device. The order of the tiles on Home is your own, on each device.',
  ]),
  HelpTopic(Icons.more_horiz_rounded, 'Renaming and deleting', [
    'Hold a tile on a phone, or right click it or use its small button on a computer, for its menu.',
    'Rename and Icon and colour change how it looks. Delete puts it in the trash, with everything in it.',
    'Undo shows for a few seconds after a delete and brings all of it back.',
  ]),
  HelpTopic(Icons.search_rounded, 'Search', [
    'The search box at the top finds categories by name, in the one you are in and everything under it.',
    'On Home it looks in every category. Inside one, choose Everywhere to look in all of them.',
    'On a computer, Ctrl+F or / opens the search box, and Ctrl+K searches the menu.',
  ]),
  HelpTopic(Icons.group_outlined, 'Sharing', [
    'A top category is what is shared, with everything in it. Open its menu on Home and choose Share.',
    'Type their Gmail address, or show them a QR code to scan, and choose Can edit or View only.',
    'They sign in with Google, accept the invitation, and then see the category and every sub-category.',
    'Viewers can open everything but change nothing.',
  ]),
  HelpTopic(Icons.cloud_sync_outlined, 'Backup', [
    'Backup and restore saves every category to one file you can keep safe or move to another device.',
    'Restoring replaces what is in the app with the backup.',
    'Signed in with Google, everything is also saved online and appears on your other devices.',
  ]),
];

class HowToUsePage extends StatelessWidget {
  const HowToUsePage({super.key});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('How to use KeepFlow')),
      body: PageBody(
        maxWidth: 760,
        children: [
          Text(
            'KeepFlow keeps your notes and lists in categories. Everything is saved on this device and works without internet.',
            style: t.bodyMedium,
          ),
          const SizedBox(height: 16),
          for (final topic in helpTopics) TopicCard(topic),
        ],
      ),
    );
  }
}

/// One topic, opened by a tap; [open] starts it opened.
class TopicCard extends StatelessWidget {
  final HelpTopic topic;
  final bool open;
  const TopicCard(this.topic, {super.key, this.open = false});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: ExpansionTile(
          initiallyExpanded: open,
          shape: const Border(),
          collapsedShape: const Border(),
          leading: Icon(topic.icon, color: scheme.primary),
          title: Text(topic.title, style: t.titleMedium),
          childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          children: [
            for (var i = 0; i < topic.steps.length; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 22,
                      height: 22,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(color: scheme.primary.withValues(alpha: 0.12), shape: BoxShape.circle),
                      child: Text('${i + 1}', style: t.labelSmall?.copyWith(color: scheme.primary)),
                    ),
                    const SizedBox(width: 12),
                    Expanded(child: Text(topic.steps[i], style: t.bodyMedium)),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
