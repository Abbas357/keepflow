import 'models.dart';

enum SavingsKind {
  add('Add', 'Added'),
  withdraw('Withdraw', 'Withdrew');

  final String label;
  final String past;
  const SavingsKind(this.label, this.past);

  static SavingsKind parse(String v) => v == 'withdraw' ? withdraw : add;
}

enum RemindEvery {
  none(''),
  weekly('weekly'),
  monthly('monthly');

  final String code;
  const RemindEvery(this.code);

  /// A kind this version does not know reads as none.
  static RemindEvery parse(String? v) => values.where((r) => r.code == v).firstOrNull ?? none;
}

class SavingsGoal {
  final String id;
  final String accountId;
  final String name;
  final double target;

  final DateTime? targetOn;

  final String icon;
  final int color;
  final RemindEvery remind;

  final int remindDay;
  final int sortOrder;

  final DateTime? finishedAt;
  final DateTime createdAt;
  final DateTime updatedAt;

  const SavingsGoal({
    required this.id,
    required this.accountId,
    required this.name,
    required this.target,
    this.targetOn,
    this.icon = 'savings',
    required this.color,
    this.remind = RemindEvery.none,
    this.remindDay = 1,
    this.sortOrder = 0,
    this.finishedAt,
    required this.createdAt,
    required this.updatedAt,
  });

  bool get finished => finishedAt != null;

  SavingsGoal copyWith({
    String? name,
    double? target,
    DateTime? targetOn,
    bool clearTargetOn = false,
    String? icon,
    int? color,
    RemindEvery? remind,
    int? remindDay,
    int? sortOrder,
    DateTime? finishedAt,
    bool reopen = false,
  }) => SavingsGoal(
    id: id,
    accountId: accountId,
    name: name ?? this.name,
    target: target ?? this.target,
    targetOn: clearTargetOn ? null : (targetOn ?? this.targetOn),
    icon: icon ?? this.icon,
    color: color ?? this.color,
    remind: remind ?? this.remind,
    remindDay: remindDay ?? this.remindDay,
    sortOrder: sortOrder ?? this.sortOrder,
    finishedAt: reopen ? null : (finishedAt ?? this.finishedAt),
    createdAt: createdAt,
    updatedAt: DateTime.now(),
  );

  factory SavingsGoal.fromRow(Map<String, Object?> r) => SavingsGoal(
    id: r['id'] as String,
    accountId: r['account_id'] as String,
    name: r['name'] as String,
    target: (r['target'] as num).toDouble(),
    targetOn: parseDay(r['target_on'] as String?),
    icon: (r['icon'] as String?) ?? 'savings',
    color: (r['color'] as num).toInt(),
    remind: RemindEvery.parse(r['remind'] as String?),
    remindDay: (r['remind_day'] as num?)?.toInt() ?? 1,
    sortOrder: (r['sort_order'] as num?)?.toInt() ?? 0,
    finishedAt: r['finished_at'] == null ? null : fromIso(r['finished_at'] as String),
    createdAt: fromIso(r['created_at'] as String),
    updatedAt: fromIso(r['updated_at'] as String),
  );

  Map<String, Object?> toRow() => {
    'id': id,
    'account_id': accountId,
    'name': name.trim(),
    'target': target,
    'target_on': targetOn == null ? null : dayCode(targetOn!),
    'icon': icon,
    'color': color,
    'remind': remind.code,
    'remind_day': remindDay,
    'sort_order': sortOrder,
    'finished_at': finishedAt == null ? null : toIso(finishedAt!),
    'created_at': toIso(createdAt),
    'updated_at': toIso(updatedAt),
  };
}

class SavingsEntry {
  final String id;
  final String accountId;
  final String goalId;
  final SavingsKind kind;
  final double amount;
  final String note;
  final DateTime occurredAt;

  final String createdBy;
  final DateTime createdAt;
  final DateTime updatedAt;

  const SavingsEntry({
    required this.id,
    required this.accountId,
    required this.goalId,
    required this.kind,
    required this.amount,
    this.note = '',
    required this.occurredAt,
    required this.createdBy,
    required this.createdAt,
    required this.updatedAt,
  });

  bool get isAdd => kind == SavingsKind.add;

  double get signed => isAdd ? amount : -amount;

  SavingsEntry copyWith({double? amount, String? note, DateTime? occurredAt}) => SavingsEntry(
    id: id,
    accountId: accountId,
    goalId: goalId,
    kind: kind,
    amount: amount ?? this.amount,
    note: note ?? this.note,
    occurredAt: occurredAt ?? this.occurredAt,
    createdBy: createdBy,
    createdAt: createdAt,
    updatedAt: DateTime.now(),
  );

  factory SavingsEntry.fromRow(Map<String, Object?> r) => SavingsEntry(
    id: r['id'] as String,
    accountId: r['account_id'] as String,
    goalId: r['goal_id'] as String,
    kind: SavingsKind.parse(r['kind'] as String),
    amount: (r['amount'] as num).toDouble(),
    note: (r['note'] as String?) ?? '',
    occurredAt: fromIso(r['occurred_at'] as String),
    createdBy: r['created_by'] as String,
    createdAt: fromIso(r['created_at'] as String),
    updatedAt: fromIso(r['updated_at'] as String),
  );

  Map<String, Object?> toRow() => {
    'id': id,
    'account_id': accountId,
    'goal_id': goalId,
    'kind': kind.name,
    'amount': amount,
    'note': note.trim(),
    'occurred_at': toIso(occurredAt),
    'created_by': createdBy,
    'created_at': toIso(createdAt),
    'updated_at': toIso(updatedAt),
  };
}
