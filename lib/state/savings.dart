import 'dart:math' as math;

import '../core/utils/days.dart';
import '../core/utils/formatters.dart';
import '../data/models/models.dart';
import '../data/repositories/ledger_repository.dart';
import '../data/repositories/savings_repository.dart';
import '../services/reminders.dart';

export '../core/utils/days.dart';

/// Amounts closer than this are the same amount.
const _cent = 0.005;

/// Days in an average month, for paces worked out over days.
const _monthDays = 30.4375;

enum GoalStatus {
  onTrack('On track'),
  behind('Behind'),
  reached('Reached');

  final String label;
  const GoalStatus(this.label);
}

int monthsBetween(DateTime from, DateTime to) {
  final a = dayOf(from), b = dayOf(to);
  var m = (b.year - a.year) * 12 + b.month - a.month;
  if (m > 0 && addMonths(a, m).isAfter(b)) m--;
  return math.max(0, m);
}

/// One on [from] and one on the same day of each month after it, before [to]; any time under a month is 1.
int savingMonths(DateTime from, DateTime to) {
  final a = dayOf(from), b = dayOf(to);
  if (!a.isBefore(b)) return 0;
  final whole = monthsBetween(a, b);
  return addMonths(a, whole).isAtSameMomentAs(b) ? whole : whole + 1;
}

/// Rounded up to a whole amount, so saving it never falls short.
double wholeUp(double v) => (v - _cent).ceilToDouble();

class GoalProgress {
  final SavingsGoal goal;

  final List<SavingsEntry> entries;
  final double saved;

  final DateTime? reachedOn;

  final DateTime today;

  const GoalProgress._(this.goal, this.entries, this.saved, this.reachedOn, this.today);

  factory GoalProgress.of(SavingsGoal goal, List<SavingsEntry> entries, {DateTime? now}) {
    var saved = 0.0;
    DateTime? reachedOn;
    for (final e in entries) {
      saved += e.signed;
      if (saved < goal.target - _cent) {
        reachedOn = null;
      } else {
        reachedOn ??= dayOf(e.occurredAt);
      }
    }
    return GoalProgress._(goal, entries, saved, reachedOn, dayOf(now ?? DateTime.now()));
  }

  double get target => goal.target;
  double get fraction => saved / target;

  /// Never rounded up to a mark not yet reached.
  int get percent => math.max(0, (fraction * 100 + 1e-9).floor());

  bool get reached => saved >= target - _cent;
  double get left => reached ? 0 : target - saved;
  double get over => math.max(0, saved - target);

  int? get daysLeft => goal.targetOn == null ? null : daysBetween(today, goal.targetOn!);

  DateTime get start {
    final made = dayOf(goal.createdAt);
    final first = entries.isEmpty ? null : dayOf(entries.first.occurredAt);
    return first != null && first.isBefore(made) ? first : made;
  }

  int? get monthsLeft => goal.targetOn == null ? null : savingMonths(today, goal.targetOn!);

  /// Null with no day, once reached, or from the day itself.
  double? get perMonth {
    final n = monthsLeft;
    if (reached || n == null || n == 0) return null;
    return left / n;
  }

  double? get perMonthShown => perMonth == null ? null : wholeUp(perMonth!);

  double get averagePerMonth => saved / math.max(1.0, daysBetween(start, today) / _monthDays);

  /// Null once reached, when nothing is being saved, or more than 100 years away.
  DateTime? get eta {
    final avg = averagePerMonth;
    if (reached || avg < _cent) return null;
    final months = left / avg;
    return months > 1200 ? null : dayAfter(today, (months * _monthDays).ceil());
  }

  /// Money dated before the goal was made is a head start, not months already due.
  DateTime get paceFrom => dayOf(goal.createdAt);

  /// A month's share for each whole month since [paceFrom], so a monthly saver is never behind between one saving and the next.
  double? get pace {
    final due = goal.targetOn;
    if (due == null) return null;
    final total = savingMonths(paceFrom, due);
    if (total == 0) return target;
    return target * math.min(1, monthsBetween(paceFrom, today) / total);
  }

