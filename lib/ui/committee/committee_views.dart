import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../state/committee_controller.dart';
import '../../state/settings_controller.dart';
import '../people/person_fields.dart';
import '../people/send_reminder.dart';
import '../shop/shop_widgets.dart' show moneyStyle, warnColor;
import 'collect_form.dart';
import 'committee_widgets.dart';
import 'round_page.dart';

(String, Color) roundStatus(BuildContext context, CommitteeBook book, CommitteeRound r) {
  final c = context.cash;
  if (r.paidOut) return ('Paid out', c.inText);
  if (r.allPaid) return ('Ready to pay out', c.inText);
  final d = daysBetween(book.today, r.day);
  if (d < 0) return ('Late', c.outText);
  if (d == 0) return ('Due today', warnColor(context));
  return ('Collecting', c.muted);
}

class _Pill extends StatelessWidget {
  final String label;
  final Color color;

  const _Pill(this.label, this.color);

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
    decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(20)),
    child: Text(
      label,
      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: color),
    ),
  );
}

class CurrentRoundCard extends StatelessWidget {
  const CurrentRoundCard({super.key});

  @override
  Widget build(BuildContext context) {
    final c = context.watch<CommitteeController>();
    final book = c.book;
    final t = Theme.of(context).textTheme;
    final cash = context.cash;
    final r = book.current;

    if (r == null) {
      final owing = [
        for (final m in book.members)
          if (book.lateBy(m) >= 0.005) m,
      ];
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(potIcon, color: cash.inText, size: 30),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text('Finished', style: t.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                'Every share has taken the pot once. The last pot was paid out on ${Fmt.day(book.finishedOn!)}.',
                style: t.bodyMedium,
              ),
              const SizedBox(height: 8),
              Text(
                '${Fmt.money(book.collected)} collected and ${Fmt.money(book.paidOut)} paid out over ${book.roundCount} rounds.',
                style: t.bodySmall,
              ),
              if (owing.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  'Still owed: ${owing.map((m) => '${m.person.name} ${Fmt.money(book.lateBy(m))}').join(', ')}',
                  style: t.bodySmall?.copyWith(color: cash.outText, fontWeight: FontWeight.w600),
                ),
              ],
            ],
          ),
        ),
      );
    }

    final taker = r.taker == null ? null : book.memberOf(r.taker!);
    final unpaid = book.unpaidIn(r.number);
    final (status, color) = roundStatus(context, book, r);
    final draws = book.committee!.orderBy.draws;

    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => openRound(context, r.number),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  RoundBadge(r, size: 44),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Round ${r.number} of ${book.roundCount}',
                          style: t.titleMedium?.copyWith(fontWeight: FontWeight.w800),
                        ),
                        Text('Collection day ${Fmt.day(r.day)} · ${dayLabel(r.day, book.today)}', style: t.bodySmall),
                      ],
                    ),
                  ),
                  _Pill(status, color),
                ],
              ),
              const SizedBox(height: 16),
              Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text(
                    Fmt.money(r.collected),
                    style: moneyStyle(t.headlineSmall, color: cash.inText, weight: FontWeight.w800),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'of ${Fmt.money(book.pot)} collected',
                      style: t.bodyMedium?.copyWith(color: cash.muted),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              PotBar(collected: r.collected, pot: book.pot),
              const SizedBox(height: 16),
              Row(
                children: [
                  if (taker != null)
                    MemberAvatar(taker, radius: 20)
                  else
                    CircleAvatar(
                      radius: 20,
                      backgroundColor: cash.hairline,
                      child: Icon(draws ? wheelIcon : Icons.help_outline_rounded, color: cash.muted, size: 20),
                    ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Takes the pot', style: t.labelSmall),
                        Text(
                          taker?.person.name ?? (draws ? 'Not drawn yet' : 'Not set yet'),
                          style: t.titleMedium?.copyWith(color: taker == null ? cash.muted : null),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              if (taker == null && c.canEdit && draws && book.canDraw(r.number)) ...[
                const SizedBox(height: 10),
                Align(
                  alignment: Alignment.centerLeft,
                  child: FilledButton.icon(
                    onPressed: () => drawRound(context, r.number),
                    icon: const Icon(wheelIcon),
                    label: const Text('Spin the wheel'),
                  ),
                ),
              ],
              const SizedBox(height: 14),
              if (unpaid.isEmpty)
                Text(
                  'Everyone has paid this round.',
                  style: t.bodyMedium?.copyWith(color: cash.inText, fontWeight: FontWeight.w600),
                )
              else ...[
                Text('Not paid yet', style: t.labelLarge),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final m in unpaid)
                      _UnpaidChip(member: m, missing: book.missingIn(m, r.number), late: book.lateIn(m, r.number)),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _UnpaidChip extends StatelessWidget {
  final CommitteeMember member;
  final double missing;
  final bool late;

  const _UnpaidChip({required this.member, required this.missing, required this.late});

  @override
  Widget build(BuildContext context) {
    final color = late ? context.cash.outText : Theme.of(context).colorScheme.onSurface;
    return Container(
      padding: const EdgeInsets.fromLTRB(4, 4, 10, 4),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: late ? context.cash.outText.withValues(alpha: 0.5) : context.cash.hairline),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          MemberAvatar(member, radius: 11),
          const SizedBox(width: 6),
          Text(
            member.person.name,
            style: TextStyle(fontWeight: FontWeight.w600, color: color, fontSize: 13),
          ),
          const SizedBox(width: 6),
          Text(Fmt.money(missing), style: TextStyle(color: color, fontSize: 12)),
        ],
      ),
    );
  }
}

class RoundTimeline extends StatelessWidget {
  const RoundTimeline({super.key});

  @override
  Widget build(BuildContext context) {
    final book = context.watch<CommitteeController>().book;
    final t = Theme.of(context).textTheme;
    final cash = context.cash;
    final draws = book.committee!.orderBy.draws;

    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (final (i, r) in book.rounds.indexed)
            InkWell(
              onTap: () => openRound(context, r.number),
              child: IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(
                      width: 56,
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          Positioned(
                            top: i == 0 ? null : 0,
                            bottom: i == book.rounds.length - 1 ? null : 0,
                            height: i == 0 || i == book.rounds.length - 1 ? 30 : null,
                            child: Container(
                              width: 2,
                              color: r.paidOut ? cash.inText.withValues(alpha: 0.6) : cash.hairline,
                            ),
                          ),
                          RoundBadge(r, size: 30),
                        ],
                      ),
                    ),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(0, 12, 12, 12),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Round ${r.number} · ${Fmt.dayShort(r.day)}',
                                    style: t.titleSmall?.copyWith(
                                      fontWeight: r.state == RoundState.current ? FontWeight.w800 : null,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    _line(book, r, draws),
                                    style: t.bodySmall,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            if (r.taker != null) MemberAvatar(book.memberOf(r.taker!)!, radius: 14),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  static String _line(CommitteeBook book, CommitteeRound r, bool draws) {
    final who = r.taker == null ? null : book.memberOf(r.taker!)!.person.name;
    return switch (r.state) {
      RoundState.done =>
        '$who took ${Fmt.money(r.payout!.amount)}${r.allPaid ? '' : ' · ${Fmt.money(r.missing)} still owed'}',
      RoundState.current =>
        '${who == null ? (draws ? 'Not drawn yet' : 'Not set') : '$who takes the pot'} · '
            '${r.paidShares} of ${book.shares.length} paid',
      RoundState.toCome => who == null ? (draws ? 'Drawn at its round' : 'Not set') : '$who takes the pot',
    };
  }
}

class MemberList extends StatelessWidget {
  const MemberList({super.key});

  @override
  Widget build(BuildContext context) {
    final book = context.watch<CommitteeController>().book;
    final t = Theme.of(context).textTheme;
    final current = book.current?.number;

    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (final m in book.members)
            ListTile(
              onTap: () => showMemberSheet(context, m),
              leading: MemberAvatar(m),
              title: Text(
                m.shares.length > 1 ? '${m.person.name} · ${m.shares.length} shares' : m.person.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                '${Fmt.money(book.totalPaid(m))} paid · ${_left(book.roundsLeft(m))}\n${takesLine(book, m)}',
                style: t.bodySmall,
              ),
              isThreeLine: true,
              trailing: current == null ? null : PayPill(book.stateIn(m, current), late: book.lateIn(m, current)),
            ),
        ],
      ),
    );
  }

  static String _left(int n) => n == 0 ? 'all paid' : (n == 1 ? '1 round left' : '$n rounds left');
}

