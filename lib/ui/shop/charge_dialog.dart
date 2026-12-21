import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/days.dart';
import '../../core/utils/formatters.dart';
import '../../data/models/models.dart';
import '../../state/shop_controller.dart';
import 'customers_view.dart';
import 'sales_view.dart';
import 'sell_view.dart';
import 'shop_widgets.dart';

Future<void> openCharge(BuildContext context) async {
  final shop = shopOf(context);
  final messenger = ScaffoldMessenger.of(context);
  final nav = Navigator.of(context);
  final sale = await showDialog<ShopSale>(
    context: context,
    builder: (_) => ChangeNotifierProvider.value(value: shop, child: const _Charge()),
  );
  if (sale == null || !context.mounted) return;
  final change = sale.change >= 0.005 ? '. Change ${Fmt.money(sale.change)}' : '';
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text('Sale ${sale.number} saved$change'),
        // Gone by itself, so it never covers the next sale.
        persist: false,
        duration: const Duration(seconds: 5),
        action: SnackBarAction(
          label: 'Receipt',
          onPressed: () {
            // The sell screen may be gone by now, after a change of tab.
            final at = context.mounted ? context : (nav.mounted ? nav.context : null);
            if (at != null) unawaited(openReceipt(at, sale, shop: shop));
          },
        ),
      ),
    );
}

class _Charge extends StatefulWidget {
  const _Charge();

  @override
  State<_Charge> createState() => _ChargeState();
}

