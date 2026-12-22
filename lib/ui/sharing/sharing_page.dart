import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../data/models/models.dart';
import '../../services/cloud_sync.dart';
import '../../services/notifier.dart';
import '../../state/app_controller.dart';
import '../../state/settings_controller.dart';
import '../navigation/profile_footer.dart';
import 'invite_widgets.dart';
import '../widgets/common.dart';
import '../widgets/google_button.dart';

Future<void> openSharing(BuildContext context, Account account) async {
  final cloud = context.read<CloudSync?>();
  if (cloud != null && cloud.signedIn) {
    await openAdaptive(context, SharingPage(account: account));
    return;
  }
  await showDialog<void>(
    context: context,
    builder: (ctx) {
      final t = Theme.of(ctx).textTheme;
      return AlertDialog(
        icon: const Icon(Icons.group_add_outlined),
        title: const Text('Connect with Google to share'),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Your categories are saved only on this device. To share '
                '"${account.name}", sign in with Google. Your categories are then saved online, '
                'so they are not lost, and the people you share with see every sub-category and note in it.',
                style: t.bodyMedium,
              ),
              if (cloud != null) ...[
                const SizedBox(height: 16),
                GoogleButton(
                  onPressed: () {
                    Navigator.of(ctx).pop();
                    signInWithGoogle(context, cloud);
                  },
                ),
              ],
            ],
          ),
        ),
        actions: [TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Not now'))],
      );
    },
  );
}

class SharingPage extends StatefulWidget {
  final Account account;

  const SharingPage({super.key, required this.account});

  @override
  State<SharingPage> createState() => _SharingPageState();
}

class _SharingPageState extends State<SharingPage> {
  static final _emailShape = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');

