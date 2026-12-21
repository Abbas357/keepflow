import 'package:keepflow/data/models/models.dart';
import 'package:keepflow/state/fees.dart';
import 'package:keepflow/state/rent.dart';
import 'package:keepflow/state/shop.dart';
import 'package:keepflow/state/staff.dart';
import 'package:flutter_test/flutter_test.dart';

final _made = DateTime(2027, 1, 1);
var _n = 0;

void main() {
  final now = DateTime(2027, 4, 15);

  test('rent: each month owes its rent, counts money by the day it came, and keeps what is still owed', () {
    final unit = RentUnit(id: 'u1', accountId: 'a', name: 'Shop 1', createdAt: _made, updatedAt: _made);
    final lease = Tenancy(
      id: 't1',
      accountId: 'a',
      unitId: 'u1',
      personId: 'p1',
      rent: 20000,
      dueDay: 5,
      startOn: DateTime(2027, 1, 1),
      createdAt: _made,
      updatedAt: _made,
    );
    RentPayment pay(double amount, DateTime at) => RentPayment(
      id: 'r${_n++}',
      accountId: 'a',
      tenancyId: 't1',
      amount: amount,
      occurredAt: at,
      createdBy: 'me',
      createdAt: at,
      updatedAt: at,
    );
    final book = RentBook.of(
      units: [unit],
      tenancies: [lease],
      people: const [],
      changes: const [],
      // January in full, February in part, all paid in February.
      payments: [pay(20000, DateTime(2027, 2, 3)), pay(15000, DateTime(2027, 2, 20))],
      costs: const [],
      now: now,
    );
    final jan = book.monthTotals(DateTime(2027, 1, 9));
    expect((jan.expected, jan.collected, jan.outstanding), (20000.0, 0.0, 0.0));
    final feb = book.monthTotals(DateTime(2027, 2));
    expect((feb.expected, feb.collected, feb.outstanding), (20000.0, 35000.0, 5000.0));
    final apr = book.monthTotals(now);
    expect((apr.expected, apr.collected, apr.outstanding), (book.expected, book.collected, book.outstanding));
    expect(apr.outstanding, 20000);
    expect(book.arrears, 5000 + 20000);
  });

  test('fees: a month of the totals, and the day a member has owed since', () {
    final group = FeeGroup(id: 'g', accountId: 'a', name: 'Class 5', fee: 3000, dueDay: 10, createdAt: _made, updatedAt: _made);
    FeeMember member(String id) => FeeMember(
      id: id,
      accountId: 'a',
      personId: 'p$id',
      groupId: 'g',
      joinedOn: DateTime(2027, 2, 1),
      createdAt: _made,
      updatedAt: _made,
    );
    FeePayment pay(String who, double amount, DateTime at, {String? charge}) => FeePayment(
      id: 'f${_n++}',
      accountId: 'a',
      memberId: who,
      chargeId: charge,
      receiptId: 'x${_n++}',
      amount: amount,
      occurredAt: at,
      createdBy: 'me',
      createdAt: at,
      updatedAt: at,
    );
    final kit = FeeCharge(
      id: 'kit',
      accountId: 'a',
      memberId: 'b',
      what: 'Kit',
      amount: 1500,
      dueOn: DateTime(2027, 1, 20),
      createdBy: 'me',
      createdAt: _made,
      updatedAt: _made,
    );
    final book = FeeBook.of(
      groups: [group],
      members: [member('a'), member('b')],
      people: const [],
      changes: const [],
      charges: [kit],
      payments: [pay('a', 6000, DateTime(2027, 3, 2)), pay('b', 3000, DateTime(2027, 2, 12))],
      now: now,
    );
    final feb = book.totals(null, DateTime(2027, 2));
    expect((feb.expected, feb.collected, feb.outstanding), (6000.0, 3000.0, 0.0));
    final jan = book.totals(null, DateTime(2027, 1));
    expect((jan.expected, jan.collected, jan.outstanding), (1500.0, 0.0, 1500.0));
    final apr = book.totals(null, now), today = book.totals();
    expect((apr.expected, apr.collected, apr.outstanding, apr.arrears), (today.expected, today.collected, today.outstanding, today.arrears));
    expect(today.arrears, 3000 + 1500);
    expect(book.member('a')!.owingSince, DateTime(2027, 4, 10));
    expect(book.member('b')!.owingSince, DateTime(2027, 1, 20));
  });

  test('shop: sales split by day add up to the whole, and an item with no cost is counted apart', () {
    ShopSale sale(DateTime at, double price, double cost, {double discount = 0}) {
      final id = 's${_n++}';
      return ShopSale(
        id: id,
        accountId: 'a',
        number: _n,
        subtotal: price * 2,
        discount: discount,
        total: price * 2 - discount,
        paid: price * 2 - discount,
        occurredAt: at,
        createdBy: 'me',
        lines: [SaleLine(id: '$id-1', saleId: id, name: 'Rice', quantity: 2, price: price, cost: cost)],
      );
    }

    final sales = [
      sale(DateTime(2027, 4, 1, 9), 100, 60),
      sale(DateTime(2027, 4, 1, 18), 50, 0, discount: 10),
      sale(DateTime(2027, 4, 3, 11), 200, 150),
    ];
    final days = statsBy(sales);
    expect(days.keys, [DateTime(2027, 4, 1), DateTime(2027, 4, 3)]);
    expect(days[DateTime(2027, 4, 1)]!.sales, 290);
    expect(days[DateTime(2027, 4, 1)]!.profit, 80 + 90);
    expect(days[DateTime(2027, 4, 1)]!.uncosted, closeTo(90, 0.001));
    expect(days[DateTime(2027, 4, 3)]!.uncosted, 0);
    final all = ShopStats.of(sales);
    expect(days.values.fold(0.0, (s, d) => s + d.sales), all.sales);
    expect(days.values.fold(0.0, (s, d) => s + d.profit), all.profit);
    expect(statsBy(sales, months: true).values.single.sales, all.sales);
  });

  test('fees by group: a member who moved counts in the group they were in that month', () {
    FeeGroup group(String id, double fee) =>
        FeeGroup(id: id, accountId: 'a', name: id, fee: fee, dueDay: 10, createdAt: _made, updatedAt: _made);
    final mover = FeeMember(
      id: 'm',
      accountId: 'a',
      personId: 'pm',
      groupId: 'small',
      joinedOn: DateTime(2027, 1, 1),
      createdAt: _made,
      updatedAt: _made,
    );
    final move = FeeChange(id: 'c', accountId: 'a', memberId: 'm', groupId: 'big', fromMonth: DateTime(2027, 3), createdAt: _made, updatedAt: _made);
    final paid = FeePayment(
      id: 'p',
      accountId: 'a',
      memberId: 'm',
      receiptId: 'p',
      amount: 1000,
      occurredAt: DateTime(2027, 2, 5),
      createdBy: 'me',
      createdAt: _made,
      updatedAt: _made,
    );
    final book = FeeBook.of(
      groups: [group('small', 1000), group('big', 2000)],
      members: [mover],
      people: const [],
      changes: [move],
      charges: const [],
      payments: [paid],
      now: now,
    );
    final feb = DateTime(2027, 2);
    final small = FeeTotals.of(book.inGroupAt('small', feb), book.today, month: feb);
    expect((small.expected, small.collected), (1000.0, 1000.0));
    expect(book.inGroupAt('big', feb), isEmpty);
    expect(book.inGroupAt('big', now).single.id, 'm');
    expect(FeeTotals.of(book.inGroupAt('big', now), book.today).expected, 2000);
  });

  test('staff advances: an advance dated later is not given yet, so nothing of it is paid back', () {
    StaffAdjustment advance(double amount, DateTime at, {double? perMonth}) => StaffAdjustment(
      id: 'x${_n++}',
      accountId: 'a',
      memberId: 'm',
      kind: StaffKind.advance,
      kindCode: StaffKind.advance.name,
      month: DateTime(at.year, at.month),
      amount: amount,
      perMonth: perMonth,
      occurredAt: at,
      createdBy: 'me',
      createdAt: _made,
      updatedAt: _made,
    );
    final s = StaffState.of(
      StaffMember(
        id: 'm',
        accountId: 'a',
        personId: 'p',
        role: 'Baker',
        per: StaffMember.monthly,
        salary: 30000,
        joinedOn: DateTime(2027, 1, 1),
        createdAt: _made,
        updatedAt: _made,
      ),
      null,
      adjustments: [advance(6000, DateTime(2027, 3, 3), perMonth: 2000), advance(5000, DateTime(2027, 5, 2))],
      now: now,
    );
    expect(s.advancesGivenIn(now), 6000);
    expect(s.advanceOutIn(now), 2000);
    expect(s.advancesGivenIn(DateTime(2027, 5)), 11000);
  });
}
