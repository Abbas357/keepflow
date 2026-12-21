import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../data/models/models.dart';
import '../../services/cloud_sync.dart';
import '../widgets/common.dart';
import 'invite_widgets.dart';

class InviteQrDialog extends StatefulWidget {
  final Account account;
  final AccountRole role;

  const InviteQrDialog({super.key, required this.account, required this.role});

  @override
  State<InviteQrDialog> createState() => _InviteQrDialogState();
}

class _InviteQrDialogState extends State<InviteQrDialog> {
  InviteCode? _code;
  bool _failed = false;
  bool _stopped = false;

  @override
  void initState() {
    super.initState();
    _make();
  }

  Future<void> _make() async {
    setState(() => _failed = false);
    try {
      final code = await context.read<CloudSync>().createInviteCode(widget.account.id, widget.role);
      if (mounted) setState(() => _code = code);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _stop() async {
    final code = _code;
    if (code == null) return;
    try {
      await context.read<CloudSync>().stopInviteCode(code.code);
      if (mounted) setState(() => _stopped = true);
    } catch (_) {
      if (mounted) toast(context, 'Could not stop it. Check the connection and try again.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final code = _code;
    final Widget body;
    if (_failed) {
      body = Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.cloud_off_outlined, size: 40, color: context.cash.muted),
          const SizedBox(height: 12),
          Text('A QR code needs the internet. Check the connection and try again.',
              style: t.bodyMedium, textAlign: TextAlign.center),
          const SizedBox(height: 12),
          OutlinedButton(onPressed: _make, child: const Text('Try again')),
        ],
      );
    } else if (code == null) {
      body = const SizedBox(height: 240, child: Center(child: CircularProgressIndicator()));
    } else if (_stopped) {
      body = Text('Stopped. Nobody else can join with this code.', style: t.bodyMedium, textAlign: TextAlign.center);
    } else {
      body = Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Dark on white in both themes, so every camera reads it.
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12)),
            child: QrImageView(data: inviteLink(code.code), size: 220, backgroundColor: Colors.white),
          ),
          const SizedBox(height: 14),
          Text('"${widget.account.name}", ${widget.role.label.toLowerCase()}', style: t.titleSmall, textAlign: TextAlign.center),
          const SizedBox(height: 8),
          Text(
            'In the Cash Flow app: Sharing, then Scan QR code. Or point any phone camera at it to open it in the browser.',
            style: t.bodySmall,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 6),
          Text('Works until ${Fmt.stamp(code.expiresAt)}, or until you stop it.',
              style: t.bodySmall, textAlign: TextAlign.center),
        ],
      );
    }

    return AlertDialog(
      title: const Text('Scan to join'),
      content: SizedBox(width: 300, child: body),
      actions: [
        if (code != null && !_stopped)
          TextButton(onPressed: _stop, child: const Text('Stop this code')),
        FilledButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Done')),
      ],
    );
  }
}
