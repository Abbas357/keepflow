import 'dart:math' as math;

import 'package:intl/intl.dart';

import '../core/utils/formatters.dart';
import '../data/models/models.dart';
import '../data/repositories/fee_repository.dart';
import '../data/repositories/ledger_repository.dart';
import '../services/receipt.dart';
import '../services/reminders.dart';
import 'dues.dart';

export 'dues.dart';

int _cents(num v) => (v * 100).round();

int _byMonth(FeeChange a, FeeChange b) {
  final m = a.fromMonth.compareTo(b.fromMonth);
  return m != 0 ? m : a.createdAt.compareTo(b.createdAt);
}

class FeeRules {
  final Map<String, FeeGroup> groups;
  final Map<String, List<FeeChange>> _changes;

  FeeRules(Iterable<FeeGroup> groups, Iterable<FeeChange> changes)
    : groups = {for (final g in groups) g.id: g},
      _changes = {} {
    for (final c in changes) {
      if (c.ofGroup && c.groupId != null && c.amount != null) (_changes[c.groupId!] ??= []).add(c);
    }
    for (final list in _changes.values) {
      list.sort(_byMonth);
    }
  }

  List<FeeChange> changesOf(String groupId) => _changes[groupId] ?? const [];

  double feeIn(String groupId, DateTime month) {
    final m = monthOf(month);
    var v = groups[groupId]?.fee ?? 0;
    for (final c in changesOf(groupId)) {
      if (c.fromMonth.isAfter(m)) break;
      v = c.amount!;
    }
    return v;
  }
}

String groupIn(FeeMember m, List<FeeChange> own, DateTime month) {
  final mo = monthOf(month);
  var g = m.groupId;
  for (final c in own) {
    if (c.fromMonth.isAfter(mo)) break;
    if (c.groupId != null) g = c.groupId!;
  }
  return g;
}

/// The last fee change of their own from then or earlier decides; without one, their own fee from the start or else the group's.
double memberFeeIn(FeeMember m, List<FeeChange> own, FeeRules rules, DateTime month) {
  final mo = monthOf(month);
  FeeChange? last;
  for (final c in own) {
    if (c.fromMonth.isAfter(mo)) break;
    if (c.groupId == null) last = c;
  }
  final group = groupIn(m, own, mo);
  if (last != null) return last.amount ?? rules.feeIn(group, mo);
  return m.fee ?? rules.feeIn(group, mo);
}

bool onGroupFee(FeeMember m, List<FeeChange> own, DateTime month) {
  final mo = monthOf(month);
  FeeChange? last;
  for (final c in own) {
    if (c.fromMonth.isAfter(mo)) break;
    if (c.groupId == null) last = c;
  }
  return last == null ? m.fee == null : last.amount == null;
}

DuePlan feePlan(FeeMember m, List<FeeChange> own, FeeRules rules, DateTime today) {
  final first = monthOf(m.joinedOn);
  final groups = {m.groupId, for (final c in own) ?c.groupId};
  final turns = {
    for (final c in own) monthOf(c.fromMonth),
    for (final g in groups)
      for (final c in rules.changesOf(g)) monthOf(c.fromMonth),
  }.where((t) => t.isAfter(first)).toList()..sort();
  final group = rules.groups[groupIn(m, own, _within(monthOf(today), first, m.leftOn))];
  final dueDay = group == null ? 1 : (group.dueDay == FeeGroup.joiningDay ? m.joinedOn.day : group.dueDay);
  return DuePlan(
    start: m.joinedOn,
    end: m.leftOn,
    dueDay: dueDay,
    amount: memberFeeIn(m, own, rules, first),
    changes: [for (final t in turns) (t, memberFeeIn(m, own, rules, t))],
  );
}

DateTime _within(DateTime month, DateTime first, DateTime? end) {
  if (month.isBefore(first)) return first;
  if (end != null && month.isAfter(monthOf(end))) return monthOf(end).isBefore(first) ? first : monthOf(end);
  return month;
}

class ChargeState {
  final FeeCharge charge;
  final double paid;

