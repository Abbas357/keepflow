import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/responsive.dart';
import '../../state/committee_controller.dart';
import '../../state/settings_controller.dart';
import '../people/send_reminder.dart';
import '../widgets/common.dart';
import 'collect_form.dart';
import 'committee_widgets.dart';
import 'draw_wheel.dart';
import 'order_page.dart';

Future<void> openRound(BuildContext context, int round) {
  final committee = context.read<CommitteeController>();
  return openAdaptive<void>(
    context,
    ChangeNotifierProvider.value(
      value: committee,
      child: RoundPage(round: round),
    ),
    width: 620,
    height: 900,
  );
}

Future<void> drawRound(BuildContext context, int round) async {
  final c = context.read<CommitteeController>();
  final drawn = c.book.round(round).taker != null;
  if (drawn) {
    final ok = await confirm(
      context,
      title: 'Draw round $round again?',
      message:
          'The result stays unless you draw again. The history will show that this round was redrawn, and by whom.',
      confirmLabel: 'Draw again',
    );
    if (!ok || !context.mounted) return;
  }
  await showDrawWheel(context, round: round, redraw: drawn);
}

Future<void> payOutRound(BuildContext context, int round) {
  final c = context.read<CommitteeController>();
  if (c.book.round(round).taker != null) return openPayOut(context, round);
  if (c.book.committee!.orderBy.draws) return drawRound(context, round);
  return openOrder(context);
}

class RoundPage extends StatelessWidget {
  final int round;

  const RoundPage({super.key, required this.round});

