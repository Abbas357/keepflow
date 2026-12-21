import '../core/utils/days.dart';
import '../core/utils/formatters.dart';
import '../data/models/models.dart';
import '../data/repositories/ledger_repository.dart';
import '../services/reminders.dart';

export '../core/utils/days.dart';

/// Amounts closer than this are the same amount.
const _cent = 0.005;

enum DebtStatus {
  overdue,
  dueToday,

  /// Due within the next three days.
  dueSoon,

  open,
  settled,
}

class DebtLot {
  final DebtEntry entry;

  final double remaining;

  const DebtLot(this.entry, this.remaining);

  DateTime? get dueOn => entry.dueOn;
}

class PersonDebt {
  final Person person;

  final List<DebtEntry> entries;

  /// Above zero they owe me; below zero I owe them.
  final double balance;

  final List<DebtLot> open;

  const PersonDebt({required this.person, required this.entries, required this.balance, required this.open});

  bool get isSettled => balance.abs() < _cent;
  bool get theyOwe => balance >= _cent;
  bool get iOwe => balance <= -_cent;

  DateTime? get nextDue {
    DateTime? first;
    for (final lot in open) {
      final due = lot.dueOn;
      if (due != null && (first == null || due.isBefore(first))) first = due;
    }
    return first;
  }

  int? daysLeft(DateTime now) {
    final due = nextDue;
    return due == null ? null : daysBetween(now, due);
  }

  DebtStatus status(DateTime now) {
    if (isSettled) return DebtStatus.settled;
    final left = daysLeft(now);
    if (left == null) return DebtStatus.open;
    if (left < 0) return DebtStatus.overdue;
    if (left == 0) return DebtStatus.dueToday;
    return left <= 3 ? DebtStatus.dueSoon : DebtStatus.open;
  }

  String dueLabel(DateTime now) {
    if (isSettled) return 'Settled';
    final left = daysLeft(now);
    if (left == null) return 'No due date';
    return dueIn(left);
  }

  DebtLot? lotOf(String entryId) => open.where((l) => l.entry.id == entryId).firstOrNull;

  double get given => _sum(DebtKind.give);
  double get taken => _sum(DebtKind.take);

  /// Paid back either way.
  double get settled => _sum(DebtKind.settle);

  double _sum(DebtKind kind) => entries.fold(0, (s, e) => e.kind == kind ? s + e.amount : s);

  /// Given and taken net off, and what came back pays off the oldest debt first, so each debt keeps its own due date.
  static PersonDebt of(Person person, List<DebtEntry> entries) {
    var gave = 0.0, got = 0.0;
    for (final e in entries) {
      if (e.isIn) {
        got += e.amount;
      } else {
        gave += e.amount;
      }
    }
    final balance = gave - got;
    final open = <DebtLot>[];
    if (balance.abs() >= _cent) {
      final theyOwe = balance > 0;
      var paid = theyOwe ? got : gave;
      for (final e in entries.where((e) => e.isIn != theyOwe)) {
        if (paid >= e.amount - _cent) {
          paid -= e.amount;
          continue;
        }
        open.add(DebtLot(e, e.amount - (paid > 0 ? paid : 0)));
        paid = 0;
      }
    }
    return PersonDebt(person: person, entries: entries, balance: balance, open: open);
  }
}

String dueIn(int days) {
  if (days < 0) return 'Overdue by ${-days} ${days == -1 ? 'day' : 'days'}';
  if (days == 0) return 'Due today';
  if (days == 1) return 'Due tomorrow';
  return 'Due in $days days';
}

enum DueWhen {
  overdue('Overdue'),

  /// Today and the six days after it.
  thisWeek('Due this week'),
  later('Due later');

  final String label;
  const DueWhen(this.label);
}

typedef DueLot = ({PersonDebt person, DebtLot lot, DueWhen when});

class DebtBook {
  final List<PersonDebt> people;

  const DebtBook(this.people);

  static const empty = DebtBook([]);

  double get toGet => people.fold(0, (s, p) => p.theyOwe ? s + p.balance : s);

  double get toGive => people.fold(0, (s, p) => p.iOwe ? s - p.balance : s);

  double get net => toGet - toGive;

  PersonDebt? person(String personId) => people.where((p) => p.person.id == personId).firstOrNull;

  /// Every open debt with a due date, earliest first; one without a date is in no group.
  List<DueLot> dueLots(DateTime now) {
    final lots = <DueLot>[
      for (final p in people)
        for (final lot in p.open)
          if (lot.dueOn != null)
            (
              person: p,
              lot: lot,
              when: switch (daysBetween(now, lot.dueOn!)) {
                < 0 => DueWhen.overdue,
                < 7 => DueWhen.thisWeek,
                _ => DueWhen.later,
              },
            ),
    ];
    return lots..sort((a, b) {
      final c = a.lot.dueOn!.compareTo(b.lot.dueOn!);
      return c != 0 ? c : a.person.person.name.toLowerCase().compareTo(b.person.person.name.toLowerCase());
    });
  }

  static DebtBook of(List<Person> people, List<DebtEntry> entries, {DateTime? now}) {
    final today = now ?? DateTime.now();
    final byPerson = <String, List<DebtEntry>>{};
    for (final e in entries) {
      (byPerson[e.personId] ??= []).add(e);
    }
    final list = [for (final p in people) PersonDebt.of(p, byPerson[p.id] ?? const [])];
    list.sort((a, b) {
      final r = a.status(today).index.compareTo(b.status(today).index);
      if (r != 0) return r;
      final da = a.nextDue, db = b.nextDue;
      if (da != null && db != null && da != db) return da.compareTo(db);
      if ((da == null) != (db == null)) return da == null ? 1 : -1;
      if (a.isSettled && b.isSettled) {
        final la = a.entries.lastOrNull?.occurredAt, lb = b.entries.lastOrNull?.occurredAt;
        if (la != null && lb != null && la != lb) return lb.compareTo(la);
      }
      return a.person.name.toLowerCase().compareTo(b.person.name.toLowerCase());
    });
    return DebtBook(list);
  }
}

String debtReminderText({
  required String person,
  required String amount,
  required bool theyOwe,
  required int days,
}) {
  if (theyOwe) {
    if (days > 1) return 'Collect $amount from $person in $days days';
    if (days == 1) return 'Collect $amount from $person tomorrow';
    if (days == 0) return 'Due today: collect $amount from $person';
    return '${dueIn(days)}: $person owes you $amount';
  }
  if (days > 1) return 'Return $amount to $person in $days days';
  if (days == 1) return 'Return $amount to $person tomorrow';
  if (days == 0) return 'Due today: return $amount to $person';
  return '${dueIn(days)}: you owe $person $amount';
}

Future<List<DueItem>> debtsDue(LedgerRepository repo) async {
  final accounts = {
    for (final a in await repo.accounts())
      if (a.type == AccountType.debt && a.canEdit) a.id: a.name,
  };
  if (accounts.isEmpty) return const [];
  final people = [for (final p in await repo.people()) if (accounts.containsKey(p.accountId)) p];
  final book = DebtBook.of(people, await repo.debtEntries());
  return [
    for (final p in book.people)
      for (final lot in p.open)
        if (lot.dueOn != null)
          DueItem(
            key: 'debt:${lot.entry.id}',
            due: lot.dueOn!,
            title: accounts[p.person.accountId]!,
            say: (days) => debtReminderText(
              person: p.person.name,
              amount: Fmt.money(lot.remaining),
              theyOwe: p.theyOwe,
              days: days,
            ),
          ),
  ];
}