  const ChargeState(this.charge, this.paid);

  String get id => charge.id;
  double get left => math.max(0, _cents(charge.amount) - _cents(paid)) / 100;
  bool get settled => left < 0.005;
  bool get partPaid => paid >= 0.005 && !settled;

  bool owedBy(DateTime day) => !charge.dueOn.isAfter(dayOf(day));
}

typedef FeeAfter = ({MonthlyDues dues, List<ChargeState> charges});

class MemberState {
  final FeeMember member;

  /// Null while the person has not reached this device yet.
  final Person? person;

  final FeeGroup? group;

  final List<FeeChange> changes;

  final List<FeePayment> payments;

  final List<ChargeState> charges;
  final MonthlyDues dues;

  const MemberState._(this.member, this.person, this.group, this.changes, this.payments, this.charges, this.dues);

  factory MemberState.of(
    FeeMember m,
    Person? person,
    FeeRules rules,
    List<FeeChange> own,
    List<FeeCharge> charges,
    List<FeePayment> payments, {
    DateTime? now,
  }) {
    final today = dayOf(now ?? DateTime.now());
    final plan = feePlan(m, own, rules, today);
    final dues = MonthlyDues.of(plan, [
      for (final p in payments)
        if (p.chargeId == null) (p.id, p.occurredAt, p.amount),
    ], now: today);
    final group = rules.groups[groupIn(m, own, _within(monthOf(today), plan.firstMonth, m.leftOn))];
    return MemberState._(m, person, group, own, payments, _charges(charges, payments), dues);
  }

  static List<ChargeState> _charges(List<FeeCharge> charges, Iterable<FeePayment> payments) {
    final paid = <String, int>{};
    for (final p in payments) {
      if (p.chargeId != null) paid[p.chargeId!] = (paid[p.chargeId!] ?? 0) + _cents(p.amount);
    }
    return [for (final c in charges) ChargeState(c, (paid[c.id] ?? 0) / 100)]
      ..sort((a, b) => a.charge.dueOn.compareTo(b.charge.dueOn));
  }

  String get id => member.id;
  String get name => person?.name ?? 'Member';
  DateTime get today => dues.today;
  DuePlan get plan => dues.plan;

  bool get left => member.leftOn != null && member.leftOn!.isBefore(today);

  bool get leaving => member.leftOn != null && !left;

  bool get started => !today.isBefore(member.joinedOn);

  ChargeState? charge(String id) => charges.where((c) => c.id == id).firstOrNull;

  List<ChargeState> get chargesOwing => [for (final c in charges) if (!c.settled && c.owedBy(today)) c];

  double get chargesOwed => chargesOwing.fold(0, (s, c) => s + _cents(c.left)) / 100;

  double get owed => (_cents(dues.owed) + _cents(chargesOwed)) / 100;

  bool get owing => owed >= 0.005;

  String groupIdIn(DateTime month) => groupIn(member, changes, _within(monthOf(month), plan.firstMonth, member.leftOn));

  /// Joined by the end of [month] and had not left before it began.
  bool memberIn(DateTime month) {
    final m = monthOf(month);
    return !monthOf(member.joinedOn).isAfter(m) && (member.leftOn == null || !monthOf(member.leftOn!).isBefore(m));
  }

  /// The due day of the oldest fee or charge still owed.
  DateTime? get owingSince {
    final days = [?dues.unpaid.firstOrNull?.dueOn, for (final c in chargesOwing) c.charge.dueOn]..sort();
    return days.firstOrNull;
  }

  /// A fee paid with a charge still owed is part paid; a member who left owing only a charge has not paid.
  DueStatus get status {
    final s = dues.status;
    if (chargesOwed < 0.005) return s;
    return switch (s) {
      DueStatus.paid => DueStatus.partPaid,
      DueStatus.settled => DueStatus.notPaid,
      _ => s,
    };
  }

  double get feeNow => plan.amountIn(_within(dues.thisMonth, plan.firstMonth, member.leftOn));

  bool get onGroupFeeNow => onGroupFee(member, changes, _within(dues.thisMonth, plan.firstMonth, member.leftOn));

