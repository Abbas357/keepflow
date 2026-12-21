import 'dart:math' as math;

import '../core/utils/formatters.dart';
import '../data/models/models.dart';

export '../core/utils/days.dart';

/// Money is worked out in whole cents, so a split never loses or makes one.
int toCents(num v) => (v * 100).round();

double fromCents(int cents) => cents / 100;

/// The cents left over go one each to the largest remainders, the earlier person first on a tie, so the parts add up to [total].
List<int> apportion(int total, List<int> weights) {
  final sum = weights.fold<int>(0, (a, w) => a + w);
  if (sum <= 0 || weights.any((w) => w < 0)) throw ArgumentError.value(weights, 'weights');
  final parts = <int>[], rest = <int>[];
  for (final w in weights) {
    final x = total * w;
    parts.add(x ~/ sum);
    rest.add(x % sum);
  }
  var left = total - parts.fold<int>(0, (a, p) => a + p);
  final order = [for (var i = 0; i < weights.length; i++) i]
    ..sort((a, b) => rest[b] != rest[a] ? rest[b].compareTo(rest[a]) : a.compareTo(b));
  for (final i in order) {
    if (left == 0) break;
    parts[i]++;
    left--;
  }
  return parts;
}

typedef SplitInput = ({String personId, double value});

class SplitResult {
  final Map<String, int> parts;

  final Map<String, double> weights;
  final String? error;

  const SplitResult(this.parts, {this.weights = const {}, this.error});

  const SplitResult.refused(String this.error) : parts = const {}, weights = const {};

  bool get ok => error == null;
}

/// Refused when the amounts do not add up to the total, the percentages to 100, or no one is in it.
SplitResult splitExpense(GroupSplit how, double total, List<SplitInput> inputs) {
  final cents = toCents(total);
  if (cents <= 0) return const SplitResult.refused('Enter the amount first');
  if (inputs.any((i) => i.value < 0 || i.value.isNaN)) return const SplitResult.refused('No part can be below zero');
  final inIt = [
    for (final i in inputs)
      if (i.value > 0) i,
  ];
  switch (how) {
    case GroupSplit.equal:
      if (inIt.isEmpty) return const SplitResult.refused('Choose who it is split between');
      final parts = apportion(cents, [for (final _ in inIt) 1]);
      return SplitResult({for (final (k, i) in inIt.indexed) i.personId: parts[k]});
    case GroupSplit.exact:
      return exactParts(cents, inputs, short: 'still to split', over: 'more than the amount');
    case GroupSplit.shares:
      final w = [for (final i in inIt) toCents(i.value)];
      if (w.every((x) => x == 0)) return const SplitResult.refused('Give at least one person a share');
      final parts = apportion(cents, w);
      return SplitResult(
        {for (final (k, i) in inIt.indexed) i.personId: parts[k]},
        weights: {for (final i in inIt) i.personId: i.value},
      );
    case GroupSplit.percent:
      final w = [for (final i in inIt) toCents(i.value)];
      final sum = w.fold<int>(0, (a, x) => a + x);
      if (sum != 10000) {
        return SplitResult.refused('The percentages add up to ${Fmt.number(fromCents(sum))}%, not 100%');
      }
      final parts = apportion(cents, w);
      return SplitResult(
        {for (final (k, i) in inIt.indexed) i.personId: parts[k]},
        weights: {for (final i in inIt) i.personId: i.value},
      );
  }
}

SplitResult exactParts(int total, List<SplitInput> inputs, {required String short, required String over}) {
  final parts = {
    for (final i in inputs)
      if (toCents(i.value) > 0) i.personId: toCents(i.value),
  };
  if (parts.isEmpty) return const SplitResult.refused('Enter at least one amount');
  final left = total - parts.values.fold<int>(0, (a, p) => a + p);
  if (left > 0) return SplitResult.refused('${Fmt.money(fromCents(left))} $short');
  if (left < 0) return SplitResult.refused('${Fmt.money(fromCents(-left))} $over');
  return SplitResult(parts);
}

typedef SettleStep = ({String from, String to, int cents});

/// Above this many people with a balance the fewest payments are not searched for; they are still at most one fewer than the people.
const _exactUpTo = 16;

