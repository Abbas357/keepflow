import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/config/brand.dart';
import '../../core/routing/app_router.dart';
import '../../data/models/account_type.dart';
import '../../state/ledger_controller.dart';
import '../navigation/app_menu.dart';
import '../widgets/common.dart';
import 'how_to_use_page.dart';

/// Each question, and whether it is about a cash book only.
const _faq = [
  (
    'Where is my data stored?',
    'On this device, in a private database. Your entries are not sent anywhere until you sign in with Google. '
        'To count users per country, Cash Flow sends a random ID, your country, currency and device type, '
        'never your name or entries. You can see and delete this in Settings.',
    false,
  ),
  (
    'What does the balance at the bottom mean?',
    'Total Cash In minus Total Cash Out for the period you are looking at. '
        'Each entry also shows the account balance just after it.',
    true,
  ),
  (
    'I deleted an entry by mistake.',
    'Open Activity log from the menu to see what it was, then add it again. '
        'Regular backups protect you from bigger mistakes.',
    true,
  ),
  (
    'Can two people use the same account?',
    'Yes, once cloud sync is on. Share the account with their mobile number and choose whether they can edit or only view. '
        'They accept the invitation, then see every entry and change.',
    false,
  ),
  (
    'How do I delete my account?',
    'While signed in, open Settings and choose Delete account, or tap your name at the bottom of the menu. '
        'Your account, books and the Google details Cash Flow holds are removed from the cloud and this device for good.',
    false,
  ),
];

class HelpPage extends StatelessWidget {
  const HelpPage({super.key});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final type = context.select<LedgerController, AccountType?>((l) => l.current?.type);
    final topics = type == null ? const <HelpTopic>[] : topicsFor(type);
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
                Text('Cash Flow', style: t.headlineSmall),
                const SizedBox(height: 2),
                Text(appTagline, style: t.bodyMedium, textAlign: TextAlign.center),
                const SizedBox(height: 4),
                Text('Version 2.0.0', style: t.bodySmall),
              ],
            ),
          ),
          const SizedBox(height: 20),
          if (topics.isNotEmpty) ...[
            Text('Using ${type!.label}', style: t.titleMedium),
            const SizedBox(height: 8),
            for (final (i, topic) in topics.indexed) TopicCard(topic, open: i == 0),
            const SizedBox(height: 6),
          ],
          SectionCard(
            padding: EdgeInsets.zero,
            child: ListTile(
              leading: const Icon(Icons.menu_book_outlined),
              title: Text(topics.isEmpty ? 'How to use the app' : 'Every topic in the guide'),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => context.push(Routes.howToUse),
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
            if (!q.$3 || (type?.cashBook ?? true))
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