  final _email = TextEditingController();
  AccountRole _role = AccountRole.editor;
  String? _emailError;
  List<AccountMember>? _members;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _email.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final m = await context.read<AppController>().repo.members(widget.account.id);
    if (mounted) setState(() => _members = m);
  }

  Future<void> _invite(CloudSync cloud) async {
    final address = _email.text.trim().toLowerCase();
    String? problem;
    if (!_emailShape.hasMatch(address)) {
      problem = 'Type an email address, like ali.khan@gmail.com';
    } else if (address == cloud.email?.toLowerCase()) {
      problem = 'That is your own address';
    } else if (_members!.any((m) => m.email == address && m.status == MemberStatus.active)) {
      problem = 'They already have access';
    }
    setState(() => _emailError = problem);
    if (problem != null) return;

    final app = context.read<AppController>();
    await app.repo.inviteByEmail(accountId: widget.account.id, email: address, role: _role);
    await app.changed();
    _email.clear();
    await _load();
    // So they hear when the other side makes changes.
    await Notifier.requestPermission();
    if (mounted) {
      toast(context, 'Invitation sent to $address. They will see it when they open KeepFlow.');
    }
  }

  Future<void> _setRole(AccountMember m, AccountRole role) async {
    final app = context.read<AppController>();
    await app.repo.setMemberRole(m.id, role);
    await app.changed();
    await _load();
  }

  Future<void> _remove(AccountMember m) async {
    final ok = await confirm(
      context,
      title: m.isPending ? 'Cancel the invitation to ${m.label}?' : 'Remove ${m.label}?',
      message: m.isPending
          ? 'They will no longer see the invitation.'
          : 'They will no longer see "${widget.account.name}". What they added stays.',
      confirmLabel: m.isPending ? 'Cancel invitation' : 'Remove',
    );
    if (!ok || !mounted) return;
    final app = context.read<AppController>();
    await app.repo.removeMember(m);
    await app.changed();
    await _load();
  }

  Future<void> _leave(CloudSync cloud) async {
    final name = widget.account.name;
    final ok = await confirm(
      context,
      title: 'Leave "$name"?',
      message:
          'It, its sub-categories and its notes go from your devices. What you added stays for the others. '
          'To come back you need a new invitation.',
      confirmLabel: 'Leave',
    );
    if (!ok || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    try {
      await cloud.leaveCategory(widget.account.id);
      if (mounted) navigator.pop();
      messenger.showSnackBar(SnackBar(content: Text('You left "$name"')));
    } on Object {
      messenger.showSnackBar(
        const SnackBar(content: Text('Could not leave. Check the connection and try again.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final c = context.tone;
    final settings = context.watch<SettingsController>();
    final cloud = context.watch<CloudSync?>();
    final signedIn = cloud?.signedIn ?? false;
    final canManage = widget.account.role.canManage;
    final members = _members;

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(canManage ? 'Share category' : 'People in this category'),
            Text(widget.account.name, style: t.labelSmall),
          ],
        ),
      ),
      body: members == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16).clearOfSystemBars(context),
              children: [
                if (!signedIn) ...[
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: scheme.primary.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(AppTheme.radius),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          'Sign in with Google to share this category. The people you share it '
                          'with sign in too, and see every sub-category and note in it on their phone or the web. '
                          'Your categories are also saved online, so they are not lost.',
                          style: t.bodyMedium,
                        ),
                        if (cloud != null) ...[
                          const SizedBox(height: 12),
                          GoogleButton(onPressed: () => signInWithGoogle(context, cloud)),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),
                ] else if (canManage) ...[
                  Text('Invite someone', style: t.titleMedium),
                  const SizedBox(height: 10),
                  SegmentedButton<AccountRole>(
                    segments: const [
                      ButtonSegment(value: AccountRole.editor, icon: Icon(Icons.edit_outlined), label: Text('Can edit')),
                      ButtonSegment(value: AccountRole.viewer, icon: Icon(Icons.visibility_outlined), label: Text('View only')),
                    ],
                    selected: {_role},
                    onSelectionChanged: (v) => setState(() => _role = v.first),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _email,
                    keyboardType: TextInputType.emailAddress,
                    autocorrect: false,
                    textInputAction: TextInputAction.send,
                    onSubmitted: (_) => _invite(cloud!),
                    onChanged: (_) {
                      if (_emailError != null) setState(() => _emailError = null);
                    },
                    decoration: InputDecoration(
                      labelText: 'Their Gmail address',
                      hintText: 'ali.khan@gmail.com',
                      prefixIcon: const Icon(Icons.alternate_email_rounded),
                      errorText: _emailError,
                    ),
                  ),
                  const SizedBox(height: 10),
                  FilledButton.icon(
                    onPressed: () => _invite(cloud!),
                    icon: const Icon(Icons.send_rounded),
                    label: const Text('Send invitation'),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: () => showInviteQr(context, widget.account, _role),
                    icon: const Icon(Icons.qr_code_2_rounded),
                    label: const Text('Show QR code to scan'),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'By email: they see the invitation when they open KeepFlow and accept it. '
                    'By QR code: they scan it on their phone, there and then.',
                    style: t.bodySmall,
                  ),
                  const SizedBox(height: 24),
                ],
                Text('People', style: t.titleMedium),
                const SizedBox(height: 8),
                Card(
                  child: Column(
                    children: [
                      for (var i = 0; i < members.length; i++) ...[
                        if (i > 0) Divider(height: 1, indent: 72, color: c.hairline),
                        _MemberTile(
                          member: members[i],
                          canManage: canManage && members[i].role != AccountRole.owner,
                          onRole: (r) => _setRole(members[i], r),
                          onRemove: () => _remove(members[i]),
                        ),
                      ],
                    ],
                  ),
                ),
                if (signedIn && members.length > 1) ...[
                  const SizedBox(height: 20),
                  Card(
                    clipBehavior: Clip.antiAlias,
                    child: SwitchListTile(
                      secondary: const Icon(Icons.campaign_outlined),
                      title: const Text('Notices of changes'),
                      subtitle: const Text('On your phone, when someone else changes something in this category.'),
                      value: !settings.isMuted(widget.account.id),
                      onChanged: (on) => cloud!.setMuted(widget.account.id, !on),
                    ),
                  ),
                ],
                if (signedIn && widget.account.role != AccountRole.owner) ...[
                  const SizedBox(height: 12),
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: TextButton.icon(
                      onPressed: () => _leave(cloud!),
                      style: TextButton.styleFrom(foregroundColor: AppTheme.errorColor),
                      icon: const Icon(Icons.logout_rounded),
                      label: const Text('Leave this category'),
                    ),
                  ),
                ],
                const SizedBox(height: 20),
                Text('What each role can do', style: t.titleSmall),
                const SizedBox(height: 8),
                const _RoleHelp(
                  icon: Icons.edit_outlined,
                  title: 'Can edit',
                  text:
                      'Write, move and delete notes, and add, rename, arrange and delete sub-categories. '
                      'Only the owner renames or deletes the category itself, or invites people.',
                ),
                const _RoleHelp(
                  icon: Icons.visibility_outlined,
                  title: 'View only',
                  text:
                      'Read, search, copy and send every note in it, and set reminders of their own, but change nothing.',
                ),
              ],
            ),
    );
  }
}

