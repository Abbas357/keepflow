import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/theme/app_theme.dart';
import '../../../data/models/models.dart';
import '../../../state/ledger_controller.dart';
import '../../accounts/new_account_page.dart';
import '../../accounts/sharing_page.dart';
import '../../accounts/type_icon.dart';
import '../../widgets/common.dart';

class AccountTitle extends StatelessWidget {
  const AccountTitle({super.key});

  @override
  Widget build(BuildContext context) {
    final (title, kind) = context.select<LedgerController, (String, String?)>((l) {
      final acc = l.current;
      return (
        acc?.name ?? 'Cash Flow',
        acc == null ? null : '${typeLabel(acc)}${acc.canEdit ? '' : '  ·  View only'}',
      );
    });
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final name = Text(
      title,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: t.titleSmall?.copyWith(fontWeight: FontWeight.w700, height: 1.3),
    );
    return Padding(
      padding: const EdgeInsetsDirectional.only(end: 8),
      child: Material(
        color: scheme.primary.withValues(alpha: 0.10),
        shape: StadiumBorder(side: BorderSide(color: scheme.primary.withValues(alpha: 0.28))),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => showAccountSwitcher(context),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 5, 5, 5),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: kind == null
                      ? name
                      // In a narrow bar the name is cut; the type never is.
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: AlignmentDirectional.centerStart,
                              child: Text(
                                kind,
                                maxLines: 1,
                                softWrap: false,
                                style: t.labelSmall?.copyWith(
                                  color: scheme.primary,
                                  fontWeight: FontWeight.w700,
                                  height: 1.25,
                                ),
                              ),
                            ),
                            name,
                          ],
                        ),
                ),
                const SizedBox(width: 10),
                Tooltip(
                  message: 'Add account',
                  child: Material(
                    color: Colors.transparent,
                    shape: CircleBorder(side: BorderSide(color: scheme.primary, width: 1.5)),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: () => addAccount(context),
                      child: SizedBox.square(
                        dimension: 34,
                        child: Icon(Icons.add_rounded, size: 22, color: scheme.primary),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

Future<void> showAccountSwitcher(BuildContext context) {
  return showDialog(context: context, builder: (_) => const _AccountSwitcher());
}

class _AccountSwitcher extends StatefulWidget {
  const _AccountSwitcher();

  @override
  State<_AccountSwitcher> createState() => _AccountSwitcherState();
}

class _AccountSwitcherState extends State<_AccountSwitcher> {
  static const _actionDensity = VisualDensity(horizontal: -4, vertical: -2);

  String _query = '';
  Map<String, (double, double, int)> _totals = {};

  @override
  void initState() {
    super.initState();
    _loadTotals();
  }

  Future<void> _loadTotals() async {
    final t = await context.read<LedgerController>().repo.accountTotals();
    if (mounted) setState(() => _totals = t);
  }

  Future<void> _add() async {
    final a = await addAccount(context);
    if (a != null && mounted) Navigator.pop(context);
  }

  Future<void> _rename(Account a) async {
    final ledger = context.read<LedgerController>();
    final name = await promptText(
      context,
      title: 'Rename account',
      initial: a.name,
    );
    if (name != null) await ledger.renameAccount(a, name);
  }

  Future<void> _delete(Account a) async {
    final ledger = context.read<LedgerController>();
    final ok = await confirm(
      context,
      title: 'Delete "${a.name}"?',
      message: 'The account and all of its entries will be removed.',
    );
    if (ok) {
      await ledger.deleteAccount(a);
      await _loadTotals();
    }
  }

  @override
  Widget build(BuildContext context) {
    final (accounts, current) = context.select<LedgerController, (List<Account>, String?)>(
      (l) => (l.accounts, l.current?.id),
    );
    final ledger = context.read<LedgerController>();
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final q = _query.trim().toLowerCase();
    final list = accounts
        .where((a) => q.isEmpty || a.name.toLowerCase().contains(q))
        .toList();

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 40),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440, maxHeight: 600),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 12),
              child: Row(
                children: [
                  Icon(Icons.folder_open_rounded, color: scheme.primary),
                  const SizedBox(width: 10),
                  Expanded(child: Text('Accounts', style: t.titleLarge)),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: TextField(
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search_rounded),
                  hintText: 'Search accounts',
                  isDense: true,
                ),
                onChanged: (v) => setState(() => _query = v),
              ),
            ),
            const SizedBox(height: 8),
            Flexible(
              child: list.isEmpty
                  ? const Padding(
                      padding: EdgeInsets.all(24),
                      child: Text(
                        'No accounts match.',
                        textAlign: TextAlign.center,
                      ),
                    )
                  : ListView.builder(
                      shrinkWrap: true,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      itemCount: list.length,
                      itemBuilder: (_, i) {
                        final a = list[i];
                        final tot = _totals[a.id];
                        final selected = a.id == current;
                        final balance = tot == null ? 0.0 : tot.$1 - tot.$2;
                        final count = tot?.$3 ?? 0;
                        return ListTile(
                          selected: selected,
                          contentPadding: const EdgeInsets.fromLTRB(
                            12,
                            2,
                            6,
                            2,
                          ),
                          horizontalTitleGap: 12,
                          selectedTileColor: scheme.primary.withValues(
                            alpha: 0.08,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          leading: a.type != AccountType.expense
                              ? TypeIcon(a.type, size: 36)
                              : CircleAvatar(
                                  radius: 18,
                                  backgroundColor: selected
                                      ? AppTheme.brandColor
                                      : scheme.surfaceContainerHighest,
                                  foregroundColor: selected
                                      ? Colors.white
                                      : scheme.onSurface,
                                  child: Text(
                                    a.name.isEmpty
                                        ? '?'
                                        : a.name[0].toUpperCase(),
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                          title: Text(a.name, overflow: TextOverflow.ellipsis),
                          subtitle: a.isCashBook
                              ? Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    // A very large balance shrinks to fit rather than being cut off.
                                    FittedBox(
                                      fit: BoxFit.scaleDown,
                                      alignment: Alignment.centerLeft,
                                      child: BalanceText(
                                        balance,
                                        style: t.titleSmall,
                                      ),
                                    ),
                                    Text(
                                      '$count ${count == 1 ? 'entry' : 'entries'}'
                                      '${a.isShared ? '  ·  Shared' : ''}',
                                    ),
                                  ],
                                )
                              : Text(
                                  '${typeLabel(a)}${a.isShared ? '  ·  Shared' : ''}',
                                ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                tooltip: 'Share',
                                visualDensity: _actionDensity,
                                iconSize: 22,
                                icon: const Icon(Icons.person_add_alt_outlined),
                                onPressed: () => openSharing(context, a),
                              ),
                              IconButton(
                                tooltip: 'Rename',
                                visualDensity: _actionDensity,
                                iconSize: 22,
                                icon: const Icon(Icons.edit_outlined),
                                onPressed: () => _rename(a),
                              ),
                              IconButton(
                                tooltip: 'Delete',
                                visualDensity: _actionDensity,
                                iconSize: 22,
                                icon: const Icon(Icons.delete_outline_rounded),
                                color: AppTheme.errorColor,
                                onPressed: () => _delete(a),
                              ),
                            ],
                          ),
                          onTap: () async {
                            await ledger.selectAccount(a);
                            if (context.mounted) Navigator.pop(context);
                          },
                        );
                      },
                    ),
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: FilledButton.icon(
                onPressed: _add,
                icon: const Icon(Icons.add_rounded),
                label: const Text('Add account'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
