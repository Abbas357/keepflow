import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../services/receipt.dart';
import '../../state/rent_controller.dart';
import '../../state/settings_controller.dart';
import '../dues/receipt_card.dart';
import '../widgets/common.dart';
import 'rent_widgets.dart';

MoneyReceipt? receiptOf(BuildContext context, String tenancyId, String paymentId) {
  final rent = context.read<RentController>();
  final settings = context.read<SettingsController>();
  final t = rent.tenancy(tenancyId);
  final p = t?.payment(paymentId);
  if (t == null || p == null) return null;
  return rentReceipt(
    t,
    p,
    unit: rent.book.unitOf(t.id),
    issuer: rent.ledger.current?.name ?? 'Rent receipt',
    issuerLines: [settings.name, settings.address, settings.phone],
  );
}

Future<void> showRentReceipt(
  BuildContext context, {
  required String tenancyId,
  required String paymentId,
  bool fresh = false,
}) {
  final rent = context.read<RentController>();
  final settings = context.read<SettingsController>();
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    constraints: const BoxConstraints(maxWidth: 560),
    builder: (_) => MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: rent),
        ChangeNotifierProvider.value(value: settings),
      ],
      child: _ReceiptSheet(tenancyId: tenancyId, paymentId: paymentId, fresh: fresh),
    ),
  );
}

class _ReceiptSheet extends StatelessWidget {
  final String tenancyId;
  final String paymentId;
  final bool fresh;

  const _ReceiptSheet({required this.tenancyId, required this.paymentId, required this.fresh});

  Future<void> _delete(BuildContext context) async {
    final rent = context.read<RentController>();
    final p = rent.tenancy(tenancyId)?.payment(paymentId);
    if (p == null) return;
    final ok = await confirm(
      context,
      title: 'Delete this payment?',
      message: '${Fmt.money(p.amount)} on ${Fmt.dayShort(p.occurredAt)} no longer counts, and the months it paid are owed again.',
    );
    if (!ok || !context.mounted) return;
    Navigator.pop(context);
    await rent.deletePayment(p);
  }

  @override
  Widget build(BuildContext context) {
    final rent = context.watch<RentController>();
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final r = receiptOf(context, tenancyId, paymentId);
    if (r == null) {
      return const Padding(
        padding: EdgeInsets.all(24),
        child: EmptyState(icon: Icons.receipt_outlined, title: 'Payment deleted', message: 'This payment no longer counts.'),
      );
    }
    final tenant = rent.tenancy(tenancyId)?.person;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (fresh)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Row(
                  children: [
                    Icon(Icons.check_circle_rounded, color: c.inText),
                    const SizedBox(width: 8),
                    Expanded(child: Text('Rent collected: ${Fmt.money(r.amount)}', style: t.titleMedium)),
                  ],
                ),
              ),
            ReceiptCard(receipt: r),
            const SizedBox(height: 14),
            ReceiptButtons(
              receipt: r,
              person: tenant,
              color: rentColors(context).add,
              country: context.read<SettingsController>().country,
            ),
            if (rent.canEdit && !fresh)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () => _delete(context),
                  style: TextButton.styleFrom(foregroundColor: AppTheme.errorColor),
                  icon: const Icon(Icons.delete_outline_rounded, size: 18),
                  label: const Text('Delete payment'),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
