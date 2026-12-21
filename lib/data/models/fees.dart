import 'models.dart';

class FeeGroup {
  final String id;
  final String accountId;
  final String name;

  final double fee;

  /// 31 is the last day of a shorter month, and [joiningDay] the day each member joined.
  final int dueDay;
  final int sortOrder;
  final DateTime createdAt;
  final DateTime updatedAt;

  static const joiningDay = 0;

  const FeeGroup({
    required this.id,
    required this.accountId,
    required this.name,
    required this.fee,
    this.dueDay = 10,
    this.sortOrder = 0,
    required this.createdAt,
    required this.updatedAt,
  });

  FeeGroup copyWith({String? name, double? fee, int? dueDay}) => FeeGroup(
    id: id,
    accountId: accountId,
    name: name ?? this.name,
    fee: fee ?? this.fee,
    dueDay: dueDay ?? this.dueDay,
    sortOrder: sortOrder,
    createdAt: createdAt,
    updatedAt: DateTime.now(),
  );

  factory FeeGroup.fromRow(Map<String, Object?> r) => FeeGroup(
    id: r['id'] as String,
    accountId: r['account_id'] as String,
    name: r['name'] as String,
    fee: (r['fee'] as num?)?.toDouble() ?? 0,
    dueDay: (r['due_day'] as num?)?.toInt() ?? 10,
    sortOrder: (r['sort_order'] as num?)?.toInt() ?? 0,
    createdAt: fromIso(r['created_at'] as String),
    updatedAt: fromIso(r['updated_at'] as String),
  );

  Map<String, Object?> toRow() => {
    'id': id,
    'account_id': accountId,
    'name': name.trim(),
    'fee': fee,
    'due_day': dueDay,
    'sort_order': sortOrder,
    'created_at': toIso(createdAt),
    'updated_at': toIso(updatedAt),
  };
}

/// They owe the whole of the month they leave in and nothing after.
class FeeMember {
  final String id;
  final String accountId;
  final String personId;

  final String groupId;

  final double? fee;
  final DateTime joinedOn;
  final DateTime? leftOn;
  final String note;
  final DateTime createdAt;
  final DateTime updatedAt;

  const FeeMember({
    required this.id,
    required this.accountId,
    required this.personId,
    required this.groupId,
    this.fee,
    required this.joinedOn,
    this.leftOn,
    this.note = '',
    required this.createdAt,
    required this.updatedAt,
  });

  FeeMember copyWith({String? groupId, DateTime? joinedOn, DateTime? leftOn, bool stay = false, String? note}) => FeeMember(
    id: id,
    accountId: accountId,
    personId: personId,
    groupId: groupId ?? this.groupId,
    fee: fee,
    joinedOn: joinedOn ?? this.joinedOn,
    leftOn: stay ? null : (leftOn ?? this.leftOn),
    note: note ?? this.note,
    createdAt: createdAt,
    updatedAt: DateTime.now(),
  );

  factory FeeMember.fromRow(Map<String, Object?> r) => FeeMember(
    id: r['id'] as String,
    accountId: r['account_id'] as String,
    personId: r['person_id'] as String,
    groupId: r['group_id'] as String,
    fee: (r['fee'] as num?)?.toDouble(),
    joinedOn: parseDay(r['joined_on'] as String?)!,
    leftOn: parseDay(r['left_on'] as String?),
    note: (r['note'] as String?) ?? '',
    createdAt: fromIso(r['created_at'] as String),
    updatedAt: fromIso(r['updated_at'] as String),
  );

  Map<String, Object?> toRow() => {
    'id': id,
    'account_id': accountId,
    'person_id': personId,
    'group_id': groupId,
    'fee': fee,
    'joined_on': dayCode(joinedOn),
    'left_on': leftOn == null ? null : dayCode(leftOn!),
    'note': note.trim(),
    'created_at': toIso(createdAt),
    'updated_at': toIso(updatedAt),
  };
}

class FeeChange {
  final String id;
  final String accountId;

  final String? memberId;

  final String? groupId;

  final double? amount;
  final DateTime fromMonth;
  final DateTime createdAt;
  final DateTime updatedAt;

