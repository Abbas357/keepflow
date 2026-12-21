import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../state/settings_controller.dart';
import '../../state/staff_controller.dart';
import '../dues/receipt_card.dart';
import '../widgets/common.dart';
import 'staff_widgets.dart';

Future<void> showSalarySlip(BuildContext context, {required String memberId, required DateTime month, double? paid}) {
  final staff = context.read<StaffController>();
  final settings = context.read<SettingsController>();
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    constraints: const BoxConstraints(maxWidth: 560),
    builder: (_) => MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: staff),
        ChangeNotifierProvider.value(value: settings),
      ],
      child: _SlipSheet(memberId: memberId, month: month, paid: paid),
    ),
  );
}

class _SlipSheet extends StatelessWidget {
  final String memberId;
  final DateTime month;
  final double? paid;

  const _SlipSheet({required this.memberId, required this.month, this.paid});

  @override
  Widget build(BuildContext context) {
    final staff = context.watch<StaffController>();
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final s = staff.member(memberId);
    final who = slipIssuer(context);
    final slip = s == null ? null : salarySlip(s, month, issuer: who.issuer, issuerLines: who.lines);
    if (s == null || slip == null) {
      return const Padding(
        padding: EdgeInsets.all(24),
        child: EmptyState(icon: Icons.receipt_outlined, title: 'No slip', message: 'This employee is no longer in the account.'),
      );
    }
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (paid != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Row(
                  children: [
                    Icon(Icons.check_circle_rounded, color: c.inText),
                    const SizedBox(width: 8),
                    Expanded(child: Text('Salary paid: ${Fmt.money(paid!)}', style: t.titleMedium)),
                  ],
                ),
              ),
            ReceiptCard(receipt: slip),
            const SizedBox(height: 14),
            ReceiptButtons(
              receipt: slip,
              person: s.person,
              color: staffColors(context).advance,
              country: context.read<SettingsController>().country,
            ),
          ],
        ),
      ),
    );
  }
}
