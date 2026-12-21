import 'models.dart';

class StaffSettings {
  final String accountId;

  /// [lastDay] is the last day of the month itself; 1 to 28 is that day of the month after.
  final int payDay;

  static const lastDay = 0;

  const StaffSettings({required this.accountId, this.payDay = lastDay});

  DateTime payDayOf(DateTime month) =>
      payDay == lastDay ? DateTime(month.year, month.month + 1, 0) : DateTime(month.year, month.month + 1, payDay);

  factory StaffSettings.fromRow(Map<String, Object?> r) =>
      StaffSettings(accountId: r['account_id'] as String, payDay: (r['pay_day'] as num?)?.toInt() ?? lastDay);
}

class StaffMember {
  final String id;
  final String accountId;
  final String personId;
  final String role;

  /// Kept as saved, so a word from a newer app is written back unchanged.
  final String per;

  final double salary;
  final DateTime joinedOn;

  /// Pay counts from this month when it is later than the month they joined; null counts from joining.
  final DateTime? payFrom;

  final DateTime? leftOn;
  final String note;
  final DateTime createdAt;
  final DateTime updatedAt;

  static const monthly = 'month';
  static const perDay = 'day';

  const StaffMember({
    required this.id,
    required this.accountId,
    required this.personId,
    this.role = '',
    this.per = monthly,
    required this.salary,
    required this.joinedOn,
    this.payFrom,
    this.leftOn,
    this.note = '',
    required this.createdAt,
    required this.updatedAt,
  });

  bool get daily => per == perDay;

  DateTime get firstPayMonth {
    final joined = DateTime(joinedOn.year, joinedOn.month);
    final from = payFrom;
    return from != null && from.isAfter(joined) ? DateTime(from.year, from.month) : joined;
  }

  DateTime get payStart {
    final first = firstPayMonth;
    return first.isAfter(joinedOn) ? first : joinedOn;
  }

  StaffMember copyWith({
    String? role,
    DateTime? joinedOn,
    DateTime? payFrom,
    bool fromJoining = false,
    DateTime? leftOn,
    bool stay = false,
    String? note,
  }) => StaffMember(
    id: id,
    accountId: accountId,
    personId: personId,
    role: role ?? this.role,
    per: per,
    salary: salary,
    joinedOn: joinedOn ?? this.joinedOn,
    payFrom: fromJoining ? null : (payFrom ?? this.payFrom),
    leftOn: stay ? null : (leftOn ?? this.leftOn),
    note: note ?? this.note,
    createdAt: createdAt,
    updatedAt: DateTime.now(),
  );

  factory StaffMember.fromRow(Map<String, Object?> r) => StaffMember(
    id: r['id'] as String,
    accountId: r['account_id'] as String,
    personId: r['person_id'] as String,
    role: (r['role'] as String?) ?? '',
    per: (r['per'] as String?) ?? monthly,
    salary: (r['salary'] as num?)?.toDouble() ?? 0,
    joinedOn: parseDay(r['joined_on'] as String?)!,
    payFrom: parseDay(r['pay_from'] as String?),
    leftOn: parseDay(r['left_on'] as String?),
    note: (r['note'] as String?) ?? '',
    createdAt: fromIso(r['created_at'] as String),
    updatedAt: fromIso(r['updated_at'] as String),
  );

  Map<String, Object?> toRow() => {
    'id': id,
    'account_id': accountId,
    'person_id': personId,
    'role': role.trim(),
    'per': per,
    'salary': salary,
    'joined_on': dayCode(joinedOn),
    'pay_from': payFrom == null ? null : dayCode(DateTime(payFrom!.year, payFrom!.month)),
    'left_on': leftOn == null ? null : dayCode(leftOn!),
    'note': note.trim(),
    'created_at': toIso(createdAt),
    'updated_at': toIso(updatedAt),
  };
}

class StaffChange {
  final String id;
  final String accountId;
  final String memberId;
  final double salary;
  final DateTime fromMonth;
  final DateTime createdAt;
  final DateTime updatedAt;

  const StaffChange({
    required this.id,
    required this.accountId,
    required this.memberId,
    required this.salary,
    required this.fromMonth,
    required this.createdAt,
    required this.updatedAt,
  });

  factory StaffChange.fromRow(Map<String, Object?> r) => StaffChange(
    id: r['id'] as String,
    accountId: r['account_id'] as String,
    memberId: r['member_id'] as String,
    salary: (r['salary'] as num).toDouble(),
    fromMonth: parseDay(r['from_month'] as String?)!,
    createdAt: fromIso(r['created_at'] as String),
    updatedAt: fromIso(r['updated_at'] as String),
  );

