import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../data/models/models.dart';
import '../data/repositories/committee_repository.dart';
import '../data/repositories/ledger_repository.dart';
import 'committee.dart';
import 'ledger_controller.dart';

export 'committee.dart';

typedef NewMember = ({String name, String phone, String email, int shares, Person? person});

class CommitteeController extends ChangeNotifier {
  final LedgerController ledger;
  final CommitteeRepository repo;
  final String accountId;
  final math.Random _random;

  CommitteeController(this.ledger, {math.Random? random})
    : repo = CommitteeRepository(ledger.repo),
      accountId = ledger.current!.id,
      _random = random ?? math.Random.secure() {
    ledger.addListener(_onLedger);
  }

  bool loading = true;
  bool _writing = false;
  int _seen = -1;

  CommitteeBook book = CommitteeBook.empty;

  List<Person> people = const [];

  Map<String, String> names = const {};

  CommitteeDraw? live;
  Set<String>? _drawsSeen;

  bool get canEdit => ledger.current?.id == accountId && (ledger.current?.canEdit ?? false);

  String get me => ledger.repo.actor.id;

  String get title => ledger.current?.id == accountId ? ledger.current!.name : 'The committee';

  String nameOf(String userId) => userId == me ? 'You' : (names[userId] ?? 'Someone');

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
    final committees = await repo.committees(accountId: accountId);
    people = await ledger.repo.people(accountId: accountId);
    book = CommitteeBook.of(
      committee: committees.firstOrNull,
      people: people,
      shares: await repo.shares(accountId: accountId),
      draws: await repo.draws(accountId: accountId),
      payments: await repo.payments(accountId: accountId),
      payouts: await repo.payouts(accountId: accountId),
    );
    names = {
      for (final m in await ledger.repo.members(accountId))
        m.userId: m.displayName.isNotEmpty ? m.displayName : (m.email.isNotEmpty ? m.email : m.phone),
    };
    final ids = {for (final d in book.draws) d.id};
    final seen = _drawsSeen;
    if (seen != null) {
      final now = DateTime.now();
      final fresh = book.draws.where(
        (d) => !seen.contains(d.id) && d.createdBy != me && now.difference(d.drawnAt).inSeconds.abs() < 120,
      );
      if (fresh.isNotEmpty) live = fresh.last;
    }
    _drawsSeen = ids;
    notifyListeners();
  }

  /// After any write: the ledger tells sync and reminders, then this reloads.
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

  void clearLive() => live = null;

  Future<void> setUp(Committee committee, List<NewMember> members) => _write(() {
    final now = DateTime.now();
    final people = [for (final m in members) _personOf(m, now)];
    return repo.setUp(
      committee,
      add: [
        for (final p in people)
          if (p.isNew) p.person,
      ],
      change: [
        for (final p in people)
          if (p.changed) p.person,
      ],
      shares: [for (final (i, m) in members.indexed) (people[i].person.id, m.shares)],
      place: committee.orderBy == CommitteeOrder.hand,
    );
  });

  ({Person person, bool isNew, bool changed}) _personOf(NewMember m, DateTime now) {
    final name = m.name.trim(), phone = m.phone.trim(), email = m.email.trim().toLowerCase();
    final p = m.person;
    if (p == null) {
      final person = Person(
        id: LedgerRepository.newId(),
        accountId: accountId,
        name: name,
        phone: phone,
        email: email,
        createdAt: now,
        updatedAt: now,
      );
      return (person: person, isNew: true, changed: false);
    }
    final changed = p.name != name || p.phone != phone || p.email != email;
    return (person: changed ? p.copyWith(name: name, phone: phone, email: email) : p, isNew: false, changed: changed);
  }

  Future<void> _addMember(NewMember m, {required bool place}) async {
    final p = _personOf(m, DateTime.now());
    final person = p.isNew
        ? await ledger.repo.addPerson(
            accountId: accountId,
            name: p.person.name,
            phone: p.person.phone,
            email: p.person.email,
          )
        : p.person;
    if (p.changed) await ledger.repo.updatePerson(person);
    await repo.addShares(accountId, person.id, m.shares, place: place);
  }

  /// Turning to the order by hand puts every share not placed yet after the ones that are.
  Future<void> updateCommittee(Committee committee) => _write(() async {
    await repo.saveCommittee(committee);
    if (committee.orderBy != CommitteeOrder.hand) return;
    final free = [
      for (final r in book.rounds)
        if (r.taker == null) r.number,
    ];
    final waiting = [
      for (final s in book.shares)
        if (book.takes(s) == null) s,
    ];
    final placed = {
      for (final r in book.rounds)
        if (r.taker != null && r.taker!.position != r.number) r.taker!.id: r.number,
    };
    await repo.setPositions({
      ...placed,
      for (final (i, s) in waiting.indexed)
        if (i < free.length) s.id: free[i],
    });
  });

  Future<void> addMember(NewMember m) =>
      _write(() => _addMember(m, place: book.committee?.orderBy == CommitteeOrder.hand));

  /// Only before any money is collected.
  Future<void> setShares(CommitteeMember m, int count) => _write(() async {
    if (count > m.shares.length) {
      await repo.addShares(
        accountId,
        m.id,
        count - m.shares.length,
        place: book.committee?.orderBy == CommitteeOrder.hand,
      );
    }
    for (final s in m.shares.skip(count).toList().reversed) {
      await repo.removeShare(s, closeGap: _byHand);
    }
  });

  /// Only before any money is collected.
  Future<void> removeMember(CommitteeMember m) => _write(() async {
    for (final s in m.shares.reversed) {
      await repo.removeShare(s, closeGap: _byHand);
    }
    await ledger.repo.deletePerson(m.person);
  });

  Future<void> updatePerson(Person p) => _write(() => ledger.repo.updatePerson(p));

  bool get _byHand => book.committee?.orderBy == CommitteeOrder.hand;

  /// Rounds paid out and shares that took the pot never move.
  Future<void> setOrder(Map<int, CommitteeShare?> order) => _write(() async {
    final positions = <String, int?>{
      for (final s in book.shares)
        if (!book.tookPot(s)) s.id: null,
    };
    for (final MapEntry(key: round, value: s) in order.entries) {
      if (s != null &&
          positions.containsKey(s.id) &&
          round >= 1 &&
          round <= book.roundCount &&
          !book.round(round).paidOut) {
        positions[s.id] = round;
      }
    }
    await repo.setPositions(positions);
  });

  /// Saved before any spin is shown.
  Future<CommitteeDraw> draw(int round) {
    final pool = book.pool(round);
    if (pool.isEmpty) throw StateError('No share left to draw');
    final picked = pickShare(pool, _random);
    final before = book.round(round).taker;
    return _write(() => repo.draw(round: round, picked: picked, before: before, redraw: before != null));
  }

  Future<void> collect(CommitteeMember m, int round, double amount, DateTime at) =>
      _write(() => repo.pay(book.split(m, round, amount), round: round, at: at));

  Future<void> deletePayment(CommitteePayment p) => _write(() => repo.deletePayment(p));

  Future<void> payOut(int round, double amount, DateTime at) {
    final taker = book.round(round).taker;
    if (taker == null) throw StateError('Round $round has no one to take it');
    return _write(() => repo.payOut(round: round, share: taker, amount: amount, at: at));
  }

  Future<void> undoPayout(CommitteeRound r) => _write(() => repo.undoPayout(r.payout!));
}