  (DateTime, double)? get nextFee {
    final now = feeNow;
    for (final (m, a) in plan.changes) {
      if (m.isAfter(dues.thisMonth) && plan.covers(m) && (a - now).abs() >= 0.005) return (m, a);
    }
    return null;
  }

  /// Everything owed now, or else next month's fee.
  double get toCollect => owing ? owed : (dues.next?.left ?? 0);

  double monthsAmount(int n) => dues.open.take(n).fold(0, (s, m) => s + _cents(m.left)) / 100;

  double get paidTotal => payments.fold(0, (s, p) => s + _cents(p.amount)) / 100;

  double paidIn(DateTime from, DateTime to) =>
      payments.where((p) => !p.occurredAt.isBefore(from) && p.occurredAt.isBefore(to)).fold(0, (s, p) => s + _cents(p.amount)) /
      100;

  List<FeePayment> rowsOf(String receiptId) => [for (final p in payments) if (p.receiptId == receiptId) p];

  List<String> get receipts => {for (final p in payments.reversed) p.receiptId}.toList();

  FeeAfter? after(String receiptId) {
    final last = payments.lastIndexWhere((p) => p.receiptId == receiptId);
    if (last < 0) return null;
    final kept = payments.sublist(0, last + 1);
    final dues = MonthlyDues.of(plan, [
      for (final p in kept)
        if (p.chargeId == null) (p.id, p.occurredAt, p.amount),
    ], now: payments[last].occurredAt);
    return (dues: dues, charges: _charges([for (final c in charges) c.charge], kept));
  }
}

class FeeTotals {
  final double expected;
  final double collected;
  final double outstanding;
  final double arrears;

  const FeeTotals(this.expected, this.collected, this.outstanding, this.arrears);

  /// Expected, collected and outstanding for [month], this month by default; arrears are always as of today.
  factory FeeTotals.of(Iterable<MemberState> members, DateTime today, {DateTime? month}) {
    final now = monthOf(today), m0 = monthOf(month ?? today), next = monthAfter(m0, 1);
    var expected = 0, collected = 0, outstanding = 0, arrears = 0;
    for (final m in members) {
      expected += _cents(m.plan.amountIn(m0));
      collected += _cents(m.paidIn(m0, next));
      outstanding += _cents(m.plan.covers(m0) ? m.dues.month(m0)?.left ?? 0 : 0);
      arrears += _cents(m.dues.arrears);
      for (final c in m.charges) {
        final day = c.charge.dueOn;
        if (monthOf(day) == m0) {
          expected += _cents(c.charge.amount);
          outstanding += _cents(c.left);
        }
        if (day.isBefore(now)) arrears += _cents(c.left);
      }
    }
    return FeeTotals(expected / 100, collected / 100, outstanding / 100, arrears / 100);
  }
}

class FeeBook {
  final List<FeeGroup> groups;

  final List<MemberState> members;
  final DateTime today;
  final FeeRules rules;

  const FeeBook(this.groups, this.members, this.today, this.rules);

  static final empty = FeeBook(const [], const [], DateTime(2000), FeeRules(const [], const []));

  double feeNow(String groupId) => rules.feeIn(groupId, today);

  FeeChange? nextFee(String groupId) =>
      rules.changesOf(groupId).where((c) => c.fromMonth.isAfter(monthOf(today))).firstOrNull;

  FeeGroup? group(String id) => groups.where((g) => g.id == id).firstOrNull;

  MemberState? member(String id) => members.where((m) => m.id == id).firstOrNull;

  /// Everyone who has not left, and anyone who left owing.
  List<MemberState> get active => [for (final m in members) if (!m.left || m.owing) m];

  List<MemberState> inGroup(String? groupId) =>
      groupId == null ? active : [for (final m in active) if (m.group?.id == groupId) m];

  /// By the group each member was in that month; a null [groupId] is those whose group is no longer here.
  List<MemberState> inGroupAt(String? groupId, DateTime month) {
    final known = {for (final g in groups) g.id};
    return [
      for (final m in members)
        if (groupId == null ? !known.contains(m.groupIdIn(month)) : m.groupIdIn(month) == groupId) m,
    ];
  }

