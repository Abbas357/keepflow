import 'package:keepflow/data/models/models.dart';
import 'package:keepflow/state/bills.dart';
import 'package:keepflow/state/committee.dart';
import 'package:keepflow/state/debts.dart';
import 'package:keepflow/state/group.dart';
import 'package:keepflow/state/savings.dart';
import 'package:flutter_test/flutter_test.dart';

final _made = DateTime(2027, 1, 1);
var _n = 0;

Person _person(String name) => Person(id: name, accountId: 'a', name: name, createdAt: _made, updatedAt: _made);

void main() {
  final now = DateTime(2027, 3, 15, 10);

  group('debts', () {
    DebtEntry line(String who, DebtKind kind, double amount, {int? dueIn, bool paidBack = false}) => DebtEntry(
      id: 'd${_n++}',
      accountId: 'a',
      personId: who,
      kind: kind,
      type: switch (kind) {
        DebtKind.give => EntryType.cashOut,
        DebtKind.take => EntryType.cashIn,
        DebtKind.settle => paidBack ? EntryType.cashOut : EntryType.cashIn,
      },
      amount: amount,
      occurredAt: dayAfter(now, -30 + _n),
      dueOn: dueIn == null ? null : dayAfter(now, dueIn),
      createdAt: _made,
      updatedAt: _made,
    );

    test('given, taken and settled add up to the balance', () {
      final book = DebtBook.of(
        [_person('Ali'), _person('Sara')],
        [
          line('Ali', DebtKind.give, 12000),
          line('Ali', DebtKind.settle, 2000),
          line('Ali', DebtKind.give, 3000),
          line('Sara', DebtKind.take, 8000),
          line('Sara', DebtKind.settle, 3000, paidBack: true),
        ],
        now: now,
      );
      final ali = book.person('Ali')!, sara = book.person('Sara')!;
      expect((ali.given, ali.taken, ali.settled, ali.balance), (15000, 0, 2000, 13000));
      expect((sara.given, sara.taken, sara.settled, sara.balance), (0, 8000, 3000, -5000));
      expect(book.toGet - book.toGive, book.net);
    });

    test('due dates: overdue, this week up to six days ahead, later, and none without a date', () {
      final book = DebtBook.of(
        [_person('Ali'), _person('Bilal'), _person('Hina'), _person('Omar'), _person('Sara')],
        [
          line('Ali', DebtKind.give, 5000, dueIn: 7),
          line('Bilal', DebtKind.give, 3500, dueIn: 0),
          line('Hina', DebtKind.give, 1500, dueIn: -1),
          line('Omar', DebtKind.give, 900),
          line('Sara', DebtKind.take, 8000, dueIn: 6),
          line('Sara', DebtKind.settle, 3000, dueIn: 6, paidBack: true),
        ],
        now: now,
      );
      final lots = book.dueLots(now);
      expect([for (final d in lots) (d.person.person.name, d.when, d.lot.remaining)], [
        ('Hina', DueWhen.overdue, 1500),
        ('Bilal', DueWhen.thisWeek, 3500),
        ('Sara', DueWhen.thisWeek, 5000),
        ('Ali', DueWhen.later, 5000),
      ]);
      final toGet = lots.where((d) => d.person.theyOwe).fold(0.0, (s, d) => s + d.lot.remaining);
      expect(toGet, book.toGet - 900, reason: "Omar's debt has no date");
    });
  });

  test('savings by month: every month from the first line, adding up to the total saved', () {
    final goal = SavingsGoal(id: 'g', accountId: 'a', name: 'Phone', target: 100000, color: 0xFF0369A1, createdAt: _made, updatedAt: _made);
    SavingsEntry line(double amount, DateTime at, {bool out = false, String who = 'me'}) => SavingsEntry(
      id: 's${_n++}',
      accountId: 'a',
      goalId: 'g',
      kind: out ? SavingsKind.withdraw : SavingsKind.add,
      amount: amount,
      occurredAt: at,
      createdBy: who,
      createdAt: _made,
      updatedAt: _made,
    );
    final book = SavingsBook.of(
      [goal],
      [
        line(10000, DateTime(2026, 11, 30, 23)),
        line(4000, DateTime(2027, 1, 1)),
        line(2500, DateTime(2027, 1, 20), out: true),
        line(6000, DateTime(2027, 3, 2), who: 'sara'),
      ],
      now: now,
    );
    final months = book.byMonth(now);
    expect([for (final m in months) (m.month, m.added, m.withdrawn, m.net)], [
      (DateTime(2026, 11), 10000, 0, 10000),
      (DateTime(2026, 12), 0, 0, 0),
      (DateTime(2027, 1), 4000, 2500, 1500),
      (DateTime(2027, 2), 0, 0, 0),
      (DateTime(2027, 3), 6000, 0, 6000),
    ]);
    expect(months.fold(0.0, (s, m) => s + m.net), book.saved);
    expect(months.last.net, book.addedThisMonth(now));
    expect(months[2].byWho, {'me': 1500});
    expect(months.last.byWho, {'sara': 6000});
    expect(SavingsBook.of([goal], const []).byMonth(now), isEmpty);
  });

  test('bills this month: the lines add up to overdue, due this month and paid this month', () {
    Bill bill(String id, double amount, DateTime starts, {BillEvery every = BillEvery.monthly}) => Bill(
      id: id,
      accountId: 'a',
      name: id,
      amount: amount,
      every: every,
      startsOn: starts,
      createdAt: _made,
      updatedAt: _made,
    );
    BillPayment pay(Bill b, DateTime period, {required DateTime at, double? amount}) => BillPayment(
      id: 'p${_n++}',
      accountId: 'a',
      billId: b.id,
      kind: BillPaymentKind.paid,
      period: period,
      amount: amount ?? b.amount,
      occurredAt: at,
      createdBy: 'me',
      createdAt: _made,
      updatedAt: _made,
    );
    final net = bill('net', 2500, DateTime(2027, 1, 5));
    final gas = bill('gas', 1500, DateTime(2027, 1, 25));
    final gym = bill('gym', 400, DateTime(2027, 1, 4), every: BillEvery.weekly);
    final book = BillsBook.of(
      [net, gas, gym],
      [
        pay(net, DateTime(2027, 1, 5), at: DateTime(2027, 1, 5)),
        pay(net, DateTime(2027, 2, 5), at: DateTime(2027, 3, 1), amount: 2600),
        pay(net, DateTime(2027, 3, 5), at: DateTime(2027, 3, 4)),
        pay(gas, DateTime(2027, 1, 25), at: DateTime(2027, 1, 25)),
        for (var d = DateTime(2027, 1, 4); d.isBefore(DateTime(2027, 3, 8)); d = dayAfter(d, 7))
          pay(gym, d, at: d),
      ],
      now: now,
    );
    double sum(BillLineKind kind) => book.monthLines.where((l) => l.kind == kind).fold(0, (s, l) => s + l.amount);
    expect(book.overdue, 1500 + 400, reason: 'gas for February and the gym on the 8th');
    expect(sum(BillLineKind.overdue), book.overdue);
    expect(sum(BillLineKind.due), book.dueThisMonth);
    expect(sum(BillLineKind.paid), book.paidThisMonth);
    expect(book.paidThisMonth, 2600 + 2500 + 400);
    final days = [for (final l in book.monthLines) l.day];
    expect(days, [...days]..sort());
  });

  test('group spending: all time is the total spent, and a period keeps only its expenses', () {
    final people = ['A', 'B', 'C'];
    final expenses = <GroupExpense>[], payers = <GroupPart>[], shares = <GroupPart>[];
    void spend(String what, double amount, String payer, DateTime at, {bool whole = true}) {
      final id = 'e${_n++}';
      expenses.add(
        GroupExpense(
          id: id,
          accountId: 'g',
          what: what,
          amount: amount,
          rev: 'r',
          occurredAt: at,
          createdBy: 'me',
          createdAt: _made,
          updatedAt: _made,
        ),
      );
      GroupPart part(String who, int cents) => GroupPart(
        id: 'p${_n++}',
        accountId: 'g',
        expenseId: id,
        rev: 'r',
        personId: who,
        amount: cents / 100,
        createdAt: _made,
        updatedAt: _made,
      );
      payers.add(part(payer, toCents(amount)));
      final split = splitExpense(GroupSplit.equal, amount, [for (final p in people) (personId: p, value: 1)]);
      for (final MapEntry(key: who, value: c) in split.parts.entries) {
        if (whole || who != 'C') shares.add(part(who, c));
      }
    }

    spend('Dinner', 100, 'A', DateTime(2027, 2, 10));
    spend('Fuel', 50, 'B', DateTime(2027, 3, 1));
    spend('Dinner', 30.01, 'C', DateTime(2027, 3, 31, 23));
    spend('Hotel', 900, 'A', DateTime(2027, 3, 20), whole: false);
    final book = GroupBook.of(
      members: [
        for (final p in people) GroupMember(accountId: 'g', personId: p, createdAt: _made, updatedAt: _made),
      ],
      people: [for (final p in people) Person(id: p, accountId: 'g', name: p, createdAt: _made, updatedAt: _made)],
      expenses: expenses,
      payers: payers,
      shares: shares,
    );
    final all = book.spending();
    expect(all.spent, book.spent, reason: 'the hotel is still arriving, so it is in neither');
    expect(all.count, 3);
    expect(all.share.values.fold(0, (a, b) => a + b), all.spent);
    expect(all.paid, {'A': 10000, 'B': 5000, 'C': 3001});
    expect([for (final t in all.titles) (t.what, t.cents, t.count)], [('Dinner', 13001, 2), ('Fuel', 5000, 1)]);
    final march = book.spending(from: DateTime(2027, 3), to: DateTime(2027, 4));
    expect((march.spent, march.count), (8001, 2));
  });

  test('committee: behind is what every member owes for rounds whose day has passed', () {
    final people = ['Ali', 'Sara', 'Bilal'];
    final shares = [
      for (final (i, p) in people.indexed)
        CommitteeShare(id: p, accountId: 'a', personId: p, position: i + 1, createdAt: _made, updatedAt: _made),
    ];
    CommitteePayment paid(String who, int round, double amount) => CommitteePayment(
      id: 'c${_n++}',
      accountId: 'a',
      shareId: who,
      round: round,
      amount: amount,
      occurredAt: now,
      createdBy: 'me',
      createdAt: _made,
      updatedAt: _made,
    );
    final book = CommitteeBook.of(
      committee: Committee(accountId: 'a', amount: 5000, startOn: DateTime(2027, 2, 1), createdAt: _made, updatedAt: _made),
      people: [for (final p in people) _person(p)],
      shares: shares,
      payments: [
        for (final p in people) paid(p, 1, 5000),
        paid('Ali', 2, 5000),
        paid('Sara', 2, 2000),
        paid('Ali', 3, 5000),
      ],
      now: now,
    );
    expect(book.behind, 3000 + 5000, reason: 'round 2 was on 1 March; round 3 on 1 April is not due');
    expect(book.behind, book.members.fold(0.0, (s, m) => s + book.lateBy(m)));
  });
}