/// People who owe each other exactly are kept apart, so each such group needs one payment fewer.
List<SettleStep> fewestPayments(List<({String id, int cents})> balances) {
  final open = [
    for (final b in balances)
      if (b.cents != 0) b,
  ];
  final groups = open.length <= _exactUpTo ? _zeroSumGroups(open) : [open];
  return [for (final g in groups) ..._settle(g)];
}

List<List<({String id, int cents})>> _zeroSumGroups(List<({String id, int cents})> open) {
  final n = open.length;
  if (n == 0) return const [];
  final size = 1 << n;
  final sums = List<int>.filled(size, 0);
  // best[mask]: the most prefixes adding up to zero in any order of mask.
  final best = List<int>.filled(size, 0);
  for (var mask = 1; mask < size; mask++) {
    final low = mask & -mask;
    sums[mask] = sums[mask ^ low] + open[low.bitLength - 1].cents;
    var most = 0;
    for (var i = 0; i < n; i++) {
      if (mask & (1 << i) != 0) most = math.max(most, best[mask ^ (1 << i)]);
    }
    best[mask] = most + (sums[mask] == 0 ? 1 : 0);
  }
  final order = <int>[];
  for (var mask = size - 1; mask != 0;) {
    final need = best[mask] - (sums[mask] == 0 ? 1 : 0);
    final i = [for (var i = 0; i < n; i++) i].firstWhere(
      (i) => mask & (1 << i) != 0 && best[mask ^ (1 << i)] == need,
    );
    order.add(i);
    mask ^= 1 << i;
  }
  final groups = <List<({String id, int cents})>>[];
  var group = <({String id, int cents})>[];
  var run = 0;
  for (final i in order.reversed) {
    group.add(open[i]);
    run += open[i].cents;
    if (run == 0) {
      groups.add(group);
      group = [];
    }
  }
  if (group.isNotEmpty) groups.add(group);
  return groups;
}

/// The one who owes most pays the one owed most, until all are even.
List<SettleStep> _settle(List<({String id, int cents})> group) {
  final left = {for (final b in group) b.id: b.cents};
  final steps = <SettleStep>[];
  while (true) {
    String? payer, payee;
    for (final MapEntry(key: id, value: v) in left.entries) {
      if (v < 0 && (payer == null || v < left[payer]!)) payer = id;
      if (v > 0 && (payee == null || v > left[payee]!)) payee = id;
    }
    if (payer == null || payee == null) break;
    final pay = math.min(-left[payer]!, left[payee]!);
    steps.add((from: payer, to: payee, cents: pay));
    left[payer] = left[payer]! + pay;
    left[payee] = left[payee]! - pay;
  }
  return steps;
}

class GroupPerson {
  final Person person;

  /// Null for someone in an expense who is no longer in the group.
  final GroupMember? member;

  final int index;
  final bool isMe;

  const GroupPerson(this.person, this.member, this.index, {this.isMe = false});

  String get id => person.id;
  String get name => person.name;
  bool get left => member?.left ?? true;

  String get label => isMe ? 'You' : name;
}

class PersonBalance {
  final GroupPerson who;
  final int paid;
  final int share;
  final int sent;
  final int received;

  const PersonBalance(this.who, {this.paid = 0, this.share = 0, this.sent = 0, this.received = 0});

  /// Above zero they get money back; below zero they owe.
  int get cents => paid - share + sent - received;
  double get amount => fromCents(cents);
  bool get settled => cents == 0;
}

sealed class GroupLine {
  DateTime get at;
  DateTime get made;
}

class ExpenseLine extends GroupLine {
  final GroupExpense expense;
  final Map<String, int> payers;
  final Map<String, int> shares;

  final Map<String, double> weights;

  ExpenseLine(this.expense, this.payers, this.shares, [this.weights = const {}]);

  @override
  DateTime get at => expense.occurredAt;

  @override
  DateTime get made => expense.createdAt;

  /// Not complete while a change is still arriving from another device.
  bool get complete {
    final total = toCents(expense.amount);
    return payers.values.fold<int>(0, (a, c) => a + c) == total && shares.values.fold<int>(0, (a, c) => a + c) == total;
  }

  int paidBy(String id) => payers[id] ?? 0;
  int partOf(String id) => shares[id] ?? 0;
}

class SettlementLine extends GroupLine {
  final GroupSettlement settlement;
  final GroupPerson from;
  final GroupPerson to;

  SettlementLine(this.settlement, this.from, this.to);

