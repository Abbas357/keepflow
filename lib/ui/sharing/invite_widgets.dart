import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/config/cloud_config.dart';
import '../../core/routing/app_router.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/responsive.dart';
import '../../data/models/models.dart';
import '../../services/cloud_sync.dart';
import '../../services/notifier.dart';
import '../../state/ledger_controller.dart';
import '../parts.dart';
import '../widgets/common.dart';
import '../widgets/part.dart';

String inviteLink(String code) => '${CloudConfig.webAppUrl}join/$code';

final _codeInLink = RegExp(r'/join/([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12})');
final _bareCode = RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$');

String? inviteCodeFrom(String? text) {
  final t = text?.trim() ?? '';
  if (_bareCode.hasMatch(t)) return t.toLowerCase();
  return _codeInLink.firstMatch(t)?.group(1)?.toLowerCase();
}

/// Scanning works in the Android app; on the web, a phone's camera opens the link instead.
bool get canScanInvites => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

Future<void> scanInvite(BuildContext context) async {
  if (!await loadPart(context, inviteScanPart) || !context.mounted) return;
  final code = await Navigator.of(context).push<String>(
    MaterialPageRoute(builder: (_) => inviteScanPage()),
  );
  if (code != null && context.mounted) context.go(Routes.join(code));
}

Future<void> openAccount(BuildContext context, String id) async {
  final ledger = context.read<LedgerController>();
  final account = ledger.accounts.where((a) => a.id == id).firstOrNull;
  if (account != null) await ledger.selectAccount(account);
  if (context.mounted) context.go(Routes.account(id));
}

Future<void> acceptInvitation(BuildContext context, Invitation i) async {
  final cloud = context.read<CloudSync>();
  try {
    final id = await cloud.acceptInvitation(i);
    // So they hear about the other side's entries from now on.
    await Notifier.requestPermission();
    if (!context.mounted) return;
    toast(context, 'You joined "${i.accountName}"');
    await openAccount(context, id);
  } catch (_) {
    if (context.mounted) toast(context, 'Could not accept. Check the connection and try again.');
  }
}

Future<void> declineInvitation(BuildContext context, Invitation i) async {
  final ok = await confirm(
    context,
    title: 'Decline "${i.accountName}"?',
    message: '${i.invitedBy.isEmpty ? 'The owner' : i.invitedBy} will see that you declined. '
        'They can invite you again later.',
    confirmLabel: 'Decline',
  );
  if (!ok || !context.mounted) return;
  try {
    await context.read<CloudSync>().declineInvitation(i);
  } catch (_) {
    if (context.mounted) toast(context, 'Could not decline. Check the connection and try again.');
  }
}

class InvitationCard extends StatelessWidget {
  final Invitation invitation;

  const InvitationCard({super.key, required this.invitation});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final i = invitation;
    final who = i.invitedBy.isEmpty ? 'Someone' : i.invitedBy;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 10, 10),
      decoration: BoxDecoration(
        color: scheme.primary.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(AppTheme.radius),
        border: Border.all(color: scheme.primary.withValues(alpha: 0.25)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.mail_outline_rounded, color: scheme.primary),
              const SizedBox(width: 12),
              Expanded(
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(text: who, style: const TextStyle(fontWeight: FontWeight.w600)),
                      const TextSpan(text: ' shared '),
                      TextSpan(text: i.accountName, style: const TextStyle(fontWeight: FontWeight.w600)),
                      TextSpan(text: ' with you. ${i.role.label}.'),
                    ],
                  ),
                  style: t.bodyMedium,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(onPressed: () => declineInvitation(context, i), child: const Text('Decline')),
              const SizedBox(width: 8),
              FilledButton(onPressed: () => acceptInvitation(context, i), child: const Text('Accept')),
            ],
          ),
        ],
      ),
    );
  }
}

Future<void> showInviteQr(BuildContext context, Account account, AccountRole role) async {
  if (!await loadPart(context, inviteQrPart) || !context.mounted) return;
  await showDialog<void>(context: context, builder: (_) => inviteQrDialog(account, role));
}

class InvitationBanner extends StatelessWidget {
  const InvitationBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final list = context.watch<CloudSync?>()?.invitations ?? const <Invitation>[];
    if (list.isEmpty) return const SizedBox.shrink();
    final more = list.length - 1;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      child: MaxWidth(
        maxWidth: 940,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            InvitationCard(invitation: list.first),
            if (more > 0)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: () => context.go(Routes.sharing),
                  child: Text('$more more ${more == 1 ? 'invitation' : 'invitations'}'),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