  const FeeChange({
    required this.id,
    required this.accountId,
    this.memberId,
    this.groupId,
    this.amount,
    required this.fromMonth,
    required this.createdAt,
    required this.updatedAt,
  });

  bool get ofGroup => memberId == null;

  bool get move => memberId != null && groupId != null;

  factory FeeChange.fromRow(Map<String, Object?> r) => FeeChange(
    id: r['id'] as String,
    accountId: r['account_id'] as String,
    memberId: r['member_id'] as String?,
    groupId: r['group_id'] as String?,
    amount: (r['amount'] as num?)?.toDouble(),
    fromMonth: parseDay(r['from_month'] as String?)!,
    createdAt: fromIso(r['created_at'] as String),
    updatedAt: fromIso(r['updated_at'] as String),
  );

  Map<String, Object?> toRow() => {
    'id': id,
    'account_id': accountId,
    'member_id': memberId,
    'group_id': groupId,
    'amount': amount,
    'from_month': dayCode(DateTime(fromMonth.year, fromMonth.month)),
    'created_at': toIso(createdAt),
    'updated_at': toIso(updatedAt),
  };
}

class FeeCharge {
  final String id;
  final String accountId;
  final String memberId;
  final String what;
  final double amount;
  final DateTime dueOn;
  final String createdBy;
  final DateTime createdAt;
  final DateTime updatedAt;

  const FeeCharge({
    required this.id,
    required this.accountId,
    required this.memberId,
    required this.what,
    required this.amount,
    required this.dueOn,
    required this.createdBy,
    required this.createdAt,
    required this.updatedAt,
  });

  factory FeeCharge.fromRow(Map<String, Object?> r) => FeeCharge(
    id: r['id'] as String,
    accountId: r['account_id'] as String,
    memberId: r['member_id'] as String,
    what: r['what'] as String,
    amount: (r['amount'] as num).toDouble(),
    dueOn: parseDay(r['due_on'] as String?)!,
    createdBy: r['created_by'] as String,
    createdAt: fromIso(r['created_at'] as String),
    updatedAt: fromIso(r['updated_at'] as String),
  );

  Map<String, Object?> toRow() => {
    'id': id,
    'account_id': accountId,
    'member_id': memberId,
    'what': what.trim(),
    'amount': amount,
    'due_on': dayCode(dueOn),
    'created_by': createdBy,
    'created_at': toIso(createdAt),
    'updated_at': toIso(updatedAt),
  };
}

/// Without [chargeId] it names no month and pays off the oldest month still owed first.
class FeePayment {
  final String id;
  final String accountId;
  final String memberId;
  final String? chargeId;
  final String receiptId;
  final double amount;
  final DateTime occurredAt;
  final String note;
  final String createdBy;
  final DateTime createdAt;
  final DateTime updatedAt;

  const FeePayment({
    required this.id,
    required this.accountId,
    required this.memberId,
    this.chargeId,
    required this.receiptId,
    required this.amount,
    required this.occurredAt,
    this.note = '',
    required this.createdBy,
    required this.createdAt,
    required this.updatedAt,
  });

  factory FeePayment.fromRow(Map<String, Object?> r) => FeePayment(
    id: r['id'] as String,
    accountId: r['account_id'] as String,
    memberId: r['member_id'] as String,
    chargeId: r['charge_id'] as String?,
    receiptId: r['receipt_id'] as String,
    amount: (r['amount'] as num).toDouble(),
    occurredAt: fromIso(r['occurred_at'] as String),
    note: (r['note'] as String?) ?? '',
    createdBy: r['created_by'] as String,
    createdAt: fromIso(r['created_at'] as String),
    updatedAt: fromIso(r['updated_at'] as String),
  );

  Map<String, Object?> toRow() => {
    'id': id,
    'account_id': accountId,
    'member_id': memberId,
    'charge_id': chargeId,
    'receipt_id': receiptId,
    'amount': amount,
    'occurred_at': toIso(occurredAt),
    'note': note.trim(),
    'created_by': createdBy,
    'created_at': toIso(createdAt),
    'updated_at': toIso(updatedAt),
  };
}