String takesLine(CommitteeBook book, CommitteeMember m) {
  final rounds = book.takesIn(m);
  final taken = book.takenBy(m);
  if (rounds.isEmpty) return taken > 0 ? 'Took the pot' : 'Not drawn yet';
  final list = rounds.length == 1
      ? 'round ${rounds.single}'
      : 'rounds ${rounds.take(rounds.length - 1).join(', ')} and ${rounds.last}';
  if (taken == m.shares.length) return 'Took the pot in $list';
  if (taken == 0) return 'Takes the pot in $list${rounds.length < m.shares.length ? ', and one to draw' : ''}';
  return 'Took ${taken == 1 ? 'one pot' : '$taken pots'}; ${rounds.length < m.shares.length ? 'more to draw' : 'pots in $list'}';
}

Future<void> showMemberSheet(BuildContext context, CommitteeMember member) {
  final c = context.read<CommitteeController>();
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    constraints: const BoxConstraints(maxWidth: 560),
    builder: (sheet) => ChangeNotifierProvider.value(
      value: c,
      child: Builder(
        builder: (context) {
          final c = context.watch<CommitteeController>();
          final book = c.book;
          final m = book.member(member.id);
          if (m == null) return const SizedBox(height: 120);
          final t = Theme.of(context).textTheme;
          final cash = context.cash;
          final r = book.current;
          final missing = r == null ? 0.0 : book.missingIn(m, r.number);
          final late = book.lateBy(m);
          final turn = r != null && r.taker != null && book.memberOf(r.taker!)?.id == m.id;
          return SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      MemberAvatar(m, radius: 24),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(m.person.name, style: t.titleLarge),
                            Text(
                              [
                                m.shares.length == 1 ? '1 share' : '${m.shares.length} shares',
                                'pays ${Fmt.money(book.owes(m))} a round',
                                if (m.person.phone.isNotEmpty) m.person.phone,
                              ].join(' · '),
                              style: t.bodySmall,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Text(takesLine(book, m), style: t.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
                  const SizedBox(height: 4),
                  Text(
                    '${Fmt.money(book.totalPaid(m))} paid in all · ${MemberList._left(book.roundsLeft(m))}',
                    style: t.bodyMedium,
                  ),
                  if (late >= 0.005) ...[
                    const SizedBox(height: 4),
                    Text(
                      '${Fmt.money(late)} late',
                      style: t.bodyMedium?.copyWith(color: cash.outText, fontWeight: FontWeight.w700),
                    ),
                  ],
                  const SizedBox(height: 12),
                  if (c.canEdit && r != null && missing >= 0.005)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(collectIcon, color: cash.inText),
                      title: Text('Collect ${Fmt.money(missing)} for round ${r.number}'),
                      onTap: () {
                        Navigator.pop(sheet);
                        openCollect(context, round: r.number, member: m);
                      },
                    ),
                  if (r != null && missing >= 0.005)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.notifications_active_outlined),
                      title: const Text('Send a reminder'),
                      onTap: () {
                        Navigator.pop(sheet);
                        showSendReminder(
                          context,
                          person: m.person,
                          country: context.read<SettingsController>().country,
                          message: memberReminderText(book, m, r.number, c.title),
                          subject: '${c.title}: round ${r.number}',
                        );
                      },
                    ),
                  if (turn)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(potIcon),
                      title: const Text('Tell them it is their turn'),
                      onTap: () {
                        Navigator.pop(sheet);
                        showSendReminder(
                          context,
                          person: m.person,
                          country: context.read<SettingsController>().country,
                          message: turnText(book, m, r.number, c.title),
                          subject: '${c.title}: your turn',
                          title: 'Tell ${m.person.name}',
                        );
                      },
                    ),
                  if (c.canEdit)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.edit_outlined),
                      title: const Text('Edit name and phone'),
                      onTap: () async {
                        final edited = await editPerson(context, m.person);
                        if (edited != null) await c.updatePerson(edited);
                      },
                    ),
                ],
              ),
            ),
          );
        },
      ),
    ),
  );
}