  double get shortOfPace {
    final p = pace;
    return p == null ? 0 : math.max(0, p - saved);
  }

  /// With no target day never behind; with one, behind once the day comes unreached or the saving falls short of [pace].
  GoalStatus get status {
    if (reached) return GoalStatus.reached;
    final days = daysLeft;
    if (days == null) return GoalStatus.onTrack;
    if (days <= 0 || shortOfPace >= _cent) return GoalStatus.behind;
    return GoalStatus.onTrack;
  }

  int get mark => reached ? 100 : const [75, 50, 25].firstWhere((m) => percent >= m, orElse: () => 0);

  Map<String, double> get byWho {
    final out = <String, double>{};
    for (final e in entries) {
      out[e.createdBy] = (out[e.createdBy] ?? 0) + e.signed;
    }
    return out;
  }

  List<(DateTime, double)> get balance {
    final out = <(DateTime, double)>[];
    var total = 0.0;
    for (final e in entries) {
      final day = dayOf(e.occurredAt);
      total += e.signed;
      if (out.isNotEmpty && out.last.$1 == day) {
        out[out.length - 1] = (day, total);
      } else {
        out.add((day, total));
      }
    }
    return out;
  }
}

class SavedMonth {
  final DateTime month;
  double added = 0;
  double withdrawn = 0;

  /// Added less withdrawn, by the user who wrote each line.
  final Map<String, double> byWho = {};

  SavedMonth(this.month);

  double get net => added - withdrawn;
}

class SavingsBook {
  final List<GoalProgress> goals;

  const SavingsBook(this.goals);

  static const empty = SavingsBook([]);

  Iterable<GoalProgress> get open => goals.where((g) => !g.goal.finished);
  Iterable<GoalProgress> get finished => goals.where((g) => g.goal.finished);

  double get saved => goals.fold(0, (s, g) => s + g.saved);

  double get left => open.fold(0, (s, g) => s + g.left);

  double addedThisMonth(DateTime now) {
    final from = DateTime(now.year, now.month);
    return goals.fold(
      0,
      (s, g) => s + g.entries.where((e) => !e.occurredAt.isBefore(from)).fold(0.0, (t, e) => t + e.signed),
    );
  }

  GoalProgress? goal(String id) => goals.where((g) => g.goal.id == id).firstOrNull;

  /// Every month from the first line to [now]'s, empty ones too; nothing before the first line.
  List<SavedMonth> byMonth(DateTime now) {
    final lines = [for (final g in goals) ...g.entries];
    if (lines.isEmpty) return const [];
    final first = lines.map((e) => e.occurredAt).reduce((a, b) => a.isBefore(b) ? a : b);
    final last = lines.map((e) => e.occurredAt).fold(now, (a, b) => a.isAfter(b) ? a : b);
    final months = [
      for (var m = DateTime(first.year, first.month); !m.isAfter(last); m = DateTime(m.year, m.month + 1)) SavedMonth(m),
    ];
    for (final e in lines) {
      final m = months[(e.occurredAt.year - first.year) * 12 + e.occurredAt.month - first.month];
      if (e.isAdd) {
        m.added += e.amount;
      } else {
        m.withdrawn += e.amount;
      }
      m.byWho[e.createdBy] = (m.byWho[e.createdBy] ?? 0) + e.signed;
    }
    return months;
  }

  static SavingsBook of(List<SavingsGoal> goals, List<SavingsEntry> entries, {DateTime? now}) {
    final byGoal = <(String, String), List<SavingsEntry>>{};
    for (final e in entries) {
      (byGoal[(e.accountId, e.goalId)] ??= []).add(e);
    }
    final all = [for (final g in goals) GoalProgress.of(g, byGoal[(g.accountId, g.id)] ?? const [], now: now)];
    final done = all.where((g) => g.goal.finished).toList()
      ..sort((a, b) => b.goal.finishedAt!.compareTo(a.goal.finishedAt!));
    return SavingsBook([...all.where((g) => !g.goal.finished), ...done]);
  }
}

