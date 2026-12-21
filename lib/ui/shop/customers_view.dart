import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../data/models/models.dart';
import '../../services/contact_picker.dart';
import '../../state/debts.dart';
import '../../state/ledger_controller.dart';
import '../../state/settings_controller.dart';
import '../../state/shop_controller.dart';
import '../debt/debt_widgets.dart';
import '../debt/person_pane.dart';
import '../people/person_fields.dart';
import '../people/send_reminder.dart';
import '../widgets/common.dart';
import '../widgets/lazy_rows.dart';
import 'sales_view.dart';
import 'shop_widgets.dart';

enum _Show {
  all('All'),
  owe('Owe you'),
  owed('You owe'),
  due('Due');

  final String label;
  const _Show(this.label);
}

class CustomersView extends StatefulWidget {
  final PreferredSizeWidget tabs;

  const CustomersView({super.key, required this.tabs});

  @override
  State<CustomersView> createState() => _CustomersViewState();
}

class _CustomersViewState extends State<CustomersView> {
  final _search = TextEditingController();
  _Show _show = _Show.all;
  String? _selected;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  bool _keep(PersonDebt d, _Show s, DateTime now) => switch (s) {
    _Show.all => true,
    _Show.owe => d.theyOwe,
    _Show.owed => d.iOwe,
    _Show.due => d.status(now).index <= DebtStatus.dueSoon.index && !d.isSettled,
  };

  @override
  Widget build(BuildContext context) {
    final shop = context.watch<ShopController>();
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final now = DateTime.now();
    final q = _search.text.trim().toLowerCase();
    final base = [
      for (final d in shop.credit.people)
        if (q.isEmpty || d.person.name.toLowerCase().contains(q) || d.person.phone.contains(q)) d,
    ];
    final list = [
      for (final d in base)
        if (_keep(d, _show, now)) d,
    ];

    final totals = Padding(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
      child: Row(
        children: [
          Expanded(
            child: Kpi(
              label: 'Customers owe you',
              value: Fmt.money(shop.credit.toGet),
              color: c.inText,
              icon: takeIcon,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Kpi(
              label: 'You owe suppliers',
              value: Fmt.money(shop.credit.toGive),
              color: c.outText,
              icon: giveIcon,
            ),
          ),
        ],
      ),
    );

    return ShopScaffold(
      tabs: widget.tabs,
      fab: shop.canEdit
          ? FloatingActionButton.extended(
              onPressed: () async {
                final p = await addShopPerson(context);
                if (p != null && context.mounted) _open(context, p.id);
              },
              icon: const Icon(Icons.person_add_alt_1_outlined),
              label: const Text('Add'),
            )
          : null,
      body: LayoutBuilder(
        builder: (context, box) {
          final beside = box.maxWidth >= 900;
          final chosen = beside ? (list.where((d) => d.person.id == _selected).firstOrNull ?? list.firstOrNull) : null;
          final column = Column(
            children: [
              totals,
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                child: TextField(
                  controller: _search,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                    hintText: 'Search by name or phone',
                    prefixIcon: Icon(Icons.search_rounded),
                    isDense: true,
                  ),
                ),
              ),
              SizedBox(
                height: 48,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  children: [
                    for (final s in _Show.values)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ChoiceChip(
                          label: Text(
                            '${s.label}  ${[for (final d in base)
                              if (_keep(d, s, now)) d].length}',
                          ),
                          selected: _show == s,
                          showCheckmark: false,
                          visualDensity: VisualDensity.compact,
                          onSelected: (_) => setState(() => _show = s),
                        ),
                      ),
                  ],
                ),
              ),
              Divider(height: 1, color: c.hairline),
              Expanded(
                child: list.isEmpty
                    ? EmptyState(
                        icon: Icons.people_alt_outlined,
                        title: shop.people.isEmpty ? 'No customers yet' : 'Nobody here',
                        message: shop.people.isEmpty
                            ? 'Add customers who buy on credit, and suppliers you buy stock from. '
                                  'Choose a customer on the ticket to sell on credit.'
                            : 'Nobody matches.',
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.only(bottom: 88).clearOfSystemBars(context),
                        itemCount: list.length,
                        separatorBuilder: (_, _) => Divider(height: 1, indent: 72, color: c.hairline),
                        itemBuilder: (context, i) {
                          final d = list[i];
                          return Material(
                            color: d.person.id == chosen?.person.id
                                ? Theme.of(context).colorScheme.primary.withValues(alpha: 0.08)
                                : Colors.transparent,
                            child: ListTile(
                              contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                              leading: DebtAvatar(d),
                              title: Text(d.person.name, style: t.bodyLarge?.copyWith(fontWeight: FontWeight.w600)),
                              subtitle: Padding(
                                padding: const EdgeInsets.only(top: 4),
                                child: Align(alignment: Alignment.centerLeft, child: DueChip(d)),
                              ),
                              trailing: OwedAmount(d),
                              onTap: () =>
                                  beside ? setState(() => _selected = d.person.id) : _open(context, d.person.id),
                            ),
                          );
                        },
                      ),
              ),
            ],
          );
          if (!beside) return column;
          return Row(
            children: [
              SizedBox(width: box.maxWidth >= 1200 ? 440 : 380, child: column),
              VerticalDivider(width: 1, color: c.hairline),
              Expanded(
                child: chosen == null
                    ? const EmptyState(
                        icon: Icons.person_outline_rounded,
                        title: 'Pick someone',
                        message: 'What they owe, or what you owe them, shows here.',
                      )
                    : _PersonPane(key: ValueKey(chosen.person.id), personId: chosen.person.id),
              ),
            ],
          );
        },
      ),
    );
  }

  void _open(BuildContext context, String personId) {
    final shop = shopOf(context);
    if (MediaQuery.sizeOf(context).width >= 900) {
      setState(() => _selected = personId);
      return;
    }
    unawaited(
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => ChangeNotifierProvider.value(
            value: shop,
            child: Scaffold(
              appBar: AppBar(title: Text(shop.person(personId)?.name ?? 'Customer')),
              body: _PersonPane(personId: personId, onGone: () => Navigator.maybePop(context)),
            ),
          ),
        ),
      ),
    );
  }
}

