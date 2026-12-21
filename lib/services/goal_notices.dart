import 'dart:async';

import 'package:flutter/foundation.dart';

import '../data/models/models.dart';
import '../data/repositories/savings_repository.dart';
import '../state/ledger_controller.dart';
import '../state/savings.dart';
import '../state/settings_controller.dart';
import 'notifier.dart';

/// Once each, whoever added the money. Money added on this device is told on screen and [claim]ed first, so it is not told twice.
class GoalNotices {
  final LedgerController ledger;
  final SettingsController settings;

  GoalNotices(this.ledger, this.settings);

  int _seen = -1;
  Timer? _soon;

  void start() {
    ledger.addListener(_onChange);
    _onChange();
  }

  void dispose() {
    ledger.removeListener(_onChange);
    _soon?.cancel();
  }

  void _onChange() {
    if (ledger.loading || _seen == ledger.revision) return;
    _seen = ledger.revision;
    _soon?.cancel();
    _soon = Timer(const Duration(seconds: 2), check);
  }

  Future<void> check() async {
    try {
      final accounts = {
        for (final a in await ledger.repo.accounts())
          if (a.type == AccountType.savings) a.id: a.name,
      };
      final repo = SavingsRepository(ledger.repo);
      final goals = [
        for (final g in await repo.goals())
          if (accounts.containsKey(g.accountId)) g,
      ];
      final (marks, news) = newMarks(SavingsBook.of(goals, await repo.entries()), settings.goalMarks);
      await settings.setGoalMarks(marks);
      if (!settings.remindMe) return;
      for (final (g, mark) in news) {
        await Notifier.show(accounts[g.goal.accountId]!, markText(g, mark), reminder: true);
      }
    } catch (e) {
      debugPrint('Cash Flow: could not check savings goals: $e');
    }
  }

  static Future<bool> claim(SettingsController settings, String key, {required int before, required int after}) async {
    final marks = settings.goalMarks;
    if (after <= before || after <= (marks[key] ?? before)) return false;
    await settings.setGoalMarks({...marks, key: after});
    return true;
  }
}