class _ChargeState extends State<_Charge> {
  /// Null is credit: some or all of it is owed.
  PayMethod? _method = PayMethod.cash;
  final _received = TextEditingController();
  final _paidNow = TextEditingController();
  DateTime? _due;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _received.dispose();
    _paidNow.dispose();
    super.dispose();
  }

  double get _total => context.read<ShopController>().ticket.total;

  static List<double> _notes(double total) {
    final out = <double>{};
    for (final n in [10, 50, 100, 500, 1000, 5000]) {
      final up = (total / n).ceil() * n.toDouble();
      if (up > total + 0.005) out.add(up);
    }
    return (out.toList()..sort()).take(4).toList();
  }

  Future<void> _done() async {
    if (_saving) return;
    final shop = context.read<ShopController>();
    final total = _total;
    double? paid;
    var received = 0.0;
    if (_method == PayMethod.cash) {
      received = readAmount(_received.text) ?? total;
      if (received < total - 0.005) {
        setState(() => _error = 'Short by ${Fmt.money(total - received)}. Choose Credit to owe the rest.');
        return;
      }
    } else if (_method == null) {
      if (shop.person(shop.ticket.customerId) == null) {
        setState(() => _error = 'Choose who is buying on credit.');
        return;
      }
      paid = readAmount(_paidNow.text) ?? 0;
      if (paid >= total - 0.005) {
        setState(() => _error = 'That pays it all. Choose Cash instead.');
        return;
      }
      received = paid;
    }
    setState(() => _saving = true);
    final sale = await shop.charge(method: _method ?? PayMethod.cash, paid: paid, received: received, dueOn: _due);
    if (mounted) Navigator.of(context).pop(sale);
  }

  @override
  Widget build(BuildContext context) {
    final shop = context.watch<ShopController>();
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final scheme = Theme.of(context).colorScheme;
    final total = shop.ticket.total;
    final customer = shop.person(shop.ticket.customerId);
    final received = readAmount(_received.text);
    final change = received == null ? 0.0 : received - total;
    final paidNow = readAmount(_paidNow.text) ?? 0;

    Widget methodTile(PayMethod? m, String label) {
      final on = _method == m;
      return Expanded(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 3),
          child: Material(
            color: on ? scheme.primary.withValues(alpha: 0.10) : Colors.transparent,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(color: on ? scheme.primary : c.hairline, width: on ? 1.6 : 1),
            ),
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () => setState(() {
                _method = m;
                _error = null;
              }),
              child: SizedBox(
                height: 62,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(payIcon(m), size: 22, color: on ? scheme.primary : c.muted),
                    const SizedBox(height: 4),
                    Text(
                      label,
                      style: t.labelMedium?.copyWith(
                        color: on ? scheme.primary : null,
                        fontWeight: on ? FontWeight.w700 : FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    final List<Widget> details = switch (_method) {
      PayMethod.cash => [
        AmountField(
          controller: _received,
          label: 'Cash received',
          autofocus: true,
          onChanged: (_) => setState(() => _error = null),
          onSubmitted: (_) => _done(),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            ActionChip(label: const Text('Exact'), onPressed: () => setState(() => _received.text = qtyText(total))),
            for (final n in _notes(total))
              ActionChip(label: Text(Fmt.money(n)), onPressed: () => setState(() => _received.text = qtyText(n))),
          ],
        ),
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: BoxDecoration(
            color: change < -0.005 ? c.outSoft : c.inSoft,
            borderRadius: BorderRadius.circular(AppTheme.radius),
          ),
          child: Row(
            children: [
              Text(
                change < -0.005 ? 'Still to pay' : 'Change to give back',
                style: t.titleSmall?.copyWith(color: change < -0.005 ? c.outText : c.inText),
              ),
              const Spacer(),
              Text(
                Fmt.money(change.abs() < 0.005 ? 0 : change.abs()),
                style: moneyStyle(
                  t.headlineSmall,
                  color: change < -0.005 ? c.outText : c.inText,
                  weight: FontWeight.w800,
                ),
              ),
            ],
          ),
        ),
      ],
      null => [
        Material(
          color: Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppTheme.radius),
            side: BorderSide(color: c.hairline),
          ),
          child: ListTile(
            leading: Icon(customer == null ? Icons.person_add_alt_1_outlined : Icons.person_rounded),
            title: Text(customer?.name ?? 'Choose the customer'),
            subtitle: customer == null
                ? null
                : Text(() {
                    final owes = shop.credit.person(customer.id);
                    return owes == null || !owes.theyOwe
                        ? 'Owes nothing now'
                        : 'Already owes ${Fmt.money(owes.balance)}';
                  }()),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () async {
              final p = await pickPerson(context, title: 'Customer');
              if (p != null) {
                shop.setCustomer(p.id);
                setState(() => _error = null);
              }
            },
          ),
        ),
        const SizedBox(height: 12),
        AmountField(
          controller: _paidNow,
          label: 'Paid now (optional, in cash)',
          onChanged: (_) => setState(() => _error = null),
          onSubmitted: (_) => _done(),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text('Due', style: t.labelLarge),
            for (final (label, days) in [('No date', 0), ('1 week', 7), ('2 weeks', 14), ('1 month', 30)])
              ChoiceChip(
                label: Text(label),
                selected: days == 0 ? _due == null : _due == dayAfter(DateTime.now(), days),
                onSelected: (_) =>
                    setState(() => _due = days == 0 ? null : dayAfter(DateTime.now(), days)),
              ),
          ],
        ),
        const SizedBox(height: 12),
        Text(
          '${Fmt.money(math.max(0, total - paidNow))} goes on ${customer?.name ?? 'their'}${customer == null ? '' : "'s"} credit.',
          style: t.bodyMedium?.copyWith(color: c.muted),
        ),
      ],
      final m => [
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(color: c.inSoft, borderRadius: BorderRadius.circular(AppTheme.radius)),
          child: Row(
            children: [
              Icon(payIcon(m), color: c.inText),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  'Take ${Fmt.money(total)} by ${m.label.toLowerCase()}, then press Done.',
                  style: t.bodyMedium?.copyWith(color: c.inText),
                ),
              ),
            ],
          ),
        ),
      ],
    };

    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.enter): _done},
      child: Dialog(
        insetPadding: const EdgeInsets.all(16),
        clipBehavior: Clip.antiAlias,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Text('Charge', style: t.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
                    const Spacer(),
                    IconButton(
                      tooltip: 'Back to the ticket',
                      icon: const Icon(Icons.close_rounded),
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
                Text('Total to pay', style: t.labelLarge?.copyWith(color: c.muted)),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(Fmt.money(total), style: moneyStyle(t.displaySmall, weight: FontWeight.w800)),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    methodTile(PayMethod.cash, 'Cash'),
                    methodTile(PayMethod.card, 'Card'),
                    methodTile(PayMethod.bank, 'Bank'),
                    methodTile(PayMethod.wallet, 'Wallet'),
                    methodTile(null, 'Credit'),
                  ],
                ),
                const SizedBox(height: 18),
                ...details,
                if (_error != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    _error!,
                    style: t.bodyMedium?.copyWith(color: c.outText, fontWeight: FontWeight.w600),
                  ),
                ],
                const SizedBox(height: 18),
                ChargeButton(
                  label: _saving ? 'Saving' : 'Done',
                  total: _method == null ? paidNow : total,
                  enabled: !_saving,
                  onTap: _done,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