class _PersonPane extends StatefulWidget {
  final String personId;
  final VoidCallback? onGone;

  const _PersonPane({super.key, required this.personId, this.onGone});

  @override
  State<_PersonPane> createState() => _PersonPaneState();
}

class _PersonPaneState extends State<_PersonPane> {
  Future<List<ShopSale>>? _sales;
  int _loadedAt = -1;

  Future<void> _pay(ShopController shop, Person person, EntryType type, double suggest) async {
    final amount = TextEditingController(text: suggest > 0 ? qtyText((suggest * 100).roundToDouble() / 100) : '');
    var method = PayMethod.cash;
    final theyPay = type == EntryType.cashIn;
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) => AlertDialog(
          title: Text(theyPay ? '${person.name} paid you' : 'You paid ${person.name}'),
          content: SizedBox(
            width: 400,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AmountField(controller: amount, label: 'Amount', autofocus: true),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final m in PayMethod.values)
                      ChoiceChip(
                        avatar: Icon(payIcon(m), size: 18),
                        label: Text(m.label),
                        selected: method == m,
                        showCheckmark: false,
                        onSelected: (_) => setState(() => method = m),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  theyPay ? 'A Cash In line is added to the cash book.' : 'A Cash Out line is added to the cash book.',
                  style: Theme.of(ctx).textTheme.bodySmall?.copyWith(color: ctx.cash.muted),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            FilledButton(
              onPressed: () async {
                final v = readAmount(amount.text);
                if (v == null || v <= 0) return;
                Navigator.pop(ctx);
                await shop.pay(person, type, v, method: method);
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _remove(ShopController shop, PersonDebt d) async {
    if (!d.isSettled) {
      toast(context, 'Settle what is owed first');
      return;
    }
    final ok = await confirm(
      context,
      title: 'Remove ${d.person.name}?',
      message: 'Old sales keep their receipts, with no name on them.',
      confirmLabel: 'Remove',
    );
    if (!ok) return;
    await shop.deletePerson(d.person);
    widget.onGone?.call();
  }

  @override
  Widget build(BuildContext context) {
    final shop = context.watch<ShopController>();
    final d = shop.credit.person(widget.personId);
    if (d == null) {
      return const EmptyState(
        icon: Icons.person_off_outlined,
        title: 'Not here any more',
        message: 'This person was removed.',
      );
    }
    final revision = context.select<LedgerController, int>((l) => l.revision);
    if (_sales == null || revision != _loadedAt) {
      _loadedAt = revision;
      _sales = shop.sales(customerId: d.person.id);
    }
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final colors = debtColors(context);
    final person = d.person;
    final payments = {for (final p in shop.paymentsOf(person.id)) p.id: p};
    final entries = d.entries.reversed.toList();

    return LazyList(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 32).clearOfSystemBars(context),
      head: [
        Row(
          children: [
            PersonAvatar(person, radius: 28),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(person.name, style: t.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
                  if (person.phone.isNotEmpty) Text(person.phone, style: t.bodyMedium?.copyWith(color: c.muted)),
                ],
              ),
            ),
            if (shop.canEdit)
              PopupMenuButton<String>(
                tooltip: 'More',
                onSelected: (v) async {
                  if (v == 'edit') {
                    final changed = await editPerson(context, person);
                    if (changed != null) await shop.updatePerson(changed);
                  }
                  if (v == 'remove') await _remove(shop, d);
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'edit', child: Text('Edit')),
                  PopupMenuItem(value: 'remove', child: Text('Remove')),
                ],
              ),
          ],
        ),
        const SizedBox(height: 18),
        SectionCard(
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      d.theyOwe ? 'Owes you' : (d.iOwe ? 'You owe' : 'All settled'),
                      style: t.labelLarge?.copyWith(color: c.muted),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      Fmt.money(d.balance.abs()),
                      style: moneyStyle(t.headlineSmall, color: d.theyOwe ? c.inText : (d.iOwe ? c.outText : null)),
                    ),
                  ],
                ),
              ),
              DueChip(d),
            ],
          ),
        ),
        if (shop.canEdit) ...[
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: DebtButton(
                  label: 'Got paid',
                  icon: takeIcon,
                  color: colors.take,
                  onTap: () => _pay(shop, person, EntryType.cashIn, d.theyOwe ? d.balance : 0),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: DebtButton(
                  label: 'Paid them',
                  icon: giveIcon,
                  color: colors.give,
                  onTap: () => _pay(shop, person, EntryType.cashOut, d.iOwe ? -d.balance : 0),
                ),
              ),
            ],
          ),
        ],
        if (d.theyOwe) ...[
          const SizedBox(height: 10),
          OutlinedButton.icon(
            onPressed: () {
              final settings = context.read<SettingsController>();
              showSendReminder(
                context,
                person: person,
                message: debtReminderMessage(d, shop.ledger.current?.name ?? settings.displayName),
                country: settings.country,
              );
            },
            style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(46)),
            icon: const Icon(Icons.send_outlined),
            label: const Text('Send a reminder'),
          ),
        ],
        const SizedBox(height: 22),
        if (entries.isNotEmpty) ...[
          Text('Credit', style: t.titleSmall),
          const SizedBox(height: 4),
        ],
      ],
      count: entries.length,
      row: (_, i) {
        final e = entries[i];
        return ListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          leading: CircleAvatar(
            radius: 16,
            backgroundColor: e.type == EntryType.cashIn ? c.inSoft : c.outSoft,
            child: Icon(
              switch (e.kind) {
                DebtKind.give => giveIcon,
                DebtKind.take => takeIcon,
                DebtKind.settle => settleIcon,
              },
              size: 16,
              color: e.type == EntryType.cashIn ? c.inText : c.outText,
            ),
          ),
          title: Text(switch (e.kind) {
            DebtKind.give => '${e.note} on credit',
            DebtKind.take => 'Stock bought on credit',
            DebtKind.settle when e.note == 'Returned' => 'Items returned',
            DebtKind.settle =>
              e.type == EntryType.cashIn
                  ? 'Paid you (${e.note.toLowerCase()})'
                  : 'You paid (${e.note.toLowerCase()})',
          }),
          subtitle: Text(
            [Fmt.stamp(e.occurredAt), if (e.dueOn != null) 'due ${Fmt.dayShort(e.dueOn!)}'].join('  ·  '),
          ),
          trailing: Text(Fmt.money(e.amount), style: moneyStyle(t.bodyLarge)),
          onTap: e.kind == DebtKind.give
              ? () async {
                  final s = await shop.repo.sale(e.id);
                  if (s != null && context.mounted) await openReceipt(context, s);
                }
              : payments.containsKey(e.id) && shop.canEdit
              ? () async {
                  final ok = await confirm(
                    context,
                    title: 'Remove this payment?',
                    message: 'Its line in the cash book is removed too.',
                    confirmLabel: 'Remove',
                  );
                  if (ok) await shop.deletePayment(payments[e.id]!);
                }
              : null,
        );
      },
      tail: [
        if (entries.isNotEmpty) const SizedBox(height: 18),
        FutureBuilder<List<ShopSale>>(
          future: _sales,
          builder: (context, snap) {
            final sales = snap.data ?? const <ShopSale>[];
            if (sales.isEmpty) return const SizedBox.shrink();
            final spent = sales.fold(0.0, (s, x) => s + x.total - x.refunded);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Text('Sales', style: t.titleSmall),
                    const Spacer(),
                    Text('${sales.length} for ${Fmt.money(spent)}', style: t.bodySmall?.copyWith(color: c.muted)),
                  ],
                ),
                const SizedBox(height: 4),
                for (final s in sales.take(50))
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    leading: Icon(payIcon(s.onCredit && s.paid < 0.005 ? null : s.method), color: c.muted),
                    title: Text('Sale ${s.number}'),
                    subtitle: Text('${Fmt.stamp(s.occurredAt)}  ·  ${s.payLabel}'),
                    trailing: Text(Fmt.money(s.total), style: moneyStyle(t.bodyLarge)),
                    onTap: () => openReceipt(context, s),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}