  int countIn(String groupId) => members.where((m) => !m.left && m.group?.id == groupId).length;

  bool used(String groupId) =>
      members.any((m) => m.member.groupId == groupId || m.changes.any((c) => c.groupId == groupId));

  /// Members who left count for what they paid or still owe.
  FeeTotals totals([String? groupId, DateTime? month]) =>
      FeeTotals.of(groupId == null ? members : members.where((m) => m.group?.id == groupId), today, month: month);

  List<MemberState> list({String? groupId, FeeShow show = FeeShow.all, String query = ''}) {
    final q = query.trim().toLowerCase();
    final digits = q.replaceAll(RegExp(r'[^0-9]'), '');
    return [
      for (final m in members)
        if ((groupId == null || m.group?.id == groupId) &&
            feeShows(m, show) &&
            (q.isEmpty ||
                m.name.toLowerCase().contains(q) ||
                (digits.length >= 3 && (m.person?.phone ?? '').replaceAll(RegExp(r'[^0-9]'), '').contains(digits))))
          m,
    ];
  }

  List<MemberState> toRemind([String? groupId]) => [for (final m in list(groupId: groupId)) if (m.owing && m.started) m];

  static Map<DueStatus, int> counts(Iterable<MemberState> of) {
    final out = <DueStatus, int>{};
    for (final m in of) {
      out[m.status] = (out[m.status] ?? 0) + 1;
    }
    return out;
  }