  Map<String, Object?> toRow() => {
    'id': id,
    'account_id': accountId,
    'member_id': memberId,
    'salary': salary,
    'from_month': dayCode(DateTime(fromMonth.year, fromMonth.month)),
    'created_at': toIso(createdAt),
    'updated_at': toIso(updatedAt),
  };
}

enum StaffKind {
  advance,
  deduction,
  bonus,

  absence,

  days;

  bool get takesOff => this == advance || this == deduction || this == absence;

  static StaffKind? fromCode(String code) => values.where((k) => k.name == code).firstOrNull;
}

class StaffAdjustment {
  final String id;
  final String accountId;
  final String memberId;

  /// Null when a newer app wrote a kind this version does not know; it then counts for nothing.
  final StaffKind? kind;
  final String kindCode;

  /// For an advance, the first month it is taken off.
  final DateTime month;

  final double amount;

  final double days;

  /// Null takes the whole advance off at once.
  final double? perMonth;
  final String reason;

  final DateTime occurredAt;

  final String? entryId;
  final String createdBy;
  final DateTime createdAt;
  final DateTime updatedAt;

  const StaffAdjustment({
    required this.id,
    required this.accountId,
    required this.memberId,
    required this.kind,
    required this.kindCode,
    required this.month,
    this.amount = 0,
    this.days = 0,
    this.perMonth,
    this.reason = '',
    required this.occurredAt,
    this.entryId,
    required this.createdBy,
    required this.createdAt,
    required this.updatedAt,
  });

  factory StaffAdjustment.fromRow(Map<String, Object?> r) {
    final code = r['kind'] as String;
    return StaffAdjustment(
      id: r['id'] as String,
      accountId: r['account_id'] as String,
      memberId: r['member_id'] as String,
      kind: StaffKind.fromCode(code),
      kindCode: code,
      month: parseDay(r['month'] as String?)!,
      amount: (r['amount'] as num?)?.toDouble() ?? 0,
      days: (r['days'] as num?)?.toDouble() ?? 0,
      perMonth: (r['per_month'] as num?)?.toDouble(),
      reason: (r['reason'] as String?) ?? '',
      occurredAt: fromIso(r['occurred_at'] as String),
      entryId: r['entry_id'] as String?,
      createdBy: r['created_by'] as String,
      createdAt: fromIso(r['created_at'] as String),
      updatedAt: fromIso(r['updated_at'] as String),
    );
  }

  Map<String, Object?> toRow() => {
    'id': id,
    'account_id': accountId,
    'member_id': memberId,
    'kind': kindCode,
    'month': dayCode(DateTime(month.year, month.month)),
    'amount': amount,
    'days': days,
    'per_month': perMonth,
    'reason': reason.trim(),
    'occurred_at': toIso(occurredAt),
    'entry_id': entryId,
    'created_by': createdBy,
    'created_at': toIso(createdAt),
    'updated_at': toIso(updatedAt),
  };
}

/// What is left of the month carries into the next.
class StaffPayment {
  final String id;
  final String accountId;
  final String memberId;

  final DateTime month;
  final double amount;
  final DateTime occurredAt;
  final String note;

  final String? entryId;
  final String createdBy;
  final DateTime createdAt;
  final DateTime updatedAt;

  const StaffPayment({
    required this.id,
    required this.accountId,
    required this.memberId,
    required this.month,
    required this.amount,
    required this.occurredAt,
    this.note = '',
    this.entryId,
    required this.createdBy,
    required this.createdAt,
    required this.updatedAt,
  });

  factory StaffPayment.fromRow(Map<String, Object?> r) => StaffPayment(
    id: r['id'] as String,
    accountId: r['account_id'] as String,
    memberId: r['member_id'] as String,
    month: parseDay(r['month'] as String?)!,
    amount: (r['amount'] as num).toDouble(),
    occurredAt: fromIso(r['occurred_at'] as String),
    note: (r['note'] as String?) ?? '',
    entryId: r['entry_id'] as String?,
    createdBy: r['created_by'] as String,
    createdAt: fromIso(r['created_at'] as String),
    updatedAt: fromIso(r['updated_at'] as String),
  );

  Map<String, Object?> toRow() => {
    'id': id,
    'account_id': accountId,
    'member_id': memberId,
    'month': dayCode(DateTime(month.year, month.month)),
    'amount': amount,
    'occurred_at': toIso(occurredAt),
    'note': note.trim(),
    'entry_id': entryId,
    'created_by': createdBy,
    'created_at': toIso(createdAt),
    'updated_at': toIso(updatedAt),
  };
}