  @override
  DateTime get at => settlement.occurredAt;

  @override
  DateTime get made => settlement.createdAt;
}

class GroupSpending {
  final int spent;
  final int count;
  final Map<String, int> paid;
  final Map<String, int> share;

  /// Largest first.
  final List<({String what, int cents, int count})> titles;

  const GroupSpending(this.spent, this.count, this.paid, this.share, this.titles);
}

class GroupBook {
  final List<GroupPerson> people;
  final GroupPerson? me;
  final List<GroupLine> lines;
  final Map<String, PersonBalance> balances;
  final List<SettleStep> suggestions;

  final int spent;
  final int expenseCount;

  const GroupBook._(
    this.people,
    this.me,
    this.lines,
    this.balances,
    this.suggestions,
    this.spent,
    this.expenseCount,
  );

  static final empty = GroupBook.of(members: const [], people: const []);

  factory GroupBook.of({
    required List<GroupMember> members,
    required List<Person> people,
    List<GroupExpense> expenses = const [],
    List<GroupPart> payers = const [],
    List<GroupPart> shares = const [],
    List<GroupSettlement> settlements = const [],
    String? me,
  }) {
    final person = {for (final p in people) p.id: p};
    final found = <String, GroupPerson>{};
    GroupPerson? mine;
    for (final m in members) {
      final p = person[m.personId];
      if (p == null) continue;
      final gp = GroupPerson(p, m, found.length, isMe: me != null && m.userId == me && mine == null);
      if (gp.isMe) mine = gp;
      found[p.id] = gp;
    }
    GroupPerson who(String id, String accountId) => found[id] ??= GroupPerson(
      person[id] ??
          Person(
            id: id,
            accountId: accountId,
            name: 'Someone removed',
            createdAt: DateTime(2000),
            updatedAt: DateTime(2000),
          ),
      null,
      found.length,
    );

    Map<String, Map<String, int>> partsOf(List<GroupPart> parts, Map<String, String> rev) {
      final out = <String, Map<String, int>>{};
      for (final p in parts) {
        if (rev[p.expenseId] != p.rev) continue;
        final m = out[p.expenseId] ??= {};
        m[p.personId] = (m[p.personId] ?? 0) + toCents(p.amount);
      }
      return out;
    }

    final rev = {for (final e in expenses) e.id: e.rev};
    final paidOf = partsOf(payers, rev);
    final shareOf = partsOf(shares, rev);
    final weightOf = <String, Map<String, double>>{
      for (final p in shares)
        if (rev[p.expenseId] == p.rev && p.weight != null) p.expenseId: {},
    };
    for (final p in shares) {
      if (rev[p.expenseId] == p.rev && p.weight != null) weightOf[p.expenseId]![p.personId] = p.weight!;
    }
    final paid = <String, int>{}, share = <String, int>{}, sent = <String, int>{}, received = <String, int>{};
    final lines = <GroupLine>[];
    var spent = 0, count = 0;
    for (final e in expenses) {
      final line = ExpenseLine(e, paidOf[e.id] ?? const {}, shareOf[e.id] ?? const {}, weightOf[e.id] ?? const {});
      lines.add(line);
      if (!line.complete) continue;
      spent += toCents(e.amount);
      count++;
      for (final MapEntry(key: id, value: c) in line.payers.entries) {
        who(id, e.accountId);
        paid[id] = (paid[id] ?? 0) + c;
      }
      for (final MapEntry(key: id, value: c) in line.shares.entries) {
        who(id, e.accountId);
        share[id] = (share[id] ?? 0) + c;
      }
    }
    for (final s in settlements) {
      final from = who(s.fromId, s.accountId), to = who(s.toId, s.accountId);
      lines.add(SettlementLine(s, from, to));
      sent[from.id] = (sent[from.id] ?? 0) + toCents(s.amount);
      received[to.id] = (received[to.id] ?? 0) + toCents(s.amount);
    }
    lines.sort((a, b) => b.at != a.at ? b.at.compareTo(a.at) : b.made.compareTo(a.made));

    final everyone = found.values.toList();
    final balances = {
      for (final p in everyone)
        p.id: PersonBalance(
          p,
          paid: paid[p.id] ?? 0,
          share: share[p.id] ?? 0,
          sent: sent[p.id] ?? 0,
          received: received[p.id] ?? 0,
        ),
    };
    final steps = fewestPayments([for (final p in everyone) (id: p.id, cents: balances[p.id]!.cents)])
      ..sort((a, b) => b.cents.compareTo(a.cents));
    return GroupBook._(everyone, mine, lines, balances, steps, spent, count);
  }

