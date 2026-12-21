import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/config/brand.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/responsive.dart';
import '../../data/models/models.dart';
import '../../state/ledger_controller.dart';
import '../widgets/common.dart';
import 'type_icon.dart';

Future<Account?> addAccount(BuildContext context) =>
    openAdaptive<Account>(context, const NewAccountPage(), width: 720, height: 600);

class NewAccountPage extends StatefulWidget {
  const NewAccountPage({super.key});

  @override
  State<NewAccountPage> createState() => _NewAccountPageState();
}

class _NewAccountPageState extends State<NewAccountPage> {
  AccountType? _type;

  String? _note;

  final _name = TextEditingController();
  String? _error;
  bool _saving = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _pick(AccountType type) {
    if (!type.ready) {
      setState(() => _note = '${type.label} is coming soon, in a later update of Cash Flow.');
      return;
    }
    setState(() {
      _type = type;
      _note = null;
      _error = null;
    });
  }

  void _back() => setState(() => _type = null);

  Future<void> _create() async {
    final type = _type;
    final name = _name.text.trim();
    if (type == null || _saving) return;
    if (name.isEmpty) {
      setState(() => _error = 'Give the account a name');
      return;
    }
    setState(() => _saving = true);
    final ledger = context.read<LedgerController>();
    final account = await ledger.createAccount(name, type: type);
    await ledger.selectAccount(account);
    if (mounted) Navigator.pop(context, account);
  }

  @override
  Widget build(BuildContext context) {
    final naming = _type != null;
    return PopScope(
      // Back from the name returns to the grid, not out of Add account.
      canPop: !naming,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && naming) _back();
      },
      child: Scaffold(
        appBar: AppBar(
          automaticallyImplyLeading: false,
          leading: naming
              ? IconButton(tooltip: 'Back', icon: const Icon(Icons.arrow_back_rounded), onPressed: _back)
              : IconButton(
                  tooltip: 'Close',
                  icon: Icon(context.isPhone ? Icons.arrow_back_rounded : Icons.close_rounded),
                  onPressed: () => Navigator.pop(context),
                ),
          title: const Text('New account'),
        ),
        body: naming ? _nameStep(_type!) : _grid(),
      ),
    );
  }

  Widget _grid() {
    final t = Theme.of(context).textTheme;
    final phone = context.isPhone;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: LayoutBuilder(
            builder: (context, box) {
              const side = 16.0;
              final columns = ((box.maxWidth - side * 2) / 104).floor().clamp(3, 6);
              return ListView(
                padding: const EdgeInsets.fromLTRB(side, 4, side, 16).clearOfSystemBars(context),
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(appTagline, style: t.titleMedium),
                        const SizedBox(height: 4),
                        Text('Select which type of account you want to open.', style: t.bodyMedium),
                      ],
                    ),
                  ),
                  for (final section in AccountSection.values) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 12, 4, 10),
                      child: Text(section.label, style: t.titleSmall),
                    ),
                    GridView(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: columns,
                        mainAxisSpacing: 4,
                        crossAxisSpacing: 4,
                        mainAxisExtent: 118,
                      ),
                      children: [
                        for (final type in AccountType.values)
                          if (type.section == section)
                            _TypeTile(
                              type: type,
                              tooltip: !phone,
                              onTap: () => _pick(type),
                              onPressed: phone ? (on) => setState(() => _note = on ? type.description : _note) : null,
                            ),
                      ],
                    ),
                  ],
                ],
              );
            },
          ),
        ),
        _NoteLine(_note),
      ],
    );
  }

  Widget _nameStep(AccountType type) {
    final t = Theme.of(context).textTheme;
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 24).clearOfSystemBars(context),
      children: [
        Row(
          children: [
            TypeIcon(type, size: 56),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(type.label, style: t.titleMedium),
                  const SizedBox(height: 2),
                  Text(type.description, style: t.bodySmall),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 24),
        TextField(
          controller: _name,
          autofocus: true,
          textCapitalization: TextCapitalization.words,
          textInputAction: TextInputAction.done,
          decoration: InputDecoration(labelText: 'Account name', errorText: _error),
          onChanged: (_) {
            if (_error != null) setState(() => _error = null);
          },
          onSubmitted: (_) => _create(),
        ),
        const SizedBox(height: 24),
        Row(
          children: [
            TextButton.icon(
              onPressed: _back,
              icon: const Icon(Icons.arrow_back_rounded),
              label: const Text('Back'),
            ),
            const Spacer(),
            FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size(120, 48)),
              onPressed: _saving ? null : _create,
              child: const Text('Create'),
            ),
          ],
        ),
      ],
    );
  }
}

class _TypeTile extends StatelessWidget {
  final AccountType type;
  final bool tooltip;
  final VoidCallback onTap;
  final ValueChanged<bool>? onPressed;

  const _TypeTile({required this.type, required this.tooltip, required this.onTap, this.onPressed});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final ready = type.ready;
    final tile = Material(
      type: MaterialType.transparency,
      child: InkWell(
        borderRadius: BorderRadius.circular(AppTheme.radius),
        onTap: onTap,
        onHighlightChanged: onPressed,
        // Holding to read the description must not open the type.
        onLongPress: onPressed == null ? null : () => onPressed!(true),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(4, 10, 4, 6),
          child: Column(
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  Opacity(
                    opacity: ready ? 1 : (Theme.of(context).brightness == Brightness.dark ? 0.55 : 0.4),
                    child: TypeIcon(type, size: 58),
                  ),
                  if (!ready) const Positioned(right: -10, top: -6, child: _SoonBadge()),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                type.label,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: t.labelMedium?.copyWith(
                  height: 1.2,
                  color: ready ? null : context.cash.muted,
                ),
              ),
            ],
          ),
        ),
      ),
    );
    return Semantics(
      button: true,
      enabled: ready,
      label: ready ? type.label : '${type.label}, coming soon',
      hint: type.description,
      onTap: onTap,
      excludeSemantics: true,
      child: tooltip
          ? Tooltip(message: type.description, waitDuration: const Duration(milliseconds: 300), child: tile)
          : tile,
    );
  }
}

class _SoonBadge extends StatelessWidget {
  const _SoonBadge();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: scheme.surface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: context.cash.hairline),
      ),
      child: Text(
        'Soon',
        style: Theme.of(context).textTheme.labelSmall?.copyWith(color: scheme.onSurface, fontWeight: FontWeight.w600),
      ),
    );
  }
}

/// Keeps its height so the grid does not jump.
class _NoteLine extends StatelessWidget {
  final String? text;

  const _NoteLine(this.text);

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Container(
      constraints: const BoxConstraints(minHeight: 48),
      padding: EdgeInsets.fromLTRB(20, 10, 20, 10 + MediaQuery.paddingOf(context).bottom),
      decoration: BoxDecoration(border: Border(top: BorderSide(color: context.cash.hairline))),
      alignment: Alignment.centerLeft,
      child: Text(
        text ?? (context.isPhone ? 'Touch and hold a type to read what it is for.' : 'Point at a type to read what it is for.'),
        style: t.bodySmall?.copyWith(color: text == null ? context.cash.muted : Theme.of(context).colorScheme.onSurface),
      ),
    );
  }
}
