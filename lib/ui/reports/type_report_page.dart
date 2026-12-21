import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/routing/app_router.dart';
import '../../core/theme/app_theme.dart';
import '../../data/models/models.dart';
import '../../state/ledger_controller.dart';
import '../accounts/type_icon.dart';
import '../navigation/menu_items.dart';
import '../parts.dart';
import '../widgets/common.dart';
import '../widgets/part.dart';

/// Finds the report for `/report/<name>`, and shows it only while an account of its type is open.
class TypeReportPage extends StatelessWidget {
  final String name;

  const TypeReportPage({super.key, required this.name});

  @override
  Widget build(BuildContext context) {
    final path = Routes.report(name);
    final found = [
      for (final MapEntry(key: type, value: items) in typeReports.entries)
        for (final item in items)
          if (item.path == path) (type, item.label),
    ].firstOrNull;
    if (found == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Reports')),
        body: EmptyState(
          icon: Icons.assessment_outlined,
          title: 'No such report',
          message: 'This address has no report. The reports of the open account are in the menu.',
          action: FilledButton(onPressed: () => context.go(Routes.home), child: const Text('Go home')),
        ),
      );
    }
    final (type, label) = found;
    final (open, loading) = context.select<LedgerController, (Account?, bool)>((l) => (l.current, l.loading));
    if (loading && open == null) return Scaffold(appBar: AppBar(title: Text(label)), body: const Center(child: CircularProgressIndicator()));
    if (open?.type != type) return _OtherType(type: type, label: label, open: open);
    return PartView(
      typeParts[type]!,
      () => typeReport(type, name),
      frame: (body) => Scaffold(appBar: AppBar(title: Text(label)), body: body),
    );
  }
}

class _OtherType extends StatelessWidget {
  final AccountType type;
  final String label;
  final Account? open;

  const _OtherType({required this.type, required this.label, required this.open});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final accounts = context.select<LedgerController, List<Account>>(
      (l) => [for (final a in l.accounts) if (a.type == type) a],
    );
    final o = open;
    final what = o == null
        ? ''
        : ' ${o.name} is ${o.type == null ? 'a type this version cannot open' : '${'AEIOU'.contains(o.type!.label[0]) ? 'an' : 'a'} ${o.type!.label} account'}.';
    return Scaffold(
      appBar: AppBar(title: Text(label)),
      body: PageBody(
        maxWidth: 640,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: scheme.primary.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(AppTheme.radius),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.info_outline_rounded, size: 20, color: scheme.primary),
                const SizedBox(width: 10),
                Expanded(
                  child: Text('$label is a report for ${type.label} accounts.$what', style: t.bodyMedium),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          if (accounts.isEmpty)
            EmptyState(
              icon: Icons.assessment_outlined,
              title: 'No ${type.label} account yet',
              message: 'Add one from the account menu, then its reports show here.',
              action: FilledButton(onPressed: () => context.go(Routes.home), child: const Text('Go home')),
            )
          else ...[
            Text('Switch to ${accounts.length == 1 ? 'this account' : 'one of these accounts'}', style: t.labelLarge),
            const SizedBox(height: 8),
            Card(
              margin: EdgeInsets.zero,
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  for (final (i, a) in accounts.indexed) ...[
                    if (i > 0) Divider(height: 1, color: context.cash.hairline),
                    ListTile(
                      leading: TypeIcon(type, size: 36),
                      title: Text(a.name),
                      subtitle: a.isShared ? const Text('Shared') : null,
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => context.read<LedgerController>().selectAccount(a),
                    ),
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
