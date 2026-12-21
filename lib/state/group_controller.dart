import 'dart:async';

import 'package:flutter/foundation.dart';

import '../data/models/models.dart';
import '../data/repositories/group_repository.dart';
import '../data/repositories/ledger_repository.dart';
import 'group.dart';
import 'ledger_controller.dart';

export 'group.dart';

typedef NewGroupPerson = ({String name, String phone, String email, Person? person});

class ExpenseDraft {
  final String what;
  final double amount;
  final DateTime at;
  final GroupSplit split;
  final List<SplitInput> payers;
  final List<SplitInput> inputs;
  final String note;
  final String? photo;

  const ExpenseDraft({
    required this.what,
    required this.amount,
    required this.at,
    required this.split,
    required this.payers,
    required this.inputs,
    this.note = '',
    this.photo,
  });

  SplitResult get paid => exactParts(
    toCents(amount),
    payers,
    short: 'not paid by anyone yet',
    over: 'paid more than the amount',
  );

  SplitResult get parts => splitExpense(split, amount, inputs);
}

class GroupController extends ChangeNotifier {
  final LedgerController ledger;
  final GroupRepository repo;
  final String accountId;

  GroupController(this.ledger) : repo = GroupRepository(ledger.repo), accountId = ledger.current!.id {
    ledger.addListener(_onLedger);
  }

  bool loading = true;
  bool _writing = false;
  int _seen = -1;

  GroupBook book = GroupBook.empty;

  bool get canEdit => ledger.current?.id == accountId && (ledger.current?.canEdit ?? false);

  String get me => ledger.repo.actor.id;

  String get title => ledger.current?.id == accountId ? ledger.current!.name : 'The group';

  String get myName => ledger.settings.name.trim().isEmpty ? 'Me' : ledger.settings.name.trim();

  @override
  void dispose() {
    ledger.removeListener(_onLedger);
    super.dispose();
  }

  void _onLedger() {
    if (_writing || loading || ledger.revision == _seen || ledger.current?.id != accountId) return;
    unawaited(_reload());
  }

  Future<void> load() async {
    await _reload();
    loading = false;
    notifyListeners();
  }

  Future<void> _reload() async {
    _seen = ledger.revision;
    book = GroupBook.of(
      members: await repo.members(accountId: accountId),
      people: await ledger.repo.people(accountId: accountId),
      expenses: await repo.expenses(accountId: accountId),
      payers: await repo.payers(accountId: accountId),
      shares: await repo.shares(accountId: accountId),
      settlements: await repo.settlements(accountId: accountId),
      me: me,
    );
    notifyListeners();
  }

  /// After any write: the ledger tells sync, then this reloads.
  Future<T> _write<T>(Future<T> Function() work) async {
    _writing = true;
    try {
      final result = await work();
      await ledger.changed();
      await _reload();
      return result;
    } finally {
      _writing = false;
    }
  }

  ({Person person, bool isNew, String? userId}) _personOf(NewGroupPerson p, {String? userId}) {
    final name = p.name.trim(), phone = p.phone.trim(), email = p.email.trim().toLowerCase();
    final now = DateTime.now();
    final old = p.person;
    if (old != null) return (person: old, isNew: false, userId: userId);
    return (
      person: Person(
        id: LedgerRepository.newId(),
        accountId: accountId,
        name: name,
        phone: phone,
        email: email,
        createdAt: now,
        updatedAt: now,
      ),
      isNew: true,
      userId: userId,
    );
  }

  Future<void> setUp(List<NewGroupPerson> others) => _write(
    () => repo.addPeople(accountId, [
      _personOf((name: myName, phone: '', email: '', person: null), userId: me),
      for (final p in others) _personOf(p),
    ]),
  );

  Future<void> addPeople(List<NewGroupPerson> people) =>
      _write(() => repo.addPeople(accountId, [for (final p in people) _personOf(p)]));

  Future<void> addMe() => _write(
    () => repo.addPeople(accountId, [_personOf((name: myName, phone: '', email: '', person: null), userId: me)]),
  );

  Future<void> linkMe(GroupPerson p) => _write(() => repo.link(accountId, p.id, me));

  Future<void> updatePerson(Person p) => _write(() => ledger.repo.updatePerson(p));

  Future<void> setLeft(GroupPerson p, bool left) =>
      _write(() => repo.setLeft(p.member!, left ? dayOf(DateTime.now()) : null));

  /// Only for someone with no expenses or payments; others can only leave.
  Future<void> remove(GroupPerson p) {
    if (book.busy(p.id)) throw StateError('${p.name} has expenses');
    return _write(() => repo.remove(p.member!));
  }

  /// Throws when its payers or parts do not add up, which the form shows before it lets anyone save.
  Future<GroupExpense> saveExpense(ExpenseDraft d, {GroupExpense? old}) {
    final paid = d.paid, parts = d.parts;
    if (!paid.ok || !parts.ok) throw StateError(paid.error ?? parts.error!);
    final now = DateTime.now();
    final e = GroupExpense(
      id: old?.id ?? '',
      accountId: accountId,
      what: d.what,
      amount: fromCents(toCents(d.amount)),
      split: d.split,
      rev: old?.rev ?? '',
      note: d.note,
      photo: d.photo,
      occurredAt: d.at,
      createdBy: old?.createdBy ?? me,
      createdAt: old?.createdAt ?? now,
      updatedAt: now,
    );
    return _write(
      () => repo.saveExpense(
        e,
        payers: paid.parts,
        shares: [
          for (final MapEntry(key: id, value: cents) in parts.parts.entries)
            (personId: id, cents: cents, weight: parts.weights[id]),
        ],
      ),
    );
  }

  Future<void> deleteExpense(GroupExpense e) => _write(() => repo.deleteExpense(e));

  Future<GroupSettlement> settle({
    required String from,
    required String to,
    required double amount,
    required DateTime at,
    String note = '',
    GroupSettlement? old,
  }) {
    if (from == to) throw ArgumentError('Someone cannot pay themselves');
    final now = DateTime.now();
    return _write(
      () => repo.settle(
        GroupSettlement(
          id: old?.id ?? '',
          accountId: accountId,
          fromId: from,
          toId: to,
          amount: fromCents(toCents(amount)),
          note: note,
          occurredAt: at,
          createdBy: old?.createdBy ?? me,
          createdAt: old?.createdAt ?? now,
          updatedAt: now,
        ),
      ),
    );
  }

  Future<void> deleteSettlement(GroupSettlement s) => _write(() => repo.deleteSettlement(s));
}
