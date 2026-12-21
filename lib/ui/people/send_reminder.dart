import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../data/models/models.dart';

/// Cash Flow sends nothing itself, so it needs no sign-in and no setup.
Future<void> showSendReminder(
  BuildContext context, {
  Person? person,
  required String message,
  String subject = 'Payment reminder',
  String? title,
  String? country,
}) => showModalBottomSheet<void>(
  context: context,
  showDragHandle: true,
  isScrollControlled: true,
  constraints: const BoxConstraints(maxWidth: 560),
  builder: (_) => _SendReminder(
    to: [(person: person, name: person?.name ?? '', message: message)],
    subject: subject,
    title: title,
    country: country,
  ),
);

typedef ReminderTo = ({Person? person, String name, String message});

Future<void> showSendReminders(
  BuildContext context, {
  required List<ReminderTo> to,
  String subject = 'Payment reminder',
  String? country,
}) => showModalBottomSheet<void>(
  context: context,
  showDragHandle: true,
  isScrollControlled: true,
  isDismissible: false,
  constraints: const BoxConstraints(maxWidth: 560),
  builder: (_) => _SendReminder(to: to, subject: subject, country: country),
);

/// Empty when the number has no country code this phone can supply; WhatsApp then asks who to send it to.
String whatsappNumber(String phone, {String? country}) {
  final digits = phone.replaceAll(RegExp(r'[^0-9+]'), '');
  if (digits.startsWith('+')) return digits.substring(1).replaceAll('+', '');
  if (digits.startsWith('00')) return digits.substring(2);
  if (digits.startsWith('0') && country == 'PK') return normalizePhone(digits).substring(1);
  return '';
}

class _SendReminder extends StatefulWidget {
  final List<ReminderTo> to;
  final String subject;
  final String? title;
  final String? country;

  const _SendReminder({required this.to, required this.subject, this.title, this.country});

  @override
  State<_SendReminder> createState() => _SendReminderState();
}

class _SendReminderState extends State<_SendReminder> {
  late final _text = TextEditingController(text: widget.to.first.message);
  int _at = 0;
  int _sent = 0;

  bool get _walk => widget.to.length > 1;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _next({required bool sent}) {
    if (sent) _sent++;
    if (_at + 1 < widget.to.length) {
      setState(() {
        _at++;
        _text.text = widget.to[_at].message;
      });
      return;
    }
    final messenger = ScaffoldMessenger.of(context);
    Navigator.pop(context);
    messenger.showSnackBar(SnackBar(content: Text('$_sent of ${widget.to.length} reminders sent')));
  }

  Future<void> _open(Uri uri) async {
    final messenger = ScaffoldMessenger.of(context);
    if (!_walk) Navigator.pop(context);
    var ok = false;
    try {
      ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {}
    if (!ok) {
      messenger.showSnackBar(const SnackBar(content: Text('No app here can send that. Copy the message instead.')));
    } else if (_walk && mounted) {
      _next(sent: true);
    }
  }

  Future<void> _copy() async {
    final messenger = ScaffoldMessenger.of(context);
    if (!_walk) Navigator.pop(context);
    await Clipboard.setData(ClipboardData(text: _text.text));
    messenger.showSnackBar(const SnackBar(content: Text('Reminder copied')));
    if (_walk && mounted) _next(sent: true);
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final to = widget.to[_at];
    final p = to.person;
    final number = p?.phone ?? '';
    final email = p?.email ?? '';
    final phone = number.replaceAll(RegExp(r'[^0-9+]'), '');
    final wa = whatsappNumber(number, country: widget.country);
    final mobile = defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS;
    // Spaces as %20: a + from the usual query encoding shows as a plus in some apps.
    String body() => Uri.encodeComponent(_text.text);

    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(child: Text(widget.title ?? 'Remind ${to.name}', style: t.titleLarge)),
                  if (_walk) Text('${_at + 1} of ${widget.to.length}', style: t.labelLarge),
                ],
              ),
              if (_walk) ...[
                const SizedBox(height: 8),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(value: (_at + 1) / widget.to.length, minHeight: 5),
                ),
                const SizedBox(height: 8),
              ],
              const SizedBox(height: 4),
              Text(
                _walk
                    ? 'Sent from your own apps. Once sent, the next one comes up.'
                    : 'Sent from your own apps. You can change the message first.',
                style: t.bodySmall,
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _text,
                minLines: 3,
                maxLines: 6,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(labelText: 'Message'),
              ),
              const SizedBox(height: 8),
              _Way(
                icon: Icons.chat_outlined,
                label: 'WhatsApp',
                detail: wa.isEmpty ? 'Choose who in WhatsApp' : '+$wa',
                onTap: () => _open(Uri.parse('https://wa.me/$wa?text=${body()}')),
              ),
              if (mobile)
                _Way(
                  icon: Icons.sms_outlined,
                  label: 'Text message',
                  detail: phone.isEmpty ? 'Choose who in your messages app' : number,
                  onTap: () => _open(Uri.parse('sms:$phone?body=${body()}')),
                ),
              _Way(
                icon: Icons.mail_outline_rounded,
                label: 'Email',
                detail: email.isEmpty ? 'Opens your email app' : email,
                onTap: () => _open(
                  Uri.parse('mailto:$email?subject=${Uri.encodeComponent(widget.subject)}&body=${body()}'),
                ),
              ),
              _Way(icon: Icons.copy_rounded, label: 'Copy the message', onTap: _copy),
              if (_walk)
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    TextButton(onPressed: () => Navigator.pop(context), child: const Text('Stop')),
                    Flexible(
                      child: TextButton.icon(
                        onPressed: () => _next(sent: false),
                        icon: const Icon(Icons.skip_next_rounded),
                        label: Text(
                          _at + 1 < widget.to.length ? 'Skip ${to.name}' : 'Skip and finish',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Way extends StatelessWidget {
  final IconData icon;
  final String label;
  final String? detail;
  final VoidCallback onTap;

  const _Way({required this.icon, required this.label, this.detail, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 4),
      leading: CircleAvatar(
        backgroundColor: scheme.primary.withValues(alpha: 0.12),
        foregroundColor: scheme.primary,
        child: Icon(icon, size: 20),
      ),
      title: Text(label),
      subtitle: detail == null ? null : Text(detail!, maxLines: 1, overflow: TextOverflow.ellipsis),
      trailing: const Icon(Icons.chevron_right_rounded),
      onTap: onTap,
    );
  }
}
