import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../data/models/models.dart';
import '../../state/ledger_controller.dart';

/// Cash books only: other account types are left out.
class AllData {
  final List<Account> accounts;
  final List<Entry> entries;

  const AllData(this.accounts, this.entries);

  Map<String, Account> get byId => {for (final a in accounts) a.id: a};

  List<Entry> of(String? accountId) =>
      accountId == null ? entries : entries.where((e) => e.accountId == accountId).toList();
}

class AllDataBuilder extends StatefulWidget {
  final Widget Function(BuildContext context, AllData data) builder;

  const AllDataBuilder({super.key, required this.builder});

  @override
  State<AllDataBuilder> createState() => _AllDataBuilderState();
}

class _AllDataBuilderState extends State<AllDataBuilder> {
  AllData? _data;
  int _seen = -1;

  Future<void> _load(LedgerController ledger) async {
    final accounts = (await ledger.repo.accounts()).where((a) => a.isCashBook).toList();
    final entries = await ledger.repo.entries();
    final ids = accounts.map((a) => a.id).toSet();
    if (mounted) {
      setState(() => _data = AllData(accounts, entries.where((e) => ids.contains(e.accountId)).toList()));
    }
  }

  @override
  Widget build(BuildContext context) {
    final revision = context.select<LedgerController, int>((l) => l.revision);
    if (_seen != revision) {
      _seen = revision;
      _load(context.read<LedgerController>());
    }
    final d = _data;
    if (d == null) return const Center(child: CircularProgressIndicator());
    return widget.builder(context, d);
  }
}

/// False while an account of another type is open: a cash book report has nothing of that account, so it shows every cash book.
bool cashBookOpen(BuildContext context) =>
    context.select<LedgerController, bool>((l) => l.current?.isCashBook ?? true);

/// Says so on a cash book report opened, by its address, while an account of another type is open.
class AllCashBooksNotice extends StatelessWidget {
  const AllCashBooksNotice({super.key});

  @override
  Widget build(BuildContext context) {
    final other = context.select<LedgerController, (String, String?)?>((l) {
      final a = l.current;
      return a == null || a.isCashBook ? null : (a.name, a.type?.label);
    });
    if (other == null) return const SizedBox.shrink();
    final (name, type) = other;
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: scheme.primary.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(AppTheme.radius),
        ),
        child: Row(
          children: [
            Icon(Icons.info_outline_rounded, size: 20, color: scheme.primary),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'Showing all cash books. This page has nothing of $name, '
                'which is ${type == null ? 'not a cash book' : 'a $type account'}.',
                style: t.bodyMedium,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class ScopePicker extends StatelessWidget {
  final bool allAccounts;
  final ValueChanged<bool> onChanged;

  const ScopePicker({super.key, required this.allAccounts, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    if (!cashBookOpen(context)) return const AllCashBooksNotice();
    final name = context.select<LedgerController, String>((l) => l.current?.name ?? 'This account');
    return SegmentedButton<bool>(
      showSelectedIcon: false,
      segments: [
        ButtonSegment(value: false, label: Text(name, overflow: TextOverflow.ellipsis)),
        const ButtonSegment(value: true, label: Text('All accounts')),
      ],
      selected: {allAccounts},
      onSelectionChanged: (s) => onChanged(s.first),
    );
  }
}
