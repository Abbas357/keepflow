import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/responsive.dart';
import '../../data/models/models.dart';
import '../../state/committee_controller.dart';
import '../debt/debt_widgets.dart' show DebtButton;
import '../widgets/common.dart';
import 'committee_widgets.dart';

Future<void> openOrder(BuildContext context) {
  final committee = context.read<CommitteeController>();
  return openAdaptive<void>(
    context,
    ChangeNotifierProvider.value(value: committee, child: const OrderPage()),
    height: 860,
  );
}

class OrderPage extends StatefulWidget {
  const OrderPage({super.key});

  @override
  State<OrderPage> createState() => _OrderPageState();
}

class _OrderPageState extends State<OrderPage> {
  late final CommitteeBook _book = context.read<CommitteeController>().book;
  late final List<CommitteeRound> _open = [
    for (final r in _book.rounds)
      if (!r.paidOut) r,
  ];
  late final List<CommitteeShare?> _order = [for (final r in _open) r.taker];
  bool _changed = false;
  bool _saving = false;

  static List<(int, String?)> _takers(CommitteeBook b) => [
    for (final r in b.rounds)
      if (!r.paidOut) (r.number, r.taker?.id),
  ];

  Future<void> _save() async {
    final c = context.read<CommitteeController>();
    if (!listEquals(_takers(c.book), _takers(_book))) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('The rounds changed while this was open. Close it and open it again to see them.'),
        ),
      );
      return;
    }
    setState(() => _saving = true);
    try {
      await c.setOrder({for (final (i, r) in _open.indexed) r.number: _order[i]});
      if (mounted) Navigator.pop(context);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.watch<CommitteeController>();
    final t = Theme.of(context).textTheme;
    final cash = context.cash;
    final side = context.isPhone ? 12.0 : 20.0;
    final done = [
      for (final r in _book.rounds)
        if (r.paidOut) r,
    ];

    Widget tile(CommitteeRound r, CommitteeShare? s, {Widget? trailing, Key? key}) {
      final m = s == null ? null : _book.memberOf(s);
      return Card(
        key: key,
        margin: const EdgeInsets.only(bottom: 8),
        child: ListTile(
          leading: m == null
              ? CircleAvatar(
                  radius: 18,
                  backgroundColor: cash.hairline,
                  child: Icon(wheelIcon, size: 18, color: cash.muted),
                )
              : MemberAvatar(m),
          title: Text(m?.person.name ?? 'Not drawn yet', style: m == null ? TextStyle(color: cash.muted) : null),
          subtitle: Text('Round ${r.number}, ${Fmt.day(r.day)}'),
          trailing: trailing,
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Order of taking the pot'),
            Text(c.title, style: t.labelSmall),
          ],
        ),
      ),
      body: ReorderableListView.builder(
        padding: EdgeInsets.fromLTRB(side, 12, side, 16),
        buildDefaultDragHandles: false,
        header: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
              child: Text(
                'Drag a member to another round. Rounds already paid out stay where they are.',
                style: t.bodyMedium?.copyWith(color: cash.muted),
              ),
            ),
            for (final r in done)
              tile(
                r,
                r.taker,
                trailing: Tooltip(
                  message: 'Paid out',
                  child: Icon(Icons.lock_outline_rounded, color: cash.muted),
                ),
              ),
          ],
        ),
        itemCount: _order.length,
        onReorderItem: (from, to) => setState(() {
          _order.insert(to, _order.removeAt(from));
          _changed = true;
        }),
        itemBuilder: (context, i) => tile(
          _open[i],
          _order[i],
          key: ValueKey(_order[i]?.id ?? 'open$i'),
          trailing: ReorderableDragStartListener(
            index: i,
            child: const Padding(padding: EdgeInsets.all(8), child: Icon(Icons.drag_indicator_rounded)),
          ),
        ),
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(side, 8, side, 12),
          child: DebtButton(
            label: 'Save the order',
            icon: Icons.check_rounded,
            color: Theme.of(context).brightness == Brightness.dark ? const Color(0xFF0E8A50) : AppTheme.brandColor,
            onTap: _saving || !_changed || !c.canEdit ? null : _save,
          ),
        ),
      ),
    );
  }
}