class RoundGrid extends StatelessWidget {
  const RoundGrid({super.key});

  static const _name = 190.0;
  static const _cell = 78.0;
  static const _row = 48.0;

  @override
  Widget build(BuildContext context) {
    final c = context.watch<CommitteeController>();
    final book = c.book;
    final t = Theme.of(context).textTheme;
    final cash = context.cash;
    final scheme = Theme.of(context).colorScheme;
    final current = book.current?.number;

    Widget head(CommitteeRound r) {
      final taker = r.taker == null ? null : book.memberOf(r.taker!);
      return InkWell(
        onTap: () => openRound(context, r.number),
        child: SizedBox(
          width: _cell,
          height: 76,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                'R${r.number}',
                style: t.labelLarge?.copyWith(fontWeight: FontWeight.w800, color: r.paidOut ? cash.inText : null),
              ),
              Text(Fmt.dayShort(r.day).replaceAll(RegExp(r' \d{4}$'), ''), style: t.labelSmall),
              const SizedBox(height: 4),
              if (taker != null)
                Tooltip(message: '${taker.person.name} takes the pot', child: MemberAvatar(taker, radius: 11))
              else
                Icon(wheelIcon, size: 18, color: cash.muted),
            ],
          ),
        ),
      );
    }

    Widget cell(CommitteeMember m, CommitteeRound r) {
      final state = book.stateIn(m, r.number);
      final late = book.lateIn(m, r.number);
      final takes = r.taker != null && book.memberOf(r.taker!)?.id == m.id;
      final color = payColor(context, state, late: late);
      final future = r.number > (current ?? book.roundCount + 1) && state == PayState.unpaid;
      final mark = switch (state) {
        PayState.paid => Icon(Icons.check_circle_rounded, color: color, size: 22),
        PayState.part => Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.timelapse_rounded, color: color, size: 18),
            Text(
              '-${Fmt.compact(book.missingIn(m, r.number))}',
              style: TextStyle(fontSize: 10, color: color, fontWeight: FontWeight.w700),
            ),
          ],
        ),
        PayState.unpaid =>
          future
              ? Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(color: cash.hairline, shape: BoxShape.circle),
                )
              : Icon(late ? Icons.error_outline_rounded : Icons.radio_button_unchecked_rounded, color: color, size: 20),
      };
      final tip =
          '${m.person.name}, round ${r.number}: ${late && state != PayState.paid ? 'Late' : state.label}'
          '${state == PayState.paid ? '' : ', ${Fmt.money(book.missingIn(m, r.number))} to pay'}'
          '${takes ? '. Takes the pot.' : ''}';
      return Tooltip(
        message: tip,
        waitDuration: const Duration(milliseconds: 400),
        child: InkWell(
          onTap: c.canEdit && state != PayState.paid && !future
              ? () => openCollect(context, round: r.number, member: m)
              : null,
          child: Container(
            width: _cell,
            height: _row,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: r.number == current ? scheme.primary.withValues(alpha: 0.06) : null,
              border: takes ? Border.all(color: scheme.primary, width: 2) : null,
              borderRadius: takes ? BorderRadius.circular(8) : null,
            ),
            child: Stack(
              alignment: Alignment.center,
              children: [
                mark,
                if (takes) Positioned(top: 3, right: 5, child: Icon(potIcon, size: 13, color: scheme.primary)),
              ],
            ),
          ),
        ),
      );
    }

    Widget legend(IconData icon, String label, Color color) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 15, color: color),
        const SizedBox(width: 4),
        Text(label, style: t.labelSmall),
      ],
    );

    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
            child: Wrap(
              spacing: 14,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text('Rounds', style: t.titleMedium),
                legend(Icons.check_circle_rounded, 'Paid', cash.inText),
                legend(Icons.timelapse_rounded, 'Part paid', warnColor(context)),
                legend(Icons.error_outline_rounded, 'Late', cash.outText),
                legend(Icons.radio_button_unchecked_rounded, 'Not paid', cash.muted),
                legend(potIcon, 'Takes the pot', scheme.primary),
              ],
            ),
          ),
          Divider(height: 1, color: cash.hairline),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: _name,
                child: Column(
                  children: [
                    const SizedBox(height: 76),
                    for (final m in book.members)
                      SizedBox(
                        height: _row,
                        child: Row(
                          children: [
                            const SizedBox(width: 12),
                            MemberAvatar(m, radius: 13),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                m.shares.length > 1 ? '${m.person.name} (${m.shares.length})' : m.person.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: t.bodyMedium,
                              ),
                            ),
                          ],
                        ),
                      ),
                    SizedBox(
                      height: _row,
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Padding(
                          padding: const EdgeInsets.only(left: 12),
                          child: Text('Collected', style: t.labelLarge),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Scrollbar(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(children: [for (final r in book.rounds) head(r)]),
                        for (final m in book.members) Row(children: [for (final r in book.rounds) cell(m, r)]),
                        Row(
                          children: [
                            for (final r in book.rounds)
                              SizedBox(
                                width: _cell,
                                height: _row,
                                child: Center(
                                  child: Text(
                                    r.collected < 0.005 ? '' : Fmt.compact(r.collected),
                                    style: t.labelMedium?.copyWith(
                                      color: r.allPaid ? cash.inText : null,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
        ],
      ),
    );
  }
}