Future<Person?> pickPerson(BuildContext context, {String title = 'Customer'}) {
  final shop = shopOf(context);
  final query = TextEditingController();
  return showDialog<Person>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) {
        final q = query.text.trim().toLowerCase();
        final list = [
          for (final d in shop.credit.people)
            if (q.isEmpty || d.person.name.toLowerCase().contains(q) || d.person.phone.contains(q)) d,
        ];
        return AlertDialog(
          title: Text(title),
          contentPadding: const EdgeInsets.fromLTRB(12, 16, 12, 0),
          content: SizedBox(
            width: 420,
            height: 440,
            child: Column(
              children: [
                TextField(
                  controller: query,
                  autofocus: true,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search_rounded),
                    hintText: 'Name or phone',
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 8),
                if (shop.canEdit)
                  ListTile(
                    leading: const CircleAvatar(child: Icon(Icons.person_add_alt_1_outlined)),
                    title: Text(q.isEmpty ? 'Add someone new' : 'Add "${query.text.trim()}"'),
                    onTap: () async {
                      final nav = Navigator.of(ctx);
                      final p = await addShopPerson(ctx, name: query.text.trim(), shop: shop);
                      if (p != null) nav.pop(p);
                    },
                  ),
                Expanded(
                  child: ListView.builder(
                    itemCount: list.length,
                    itemBuilder: (_, i) {
                      final d = list[i];
                      return ListTile(
                        leading: DebtAvatar(d),
                        title: Text(d.person.name),
                        subtitle: d.person.phone.isEmpty ? null : Text(d.person.phone),
                        trailing: d.isSettled ? null : OwedAmount(d),
                        onTap: () => Navigator.pop(ctx, d.person),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel'))],
        );
      },
    ),
  );
}

Future<Person?> addShopPerson(BuildContext context, {String name = '', ShopController? shop}) async {
  shop ??= shopOf(context);
  final nameField = TextEditingController(text: name);
  final phone = TextEditingController();
  String? error;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) => AlertDialog(
        title: const Text('New customer or supplier'),
        content: SizedBox(
          width: 400,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: nameField,
                autofocus: true,
                textCapitalization: TextCapitalization.words,
                decoration: InputDecoration(
                  labelText: 'Name',
                  errorText: error,
                  suffixIcon: ContactPicker.supported
                      ? IconButton(
                          tooltip: 'From contacts',
                          icon: const Icon(Icons.contacts_outlined),
                          onPressed: () async {
                            final picked = await ContactPicker.pick();
                            if (picked == null) return;
                            setState(() {
                              if (picked.name.isNotEmpty) nameField.text = picked.name;
                              if (picked.phone.isNotEmpty) phone.text = picked.phone;
                            });
                          },
                        )
                      : null,
                ),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: phone,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(
                  labelText: 'Phone (optional)',
                  helperText: 'For reminders and receipts',
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(
            onPressed: () {
              if (nameField.text.trim().isEmpty) {
                setState(() => error = 'Type a name');
                return;
              }
              Navigator.pop(ctx, true);
            },
            child: const Text('Add'),
          ),
        ],
      ),
    ),
  );
  if (ok != true) return null;
  return shop.addPerson(name: nameField.text.trim(), phone: phone.text.trim());
}
