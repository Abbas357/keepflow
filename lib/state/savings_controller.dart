import 'dart:async';

import 'package:flutter/foundation.dart';

import '../data/models/models.dart';
import '../data/repositories/savings_repository.dart';
import '../services/goal_notices.dart';
import 'ledger_controller.dart';
import 'savings.dart';

export 'savings.dart';

class SavingsController extends ChangeNotifier {
  final LedgerController ledger;
  final SavingsRepository repo;
  final String accountId;

  SavingsController(this.ledger) : repo = SavingsRepository(ledger.repo), accountId = ledger.current!.id {
    ledger.addListener(_onLedger);
  }

  bool loading = true;
  bool _writing = false;
  int _seen = -1;

  SavingsBook book = SavingsBook.empty;

  Map<String, String> names = const {};

  bool get canEdit => ledger.current?.id == accountId && (ledger.current?.canEdit ?? false);

  bool get shared => ledger.current?.id == accountId && (ledger.current?.isShared ?? false);

  String get me => ledger.repo.actor.id;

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
    book = SavingsBook.of(await repo.goals(accountId: accountId), await repo.entries(accountId: accountId));
    names = {
      for (final m in await ledger.repo.members(accountId))
        m.userId: m.displayName.isNotEmpty ? m.displayName : (m.email.isNotEmpty ? m.email : m.phone),
    };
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

  GoalProgress? goal(String id) => book.goal(id);

  Future<SavingsGoal> addGoal(SavingsGoal goal) => _write(() => repo.addGoal(goal));

  Future<void> updateGoal(SavingsGoal goal) => _write(() => repo.updateGoal(goal));

  Future<void> deleteGoal(SavingsGoal goal) => _write(() => repo.deleteGoal(goal));

  Future<void> setFinished(SavingsGoal goal, bool finished) =>
      _write(() => repo.updateGoal(finished ? goal.copyWith(finishedAt: DateTime.now()) : goal.copyWith(reopen: true)));

  Future<int?> addEntry({
    required SavingsGoal goal,
    required SavingsKind kind,
    required double amount,
    required DateTime at,
    String note = '',
  }) async {
    final before = book.goal(goal.id)?.mark ?? 0;
    await _write(() => repo.addEntry(goal: goal, kind: kind, amount: amount, note: note, occurredAt: at));
    final after = book.goal(goal.id)?.mark ?? 0;
    final news = await GoalNotices.claim(ledger.settings, markKey(goal), before: before, after: after);
    return news ? after : null;
  }

  Future<void> updateEntry(SavingsEntry e) => _write(() => repo.updateEntry(e));

  Future<void> deleteEntry(SavingsEntry e) => _write(() => repo.deleteEntry(e));

  Future<List<String>> noteSuggestions() => repo.noteSuggestions(accountId);
}
