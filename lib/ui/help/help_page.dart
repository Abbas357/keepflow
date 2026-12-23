import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../core/config/brand.dart';
import '../../core/routing/app_router.dart';
import '../navigation/app_menu.dart';
import '../widgets/common.dart';

const _faq = [
  (
    'Where is my data stored?',
    'On this device, in a private database. Nothing is sent anywhere until you sign in with Google. '
        'To count users per country, KeepFlow sends a random ID, your country and your device type, '
        'never your name or your notes. You can see and delete this in Settings.',
  ),
  (
    'I deleted a category or a note by mistake.',
    'Tap Undo in the message that shows after a delete. Later, open Trash in the menu: everything deleted waits there for 30 days, '
        'and Restore brings it back with everything in it.',
  ),
  (
    'I changed a note and want what it said before.',
    'While the note is open, Ctrl+Z, or the arrow at the start of the toolbar, takes back your steps one by one. '
        'Later, open History from the menu at the top of the note: it lists what the note said before each change, and '
        'Put this version back brings one back.',
  ),
  (
    'Do I need to save a note?',
    'No. A note is saved by itself a moment after you stop typing, when you leave it, and when the app goes to the background.',
  ),
  (
    'Two of us tick the same shopping list. Will one undo the other?',
    'No. A tick changes only its own item, so ticks made on two devices at the same time are all kept once they sync.',
  ),
  (
    'Can two people use the same category?',
    'Yes, once you sign in with Google. Share a top category with their Gmail address or a QR code, and choose whether they can edit or only view. '
        'They accept the invitation, then see it and every sub-category in it.',
  ),
  (
    'I moved a note to another category. Who sees it now?',
    'The people who have the top category it is in now. Those who only had the first one no longer see it. '
        'To let both have it, use Copy to instead.',
  ),
  (
    'Can I bring my notes from Google Keep?',
    'Yes, all of them with one file. Open Import and export in the menu: it shows how to get the file from Google, and what is '
        'in it before anything is added.',
  ),
  (
    'How do I delete my account?',
    'While signed in, open Settings and choose Delete account, or tap your name at the bottom of the menu. '
        'Your account, your categories, your notes and the Google details KeepFlow holds are removed from the cloud and this device for good.',
  ),
];

class HelpPage extends StatelessWidget {
  const HelpPage({super.key});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Help')),
      body: PageBody(
        maxWidth: 680,
        children: [
          Center(
            child: Column(
              children: [
                const BrandMark(size: 72),
                const SizedBox(height: 12),
                Text(appName, style: t.headlineSmall),
                const SizedBox(height: 2),
                Text(appTagline, style: t.bodyMedium, textAlign: TextAlign.center),
                const SizedBox(height: 4),
                Text('Version $appVersion', style: t.bodySmall),
              ],
            ),
          ),
          const SizedBox(height: 20),
          SectionCard(
            padding: EdgeInsets.zero,
            child: ListTile(
              leading: const Icon(Icons.menu_book_outlined),
              title: const Text('How to use the app'),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => context.push(Routes.howToUse),
            ),
          ),
          const SizedBox(height: 10),
          SectionCard(
            padding: EdgeInsets.zero,
            child: ListTile(
              leading: const Icon(Icons.keyboard_outlined),
              title: const Text('Keyboard shortcuts'),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => context.push(Routes.shortcuts),
            ),
          ),
          const SizedBox(height: 10),
          SectionCard(
            padding: EdgeInsets.zero,
            child: ListTile(
              leading: const Icon(Icons.privacy_tip_outlined),
              title: const Text('Privacy policy'),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => context.push(Routes.privacyPolicy),
            ),
          ),
          const SizedBox(height: 16),
          Text('Questions', style: t.titleMedium),
          const SizedBox(height: 8),
          for (final q in _faq)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: SectionCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(q.$1, style: t.titleSmall),
                    const SizedBox(height: 6),
                    Text(q.$2, style: t.bodyMedium),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