  Future<void> _remind(BuildContext context, CommitteeMember m) {
    final c = context.read<CommitteeController>();
    return showSendReminder(
      context,
      person: m.person,
      country: context.read<SettingsController>().country,
      message: memberReminderText(c.book, m, round, c.title),
      subject: '${c.title}: round $round',
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.watch<CommitteeController>();
    final book = c.book;
    if (round > book.roundCount) {
      return Scaffold(
        appBar: AppBar(),
        body: const EmptyState(
          icon: Icons.event_busy_outlined,
          title: 'Not here any more',
          message: 'This round is gone.',
        ),
      );
    }
    final t = Theme.of(context).textTheme;
    final cash = context.cash;
    final scheme = Theme.of(context).colorScheme;
    final side = context.isPhone ? 16.0 : 24.0;
    final r = book.round(round);
    final taker = r.taker == null ? null : book.memberOf(r.taker!);
    final edit = c.canEdit;
    final draws = [
      for (final d in book.draws)
        if (d.round == round) d,
    ].reversed.toList();
    final payments = book.paymentsIn(round).reversed.toList();
    final draws0 = book.committee!.orderBy.draws;

    final state = switch (r.state) {
      RoundState.done => 'Paid out on ${Fmt.day(r.payout!.occurredAt)}',
      RoundState.current => r.allPaid ? 'Everyone has paid' : 'Collecting',
      RoundState.toCome => 'To come',
    };

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Round $round of ${book.roundCount}'),
            Text(c.title, style: t.labelSmall),
          ],
        ),
      ),
      body: ListView(
        padding: EdgeInsets.fromLTRB(side, 12, side, 24).clearOfSystemBars(context),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      RoundBadge(r, size: 40),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(Fmt.day(r.day), style: t.titleMedium),
                            Text('${dayLabel(r.day, book.today)} · $state', style: t.bodySmall),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  PotBar(collected: r.collected, pot: book.pot),
                  const SizedBox(height: 6),
                  Text(
                    '${Fmt.money(r.collected)} of ${Fmt.money(book.pot)} collected · ${r.paidShares} of ${book.shares.length} shares paid',
                    style: t.bodySmall,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          SectionCard(
            title: r.paidOut ? 'Took the pot' : 'Takes the pot',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (taker != null)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: MemberAvatar(taker, radius: 22),
                    title: Text(taker.person.name, style: t.titleMedium),
                    subtitle: Text(
                      r.paidOut
                          ? '${Fmt.money(r.payout!.amount)} handed over on ${Fmt.dayShort(r.payout!.occurredAt)}'
                          : (r.draw != null
                                ? 'Drawn by ${c.nameOf(r.draw!.createdBy)}, ${Fmt.stamp(r.draw!.drawnAt)}'
                                : (draws0 && book.pool(round).length == 1
                                      ? 'The last share left, with no spin'
                                      : 'Set in the order')),
                    ),
                  )
                else
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Text(
                      draws0
                          ? 'Not drawn yet: the wheel picks who takes this round.'
                          : 'No one is set for this round yet.',
                      style: t.bodyMedium?.copyWith(color: cash.muted),
                    ),
                  ),
                if (r.redrawn) ...[
                  const SizedBox(height: 4),
                  Text('This round was drawn more than once; every draw is listed below.', style: t.bodySmall),
                ],
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (edit && !r.paidOut && taker == null)
                      FilledButton.icon(
                        onPressed: () => draws0 ? drawRound(context, round) : openOrder(context),
                        icon: Icon(draws0 ? wheelIcon : Icons.drag_indicator_rounded),
                        label: Text(draws0 ? 'Spin the wheel' : 'Set the order'),
                      ),
                    if (edit && !r.paidOut && taker != null)
                      FilledButton.icon(
                        style: FilledButton.styleFrom(
                          backgroundColor: committeeColors(context).payOut,
                          foregroundColor: Colors.white,
                        ),
                        onPressed: () => openPayOut(context, round),
                        icon: const Icon(payOutIcon),
                        label: const Text('Pay out'),
                      ),
                    if (taker != null && !r.paidOut)
                      OutlinedButton.icon(
                        onPressed: () => showSendReminder(
                          context,
                          person: taker.person,
                          country: context.read<SettingsController>().country,
                          message: turnText(book, taker, round, c.title),
                          subject: '${c.title}: your turn',
                          title: 'Tell ${taker.person.name}',
                        ),
                        icon: const Icon(potIcon),
                        label: const Text('Tell them it is their turn'),
                      ),
                    if (taker != null && draws0)
                      OutlinedButton.icon(
                        onPressed: () => showSendReminder(
                          context,
                          message: resultText(book, round, c.title),
                          title: 'Send the result',
                          subject: '${c.title}: round $round',
                        ),
                        icon: const Icon(Icons.send_rounded),
                        label: const Text('Send the result'),
                      ),
                    if (edit && taker != null && book.canDraw(round))
                      TextButton.icon(
                        onPressed: () => drawRound(context, round),
                        icon: const Icon(Icons.refresh_rounded),
                        label: const Text('Draw again'),
                      ),
                    if (edit && r.paidOut)
                      TextButton.icon(
                        onPressed: () async {
                          final ok = await confirm(
                            context,
                            title: 'Undo the payout?',
                            message: 'Round $round will show as not paid out yet.',
                            confirmLabel: 'Undo',
                          );
                          if (ok) await c.undoPayout(r);
                        },
                        icon: const Icon(Icons.undo_rounded),
                        label: const Text('Undo the payout'),
                      ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          SectionCard(
            title: 'Members',
            padding: const EdgeInsets.fromLTRB(16, 16, 8, 8),
            child: Column(
              children: [
                for (final m in book.members)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: MemberAvatar(m),
                    title: Text(m.person.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: Text(switch (book.stateIn(m, round)) {
                      PayState.paid => '${Fmt.money(book.paidIn(m, round))} paid',
                      PayState.part =>
                        '${Fmt.money(book.paidIn(m, round))} of ${Fmt.money(book.owes(m))}, ${Fmt.money(book.missingIn(m, round))} missing',
                      PayState.unpaid => '${Fmt.money(book.owes(m))} to pay',
                    }),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        PayPill(book.stateIn(m, round), late: book.lateIn(m, round)),
                        if (book.stateIn(m, round) != PayState.paid) ...[
                          IconButton(
                            tooltip: 'Send a reminder',
                            icon: const Icon(Icons.notifications_active_outlined),
                            onPressed: () => _remind(context, m),
                          ),
                          if (edit)
                            IconButton(
                              tooltip: 'Collect',
                              color: cash.inText,
                              icon: const Icon(collectIcon),
                              onPressed: () => openCollect(context, round: round, member: m),
                            ),
                        ],
                      ],
                    ),
                  ),
              ],
            ),
          ),
          if (payments.isNotEmpty) ...[
            const SizedBox(height: 8),
            SectionCard(
              title: 'Payments',
              padding: const EdgeInsets.fromLTRB(16, 16, 8, 8),
              child: Column(
                children: [
                  for (final p in payments)
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(book.memberOf(book.share(p.shareId)!)!.person.name),
                      subtitle: Text('${Fmt.dayShort(p.occurredAt)} · by ${c.nameOf(p.createdBy)}'),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(Fmt.money(p.amount), style: t.titleSmall?.copyWith(color: cash.inText)),
                          if (edit)
                            IconButton(
                              tooltip: 'Delete',
                              icon: const Icon(Icons.delete_outline_rounded, size: 20),
                              color: AppTheme.errorColor,
                              onPressed: () async {
                                final ok = await confirm(
                                  context,
                                  title: 'Delete this payment?',
                                  message: '${Fmt.money(p.amount)} will no longer count as paid for round $round.',
                                );
                                if (ok) await c.deletePayment(p);
                              },
                            ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ],
          if (draws.isNotEmpty) ...[
            const SizedBox(height: 8),
            SectionCard(
              title: 'Draws',
              child: Column(
                children: [
                  for (final d in draws)
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(d.redraw ? Icons.refresh_rounded : wheelIcon, color: scheme.primary),
                      title: Text(
                        '${book.share(d.shareId) == null ? 'A member removed' : book.memberOf(book.share(d.shareId)!)!.person.name}'
                        '${d.redraw ? ', drawn again' : ''}',
                      ),
                      subtitle: Text('By ${c.nameOf(d.createdBy)}, ${Fmt.stamp(d.drawnAt)}'),
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