  static FeeBook of({
    required List<FeeGroup> groups,
    required List<FeeMember> members,
    required List<Person> people,
    required List<FeeChange> changes,
    required List<FeeCharge> charges,
    required List<FeePayment> payments,
    DateTime? now,
  }) {
    final today = dayOf(now ?? DateTime.now());
    final rules = FeeRules(groups, changes);
    final byId = {for (final p in people) p.id: p};
    final ownOf = <String, List<FeeChange>>{};
    for (final c in changes) {
      if (c.memberId != null) (ownOf[c.memberId!] ??= []).add(c);
    }
    final chargesOf = <String, List<FeeCharge>>{};
    for (final c in charges) {
      (chargesOf[c.memberId] ??= []).add(c);
    }
    final paidOf = <String, List<FeePayment>>{};
    for (final p in payments) {
      (paidOf[p.memberId] ??= []).add(p);
    }
    final states = [
      for (final m in members)
        MemberState.of(
          m,
          byId[m.personId],
          rules,
          [...?ownOf[m.id]]..sort(_byMonth),
          chargesOf[m.id] ?? const [],
          [...?paidOf[m.id]]..sort((a, b) {
            final d = a.occurredAt.compareTo(b.occurredAt);
            if (d != 0) return d;
            final c = a.createdAt.compareTo(b.createdAt);
            return c != 0 ? c : a.id.compareTo(b.id);
          }),
          now: today,
        ),
    ]..sort((a, b) {
      final n = a.name.toLowerCase().compareTo(b.name.toLowerCase());
      return n != 0 ? n : a.member.joinedOn.compareTo(b.member.joinedOn);
    });
    final sorted = [...groups]..sort((a, b) {
      final o = a.sortOrder.compareTo(b.sortOrder);
      return o != 0 ? o : a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return FeeBook(sorted, states, today, rules);
  }
}

List<({String name, String phone})> parseMemberList(String text) {
  final out = <({String name, String phone})>[];
  for (final raw in text.split(RegExp(r'[\r\n]+'))) {
    var line = raw.replaceFirst(RegExp(r'^\s*(\d{1,3}\s*[.):-]\s*|[-*•]\s*)'), '').trim();
    var phone = '';
    final m = RegExp(r'^(.*?)[\s,;:-]*(\+?\d[\d ()-]{5,}\d)$').firstMatch(line);
    if (m != null && m.group(1)!.trim().isNotEmpty) {
      line = m.group(1)!;
      phone = m.group(2)!.trim();
    }
    final name = line.replaceAll(RegExp(r'[\s,;:-]+$'), '').replaceAll(RegExp(r'\s+'), ' ').trim();
    if (RegExp(r'\p{L}', unicode: true).hasMatch(name)) out.add((name: name.length > 80 ? name.substring(0, 80).trim() : name, phone: phone));
  }
  return out;
}

enum FeeShow { all, paid, partPaid, notPaid, overdue, left }

bool feeShows(MemberState m, FeeShow show) => switch (show) {
  FeeShow.all => !m.left || m.owing,
  FeeShow.paid => m.status == DueStatus.paid,
  FeeShow.partPaid => m.status == DueStatus.partPaid,
  FeeShow.notPaid => m.status == DueStatus.notPaid,
  FeeShow.overdue => m.status == DueStatus.overdue,
  FeeShow.left => m.left,
};

/// The oldest first by due day, months and charges together. What is beyond them pays months ahead.
({double months, List<(String, double)> charges}) feeSplit(MemberState s, double amount, Set<String> chargeIds) {
  final total = _cents(amount);
  var left = total;
  final charges = [for (final c in s.charges) if (chargeIds.contains(c.id) && !c.settled) c];
  final parts = <(String, int)>[];
  var i = 0;
  void chargesUpTo(DateTime? day) {
    while (left > 0 && i < charges.length && (day == null || !charges[i].charge.dueOn.isAfter(day))) {
      final take = math.min(left, _cents(charges[i].left));
      parts.add((charges[i].id, take));
      left -= take;
      i++;
    }
  }

  for (final m in s.dues.open) {
    chargesUpTo(m.dueOn);
    if (left <= 0) break;
    left -= math.min(left, _cents(m.left));
  }
  chargesUpTo(null);
  final toCharges = parts.fold(0, (sum, p) => sum + p.$2);
  return (months: (total - toCharges) / 100, charges: [for (final (id, c) in parts) (id, c / 100)]);
}

String _and(List<String> items) =>
    items.length <= 1 ? items.join() : '${items.sublist(0, items.length - 1).join(', ')} and ${items.last}';

String owedFor(List<DueMonth> months, List<ChargeState> charges) => _and([
  if (months.isNotEmpty) 'the fee for ${monthsText([for (final m in months) m.month])}',
  for (final c in charges) c.charge.what,
]);

String feeAskText(MemberState s, {String from = ''}) {
  final hello = from.trim().isEmpty ? 'Hello' : 'Hello, this is ${from.trim()}';
  final unpaid = s.dues.unpaid;
  if (s.owing) {
    final what = owedFor(unpaid, s.chargesOwing);
    if (s.dues.lateDays > 0) {
      return '$hello. A reminder that ${Fmt.money(s.owed)} is overdue for ${s.name}: $what. '
          'Please pay it at your earliest. Thank you.';
    }
    final due = unpaid.isEmpty ? 'is due now' : 'is due on ${Fmt.yearDay(unpaid.last.dueOn)}';
    return '$hello. A reminder that ${Fmt.money(s.owed)} for ${s.name}, $what, $due. Thank you.';
  }
  final next = s.dues.next;
  if (next == null) return '$hello. Thank you: the fees for ${s.name} are paid in full.';
  return '$hello. A reminder that ${Fmt.money(next.left)} for ${s.name}, the fee for ${Fmt.month(next.month)}, '
      'is due on ${Fmt.yearDay(next.dueOn)}. Thank you.';
}

MoneyReceipt? feeReceipt(MemberState s, String receiptId, {required String issuer, List<String> issuerLines = const []}) {
  final rows = s.rowsOf(receiptId);
  final after = s.after(receiptId);
  if (rows.isEmpty || after == null) return null;
  final lines = <(String, double)>[];
  for (final p in rows) {
    final chargeId = p.chargeId;
    if (chargeId == null) {
      var counted = 0.0;
      for (final (month, amount) in after.dues.covers[p.id] ?? const <(DateTime, double)>[]) {
        final m = after.dues.month(month);
        final whole = m == null || (amount - m.amount).abs() < 0.005;
        lines.add(('Fee for ${Fmt.month(month)}${whole ? '' : (m.settled ? ' (rest)' : ' (part)')}', amount));
        counted += amount;
      }
      if (p.amount - counted >= 0.005) lines.add(('More than the fees owed', p.amount - counted));
    } else {
      final c = after.charges.where((x) => x.id == chargeId).firstOrNull;
      final whole = c == null || (p.amount - c.charge.amount).abs() < 0.005;
      lines.add(('${c?.charge.what ?? 'A charge'}${whole ? '' : (c.settled ? ' (rest)' : ' (part)')}', p.amount));
    }
  }
  final day = rows.first.occurredAt;
  final paidHere = {for (final p in rows) ?p.chargeId};
  final chargesOwed = [
    for (final c in after.charges)
      if (!c.settled && (c.owedBy(day) || paidHere.contains(c.id))) c,
  ];
  final outstanding = (_cents(after.dues.owed) + chargesOwed.fold(0, (sum, c) => sum + _cents(c.left))) / 100;
  final upTo = after.dues.paidUpTo;
  return MoneyReceipt(
    title: 'Fee receipt',
    number: receiptNumber(receiptId),
    date: day,
    issuer: issuer,
    issuerLines: issuerLines,
    payer: s.name,
    payerPhone: s.person?.phone ?? '',
    about: s.group?.name ?? '',
    lines: lines,
    amount: rows.fold(0, (sum, p) => sum + p.amount),
    outstanding: outstanding,
    outstandingFor: _and([
      if (after.dues.unpaid.isNotEmpty) monthsText([for (final m in after.dues.unpaid) m.month]),
      for (final c in chargesOwed) c.charge.what,
    ]),
    paidUpTo: outstanding < 0.005 && upTo != null ? Fmt.month(upTo) : null,
    note: rows.first.note,
  );
}

String feeDayText(List<(String, double)> unpaid, DateTime month) {
  final total = unpaid.fold(0, (s, x) => s + _cents(x.$2)) / 100;
  final fee = '${DateFormat('MMMM').format(month)} fee';
  if (unpaid.length == 1) return '${unpaid.single.$1} has not paid the $fee, ${Fmt.money(total)}';
  return '${unpaid.length} members have not paid the $fee, ${Fmt.money(total)} in all';
}

Future<List<DueItem>> feesDue(LedgerRepository repo) async {
  final accounts = {
    for (final a in await repo.accounts())
      if (a.type == AccountType.fees && a.canEdit) a.id: a.name,
  };
  if (accounts.isEmpty) return const [];
  final fees = FeeRepository(repo);
  bool mine(String accountId) => accounts.containsKey(accountId);
  final book = FeeBook.of(
    groups: [for (final g in await fees.groups()) if (mine(g.accountId)) g],
    members: [for (final m in await fees.members()) if (mine(m.accountId)) m],
    people: [for (final p in await repo.people()) if (mine(p.accountId)) p],
    changes: [for (final c in await fees.changes()) if (mine(c.accountId)) c],
    charges: const [],
    payments: [for (final p in await fees.payments()) if (mine(p.accountId) && p.chargeId == null) p],
  );
  final days = <(String, DateTime), (DateTime, List<(String, double)>)>{};
  for (final s in book.members) {
    for (final month in [monthOf(book.today), monthAfter(monthOf(book.today), 1)]) {
      if (!s.plan.covers(month)) continue;
      final left = s.dues.month(month)?.left ?? s.plan.amountIn(month);
      if (left < 0.005) continue;
      final due = s.plan.dueOnIn(month);
      days.putIfAbsent((s.member.accountId, due), () => (month, [])).$2.add((s.name, left));
    }
  }
  return [
    for (final MapEntry(key: (account, due), value: (month, unpaid)) in days.entries)
      DueItem(
        key: 'fees:$account:${dayCode(due)}',
        due: due,
        title: accounts[account]!,
        say: (_) => feeDayText(unpaid, month),
        nudge: true,
      ),
  ]..sort((a, b) => a.due.compareTo(b.due));
}
