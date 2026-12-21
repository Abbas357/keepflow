import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/utils/responsive.dart';
import '../../data/models/models.dart';
import '../../state/ledger_controller.dart';
import '../entry/entry_details.dart';
import '../reports/report_data.dart';
import '../widgets/common.dart';
import '../widgets/lazy_rows.dart';

class ActivityPage extends StatefulWidget {
  const ActivityPage({super.key});

  @override
  State<ActivityPage> createState() => _ActivityPageState();
}

class _ActivityPageState extends State<ActivityPage> {
  bool _all = false;

  @override
  Widget build(BuildContext context) {
    final (revision, current) = context.select<LedgerController, (int, String?)>((l) => (l.revision, l.current?.id));
    final all = _all || !cashBookOpen(context);
    // PageBody's layout, one row at a time.
    Widget row(Widget child) => MaxWidth(
      maxWidth: 820,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [child]),
    );
    return Scaffold(
      appBar: AppBar(title: const Text('Activity log')),
      body: AllDataBuilder(
        builder: (context, data) {
          final names = {for (final a in data.accounts) a.id: a.name};
          return FutureBuilder<List<EntryChange>>(
            key: ValueKey('${all}_$revision'),
            future: context.read<LedgerController>().repo.activity(accountId: all ? null : current),
            builder: (context, snap) {
              final list = snap.data;
              return LazyList(
                padding: EdgeInsets.symmetric(
                  horizontal: context.isPhone ? 16 : 24,
                  vertical: 16,
                ).clearOfSystemBars(context),
                head: [
                  row(ScopePicker(allAccounts: _all, onChanged: (v) => setState(() => _all = v))),
                  row(const SizedBox(height: 16)),
                  if (list == null)
                    row(const Center(child: CircularProgressIndicator()))
                  else if (list.isEmpty)
                    row(
                      const EmptyState(
                        icon: Icons.history_rounded,
                        title: 'No activity yet',
                        message: 'Adds, edits and deletes will be listed here.',
                      ),
                    ),
                ],
                count: list?.length ?? 0,
                row: (_, i) => row(
                  CardRow(
                    index: i,
                    count: list!.length,
                    padding: const EdgeInsets.all(16),
                    child: ChangeTile(
                      change: list[i],
                      last: i == list.length - 1,
                      title: all ? names[list[i].accountId] : null,
                    ),
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}