  bool get setUp => people.isNotEmpty;

  List<GroupPerson> get active => [
    for (final p in people)
      if (!p.left) p,
  ];

  List<GroupPerson> get members => [
    for (final p in people)
      if (p.member != null) p,
  ];

  GroupPerson? person(String id) => people.where((p) => p.id == id).firstOrNull;

  PersonBalance balanceOf(String id) => balances[id] ?? PersonBalance(person(id)!);

  bool get settled => suggestions.isEmpty;

  /// They paid, have a part, or sent or got money, so they can only leave.
  bool busy(String id) => lines.any(
    (l) => switch (l) {
      ExpenseLine() => l.payers.containsKey(id) || l.shares.containsKey(id),
      SettlementLine() => l.from.id == id || l.to.id == id,
    },
  );

  int suggested(String from, String to) =>
      suggestions.where((s) => s.from == from && s.to == to).firstOrNull?.cents ?? 0;

  /// Counted as [spent] is, from [from] up to [to]; settlements are not spending.
  GroupSpending spending({DateTime? from, DateTime? to}) {
    var spent = 0, count = 0;
    final paid = <String, int>{}, share = <String, int>{};
    final byTitle = <String, ({int cents, int count})>{};
    for (final l in lines) {
      if (l is! ExpenseLine || !l.complete) continue;
      final at = l.expense.occurredAt;
      if ((from != null && at.isBefore(from)) || (to != null && !at.isBefore(to))) continue;
      final cents = toCents(l.expense.amount);
      spent += cents;
      count++;
      for (final MapEntry(key: id, value: c) in l.payers.entries) {
        paid[id] = (paid[id] ?? 0) + c;
      }
      for (final MapEntry(key: id, value: c) in l.shares.entries) {
        share[id] = (share[id] ?? 0) + c;
      }
      final had = byTitle[l.expense.what];
      byTitle[l.expense.what] = (cents: (had?.cents ?? 0) + cents, count: (had?.count ?? 0) + 1);
    }
    final titles = [for (final MapEntry(key: what, value: v) in byTitle.entries) (what: what, cents: v.cents, count: v.count)]
      ..sort((a, b) => b.cents.compareTo(a.cents));
    return GroupSpending(spent, count, paid, share, titles);
  }

  List<String> get titles {
    final count = <String, int>{};
    for (final l in lines) {
      if (l is ExpenseLine) count[l.expense.what] = (count[l.expense.what] ?? 0) + 1;
    }
    return count.keys.toList()..sort((a, b) => count[b]!.compareTo(count[a]!));
  }
}

String balanceWords(PersonBalance b) => b.cents > 0
    ? 'gets back ${Fmt.money(b.amount)}'
    : (b.cents < 0 ? 'owes ${Fmt.money(-b.amount)}' : 'settled up');

String groupSummary(String title, GroupBook book) {
  final count = book.expenseCount == 1 ? '1 expense' : '${book.expenseCount} expenses';
  String name(String id) => book.person(id)?.name ?? 'Someone';
  return [
    title,
    'Total spent: ${Fmt.money(fromCents(book.spent))} ($count)',
    '',
    'Balances',
    for (final p in book.people)
      if (book.balanceOf(p.id) case final b when b.paid != 0 || b.share != 0 || !b.settled)
        '${p.name}: paid ${Fmt.money(fromCents(b.paid))}, share ${Fmt.money(fromCents(b.share))}, ${balanceWords(b)}',
    '',
    if (book.settled)
      'Everyone is settled up.'
    else ...[
      'To settle up',
      for (final s in book.suggestions) '${name(s.from)} pays ${name(s.to)} ${Fmt.money(fromCents(s.cents))}',
    ],
  ].join('\n');
}

String settleReminder(String title, GroupBook book, SettleStep step) {
  final from = book.person(step.from)!, to = book.person(step.to)!;
  final whom = to.isMe ? 'me' : to.name;
  return 'Hi ${from.name}, for $title you owe $whom ${Fmt.money(fromCents(step.cents))}. Thank you!';
}
