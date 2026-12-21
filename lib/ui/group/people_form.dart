import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/responsive.dart';
import '../../data/models/models.dart';
import '../../services/contact_picker.dart';
import '../../state/group_controller.dart';
import '../debt/debt_widgets.dart' show DebtButton;
import '../people/person_fields.dart';
import '../widgets/common.dart';
import 'group_widgets.dart';

Future<void> openGroupPeople(BuildContext context) {
  final c = context.read<GroupController>();
  return openAdaptive<void>(
    context,
    ChangeNotifierProvider.value(value: c, child: const GroupPeoplePage()),
    width: 580,
    height: 820,
  );
}

class _Draft {
  String name;
  String phone;
  String email = '';

  _Draft(this.name, {this.phone = ''});
}

/// Someone with expenses can only be marked as left.
class GroupPeoplePage extends StatefulWidget {
  const GroupPeoplePage({super.key});

  @override
  State<GroupPeoplePage> createState() => _GroupPeoplePageState();
}

class _GroupPeoplePageState extends State<GroupPeoplePage> {
  late final GroupController _c = context.read<GroupController>();
  late final bool _setUp = !_c.book.setUp;
  final _drafts = <_Draft>[];
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _nameFocus = FocusNode();
  String? _nameError, _listError;
  bool _saving = false;

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _nameFocus.dispose();
    super.dispose();
  }

  Future<void> _add({String? name, String? phone}) async {
    final n = (name ?? _name.text).trim();
    final ph = (phone ?? _phone.text).trim();
    if (n.isEmpty) {
      setState(() => _nameError = 'Enter a name');
      return;
    }
    if (_setUp) {
      setState(() => _drafts.add(_Draft(n, phone: ph)));
    } else {
      await _c.addPeople([(name: n, phone: ph, email: '', person: null)]);
    }
    _name.clear();
    _phone.clear();
    if (!mounted) return;
    setState(() {
      _nameError = null;
      _listError = null;
    });
    _nameFocus.requestFocus();
  }

  Future<void> _pickContact() async {
    final picked = await ContactPicker.pick();
    if (picked == null || picked.name.trim().isEmpty || !mounted) return;
    await _add(name: picked.name, phone: picked.phone);
  }

  Future<void> _start() async {
    if (_drafts.isEmpty) {
      setState(() => _listError = 'Add at least one other person');
      return;
    }
    if (_c.book.setUp) {
      toast(context, 'The group was set up on another device. Close this to see it.');
      return;
    }
    setState(() => _saving = true);
    try {
      await _c.setUp([for (final d in _drafts) (name: d.name, phone: d.phone, email: d.email, person: null)]);
      if (mounted) Navigator.pop(context);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _editDraft(_Draft d) async {
    final now = DateTime.now();
    final edited = await editPerson(
      context,
      Person(id: '', accountId: '', name: d.name, phone: d.phone, email: d.email, createdAt: now, updatedAt: now),
    );
    if (edited != null) {
      setState(() {
        d.name = edited.name;
        d.phone = edited.phone;
        d.email = edited.email;
      });
    }
  }

  Future<void> _menu(GroupPerson p, String action) async {
    switch (action) {
      case 'edit':
        final edited = await editPerson(context, p.person);
        if (edited != null) await _c.updatePerson(edited);
      case 'left':
        await _c.setLeft(p, !p.left);
        if (mounted) {
          toast(
            context,
            p.left
                ? '${p.name} is back in the group.'
                : '${p.name} left the group. Their expenses and balance stay.',
          );
        }
      case 'remove':
        final ok = await confirm(
          context,
          title: 'Remove ${p.name}?',
          message: '${p.name} has no expenses or payments, so nothing else changes.',
          confirmLabel: 'Remove',
        );
        if (ok) await _c.remove(p);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.watch<GroupController>();
    final book = c.book;
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final cash = context.cash;
    final side = context.isPhone ? 16.0 : 24.0;

    final rows = <Widget>[
      if (_setUp) ...[
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: CircleAvatar(
            radius: 18,
            backgroundColor: scheme.primary.withValues(alpha: 0.14),
            foregroundColor: scheme.primary,
            child: Text(c.myName.characters.first.toUpperCase(), style: const TextStyle(fontWeight: FontWeight.w800)),
          ),
          title: Text('${c.myName} (you)'),
          subtitle: const Text('Always in the group'),
        ),
        for (final (i, d) in _drafts.indexed)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: CircleAvatar(
              radius: 18,
              backgroundColor: scheme.primary.withValues(alpha: 0.08),
              child: Text(d.name.characters.first.toUpperCase(), style: const TextStyle(fontWeight: FontWeight.w800)),
            ),
            title: Text(d.name, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: d.phone.isEmpty ? null : Text(d.phone),
            onTap: () => _editDraft(d),
            trailing: IconButton(
              tooltip: 'Remove',
              icon: const Icon(Icons.close_rounded),
              onPressed: () => setState(() => _drafts.removeAt(i)),
            ),
          ),
      ] else
        for (final p in book.members)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: GroupAvatar(p),
            title: Row(
              children: [
                Flexible(child: Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis)),
                if (p.isMe) ...[const SizedBox(width: 6), GroupTag('You', color: scheme.primary)],
                if (p.left) ...[const SizedBox(width: 6), const GroupTag('Left')],
              ],
            ),
            subtitle: Text(
              [
                if (p.person.phone.isNotEmpty) p.person.phone,
                if (p.person.email.isNotEmpty) p.person.email,
                if (p.person.phone.isEmpty && p.person.email.isEmpty) book.busy(p.id) ? 'In expenses' : 'No expenses yet',
              ].join(' · '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            onTap: c.canEdit ? () => _menu(p, 'edit') : null,
            trailing: c.canEdit
                ? PopupMenuButton<String>(
                    tooltip: 'More',
                    onSelected: (a) => _menu(p, a),
                    itemBuilder: (_) => [
                      const PopupMenuItem(
                        value: 'edit',
                        height: menuRowHeight,
                        child: MoreRow(leading: Icon(Icons.edit_outlined), title: Text('Edit')),
                      ),
                      PopupMenuItem(
                        value: 'left',
                        height: menuRowHeight,
                        child: MoreRow(leading: Icon(p.left ? Icons.undo_rounded : Icons.logout_rounded), title: Text(p.left ? 'Back in the group' : 'Mark as left')),
                      ),
                      if (!book.busy(p.id) && !p.isMe)
                        const PopupMenuItem(
                          value: 'remove',
                          height: menuRowHeight,
                          child: MoreRow(leading: Icon(Icons.person_remove_outlined), title: Text('Remove')),
                        ),
                    ],
                  )
                : null,
          ),
    ];

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(_setUp ? 'Set up the group' : 'People in the group'),
            Text(c.title, style: t.labelSmall),
          ],
        ),
      ),
      body: ListView(
        padding: EdgeInsets.fromLTRB(side, 8, side, 16),
        children: [
          Text(
            _setUp
                ? 'Add everyone who shares the costs: friends on the trip, flatmates, the people at dinner. '
                      'You are in it already.'
                : 'People can be added at any time. Someone with expenses cannot be removed: mark them as left, '
                      'and they keep their expenses and balance.',
            style: t.bodySmall,
          ),
          const SizedBox(height: 8),
          ...rows,
          if (c.canEdit) ...[
            const SizedBox(height: 12),
            PersonNameField(
              controller: _name,
              focusNode: _nameFocus,
              people: const [],
              autofocus: _setUp,
              error: _nameError,
              onPicked: (_) {},
              onChanged: (_) => _nameError == null ? null : setState(() => _nameError = null),
              onContacts: _pickContact,
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _phone,
                    keyboardType: TextInputType.phone,
                    maxLength: 30,
                    onSubmitted: (_) => _add(),
                    decoration: const InputDecoration(
                      labelText: 'Phone (optional)',
                      counterText: '',
                      prefixIcon: Icon(Icons.phone_outlined),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                FilledButton.tonalIcon(
                  style: FilledButton.styleFrom(minimumSize: const Size(0, 52)),
                  onPressed: _add,
                  icon: const Icon(Icons.person_add_alt_1_rounded),
                  label: const Text('Add'),
                ),
              ],
            ),
          ],
          if (_listError != null) ...[
            const SizedBox(height: 8),
            Text(_listError!, style: t.bodySmall?.copyWith(color: scheme.error)),
          ],
          if (!_setUp && book.me == null && c.canEdit) ...[
            const SizedBox(height: 16),
            Text(
              'You are not in the list yet. Pick yourself on the main screen, or add yourself there.',
              style: t.bodySmall?.copyWith(color: cash.muted),
            ),
          ],
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(side, 8, side, 12 + MediaQuery.viewInsetsOf(context).bottom),
          child: DebtButton(
            label: _setUp ? 'Start the group' : 'Done',
            icon: _setUp ? Icons.groups_rounded : Icons.check_rounded,
            color: Theme.of(context).brightness == Brightness.dark ? const Color(0xFF0E8A50) : AppTheme.brandColor,
            onTap: _saving ? null : (_setUp ? _start : () => Navigator.pop(context)),
          ),
        ),
      ),
    );
  }
}