class _MemberTile extends StatelessWidget {
  final AccountMember member;
  final bool canManage;
  final ValueChanged<AccountRole> onRole;
  final VoidCallback onRemove;

  const _MemberTile({
    required this.member,
    required this.canManage,
    required this.onRole,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final name = member.label;
    final status = switch (member.status) {
      MemberStatus.pending => 'Invited, has not answered yet',
      MemberStatus.declined => 'Declined',
      MemberStatus.active => member.role == AccountRole.owner ? 'Owner' : 'Has access',
    };
    return ListTile(
      leading: CircleAvatar(
        backgroundColor: member.role == AccountRole.owner
            ? AppTheme.brandColor
            : Theme.of(context).colorScheme.surfaceContainerHighest,
        foregroundColor: member.role == AccountRole.owner ? Colors.white : null,
        child: Text(name.isEmpty ? '?' : name[0].toUpperCase()),
      ),
      title: Text(name),
      subtitle: Text(
        [if (member.email.isNotEmpty && member.email != name) member.email, status].join('\n'),
        style: t.bodySmall,
      ),
      trailing: canManage
          ? PopupMenuButton<String>(
              tooltip: 'Change access',
              onSelected: (v) => v == 'remove' ? onRemove() : onRole(AccountRole.parse(v)),
              itemBuilder: (_) => [
                CheckedPopupMenuItem(
                  value: AccountRole.editor.name,
                  checked: member.role == AccountRole.editor,
                  child: const Text('Can edit'),
                ),
                CheckedPopupMenuItem(
                  value: AccountRole.viewer.name,
                  checked: member.role == AccountRole.viewer,
                  child: const Text('View only'),
                ),
                const PopupMenuDivider(),
                PopupMenuItem(
                  value: 'remove',
                  child: Text(
                    member.isPending ? 'Cancel invitation' : 'Remove',
                    style: const TextStyle(color: AppTheme.errorColor),
                  ),
                ),
              ],
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(member.role.label, style: t.labelLarge),
                    const Icon(Icons.arrow_drop_down_rounded),
                  ],
                ),
              ),
            )
          : Text(member.role.label, style: t.labelLarge),
    );
  }
}

class _RoleHelp extends StatelessWidget {
  final IconData icon;
  final String title;
  final String text;

  const _RoleHelp({required this.icon, required this.title, required this.text});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: context.tone.muted),
          const SizedBox(width: 12),
          Expanded(
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(text: '$title. ', style: const TextStyle(fontWeight: FontWeight.w600)),
                  TextSpan(text: text),
                ],
              ),
              style: t.bodyMedium,
            ),
          ),
        ],
      ),
    );
  }
}