String markText(GoalProgress g, int mark) {
  final name = g.goal.name;
  final of = '${Fmt.money(g.saved)} of ${Fmt.money(g.target)}';
  return switch (mark) {
    100 => 'You reached $name: ${Fmt.money(g.saved)} saved',
    50 => 'Halfway to $name: $of saved',
    _ => '$mark% of $name saved: $of',
  };
}

String remindLabel(RemindEvery every, int day) => switch (every) {
  RemindEvery.none => 'No reminder',
  RemindEvery.weekly => 'Every ${weekdayName(day)}',
  RemindEvery.monthly => 'Every month on the ${ordinal(day)}',
};

String weekdayName(int day) =>
    const ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'][(day - 1) % 7];

String ordinal(int n) {
  if (n % 100 >= 11 && n % 100 <= 13) return '${n}th';
  return '$n${switch (n % 10) {
    1 => 'st',
    2 => 'nd',
    3 => 'rd',
    _ => 'th',
  }}';
}

List<DateTime> remindDays(SavingsGoal goal, DateTime from, {int count = 4}) {
  final today = dayOf(from);
  switch (goal.remind) {
    case RemindEvery.none:
      return const [];
    case RemindEvery.weekly:
      final first = dayAfter(today, (goal.remindDay - today.weekday) % 7);
      return [for (var i = 0; i < count; i++) dayAfter(first, 7 * i)];
    case RemindEvery.monthly:
      DateTime inMonth(int m) {
        final month = DateTime(today.year, today.month + m);
        final last = DateTime(month.year, month.month + 1, 0).day;
        return DateTime(month.year, month.month, math.min(goal.remindDay, last));
      }
      final skip = inMonth(0).isBefore(today) ? 1 : 0;
      return [for (var i = 0; i < count; i++) inMonth(i + skip)];
  }
}

String saveReminderText(GoalProgress g) {
  final pace = g.perMonthShown;
  final plan = pace == null ? '' : ', ${Fmt.money(pace)} a month reaches it by ${Fmt.dayShort(g.goal.targetOn!)}';
  return 'Time to save for ${g.goal.name}: ${Fmt.money(g.left)} to go$plan.';
}

Future<List<DueItem>> savingsDue(LedgerRepository repo) async {
  final accounts = {
    for (final a in await repo.accounts())
      if (a.type == AccountType.savings && a.canEdit) a.id: a.name,
  };
  if (accounts.isEmpty) return const [];
  final savings = SavingsRepository(repo);
  final goals = [
    for (final g in await savings.goals())
      if (accounts.containsKey(g.accountId) && !g.finished && g.remind != RemindEvery.none) g,
  ];
  if (goals.isEmpty) return const [];
  final book = SavingsBook.of(goals, await savings.entries());
  final now = DateTime.now();
  return [
    for (final g in book.goals)
      if (!g.reached)
        for (final day in remindDays(g.goal, now, count: g.goal.remind == RemindEvery.weekly ? 8 : 3))
          DueItem(
            key: 'savings:${g.goal.id}:${dayCode(day)}',
            due: day,
            title: accounts[g.goal.accountId]!,
            say: (_) => saveReminderText(g),
            nudge: true,
          ),
  ];
}

/// A new target starts the milestones again.
String markKey(SavingsGoal g) => '${g.id}@${g.target.toStringAsFixed(2)}';

/// A goal seen for the first time is only noted, so old milestones are never told; a finished goal is told nothing.
(Map<String, int>, List<(GoalProgress, int)>) newMarks(SavingsBook book, Map<String, int> told) {
  final keep = <String, int>{};
  final news = <(GoalProgress, int)>[];
  for (final g in book.goals) {
    final key = markKey(g.goal);
    final before = told[key];
    keep[key] = math.max(g.mark, before ?? 0);
    if (before != null && g.mark > before && !g.goal.finished) news.add((g, g.mark));
  }
  return (keep, news);
}
