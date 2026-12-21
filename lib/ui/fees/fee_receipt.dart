import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../services/receipt.dart';
import '../../state/fee_controller.dart';
import '../../state/settings_controller.dart';
import '../dues/receipt_card.dart';
import '../widgets/common.dart';
import 'fee_widgets.dart';

MoneyReceipt? feeReceiptOf(BuildContext context, String memberId, String receiptId) {
  final fees = context.read<FeeController>();
  final settings = context.read<SettingsController>();
  final s = fees.member(memberId);
  if (s == null) return null;
  return feeReceipt(
    s,
    receiptId,
    issuer: fees.ledger.current?.name ?? 'Fee receipt',
    issuerLines: [settings.name, settings.address, settings.phone],
  );
}

Future<void> showFeeReceipt(BuildContext context, {required String memberId, required String receiptId, bool fresh = false}) {
  final fees = context.read<FeeController>();
  final settings = context.read<SettingsController>();
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    constraints: const BoxConstraints(maxWidth: 560),
    builder: (_) => MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: fees),
        ChangeNotifierProvider.value(value: settings),
      ],
      child: _ReceiptSheet(memberId: memberId, receiptId: receiptId, fresh: fresh),
    ),
  );
}

class _ReceiptSheet extends StatelessWidget {
  final String memberId;
  final String receiptId;
  final bool fresh;

  const _ReceiptSheet({required this.memberId, required this.receiptId, required this.fresh});

  Future<void> _delete(BuildContext context, MoneyReceipt r) async {
    final fees = context.read<FeeController>();
    final ok = await confirm(
      context,
      title: 'Delete this receipt?',
      message:
          '${Fmt.money(r.amount)} on ${Fmt.dayShort(r.date)} no longer counts, and the months and charges it paid are owed again.',
    );
    if (!ok || !context.mounted) return;
    Navigator.pop(context);
    await fees.deleteReceipt(receiptId);
  }

  @override
  Widget build(BuildContext context) {
    final fees = context.watch<FeeController>();
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final r = feeReceiptOf(context, memberId, receiptId);
    if (r == null) {
      return const Padding(
        padding: EdgeInsets.all(24),
        child: EmptyState(icon: Icons.receipt_outlined, title: 'Receipt deleted', message: 'This payment no longer counts.'),
      );
    }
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
                    Expanded(child: Text('Fee collected: ${Fmt.money(r.amount)}', style: t.titleMedium)),
                  ],
                ),
              ),
            ReceiptCard(receipt: r),
            const SizedBox(height: 14),
            ReceiptButtons(
              receipt: r,
              person: fees.member(memberId)?.person,
              color: dueColors(context).add,
              country: context.read<SettingsController>().country,
            ),
            if (fees.canEdit && !fresh)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () => _delete(context, r),
                  style: TextButton.styleFrom(foregroundColor: AppTheme.errorColor),
                  icon: const Icon(Icons.delete_outline_rounded, size: 18),
                  label: const Text('Delete receipt'),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
