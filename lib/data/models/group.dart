import 'models.dart';

enum GroupSplit {
  equal('equal', 'Equally'),
  exact('exact', 'Exact amounts'),
  shares('shares', 'By shares'),
  percent('percent', 'By percentage');

  final String code;
  final String label;
  const GroupSplit(this.code, this.label);

  static GroupSplit parse(String? v) => values.where((e) => e.code == v).firstOrNull ?? equal;
}

/// Its id is the person's id.
class GroupMember {
  final String accountId;
  final String personId;

  final String? userId;

  final DateTime? leftOn;
  final int sortOrder;
  final DateTime createdAt;
  final DateTime updatedAt;

  const GroupMember({
    required this.accountId,
    required this.personId,
    this.userId,
    this.leftOn,
    this.sortOrder = 0,
    required this.createdAt,
    required this.updatedAt,
  });

  String get id => personId;

  bool get left => leftOn != null;

  factory GroupMember.fromRow(Map<String, Object?> r) => GroupMember(
    accountId: r['account_id'] as String,
    personId: r['person_id'] as String,
    userId: r['user_id'] as String?,
    leftOn: parseDay(r['left_on'] as String?),
    sortOrder: (r['sort_order'] as num?)?.toInt() ?? 0,
    createdAt: fromIso(r['created_at'] as String),
    updatedAt: fromIso(r['updated_at'] as String),
  );

  Map<String, Object?> toRow() => {
    'id': id,
    'account_id': accountId,
    'person_id': personId,
    'user_id': userId,
    'left_on': leftOn == null ? null : dayCode(leftOn!),
    'sort_order': sortOrder,
    'created_at': toIso(createdAt),
    'updated_at': toIso(updatedAt),
  };
}

class GroupExpense {
  final String id;
  final String accountId;
  final String what;
  final double amount;
  final GroupSplit split;

  /// Names the payers and shares that belong to this version of the expense.
  final String rev;
  final String note;

  /// A file on the device it was taken on.
  final String? photo;
  final DateTime occurredAt;
  final String createdBy;
  final DateTime createdAt;
  final DateTime updatedAt;

  const GroupExpense({
    required this.id,
    required this.accountId,
    required this.what,
    required this.amount,
    this.split = GroupSplit.equal,
    required this.rev,
    this.note = '',
    this.photo,
    required this.occurredAt,
    required this.createdBy,
    required this.createdAt,
    required this.updatedAt,
  });

  factory GroupExpense.fromRow(Map<String, Object?> r) => GroupExpense(
    id: r['id'] as String,
    accountId: r['account_id'] as String,
    what: r['what'] as String,
    amount: (r['amount'] as num).toDouble(),
    split: GroupSplit.parse(r['split'] as String?),
    rev: r['rev'] as String,
    note: (r['note'] as String?) ?? '',
    photo: r['photo'] as String?,
    occurredAt: fromIso(r['occurred_at'] as String),
    createdBy: r['created_by'] as String,
    createdAt: fromIso(r['created_at'] as String),
    updatedAt: fromIso(r['updated_at'] as String),
  );

  Map<String, Object?> toRow() => {
    'id': id,
    'account_id': accountId,
    'what': what.trim(),
    'amount': amount,
    'split': split.code,
    'rev': rev,
    'note': note.trim(),
    'photo': photo,
    'occurred_at': toIso(occurredAt),
    'created_by': createdBy,
    'created_at': toIso(createdAt),
    'updated_at': toIso(updatedAt),
  };
}

class GroupPart {
  final String id;
  final String accountId;
  final String expenseId;
  final String rev;
  final String personId;
  final double amount;

  final double? weight;
  final DateTime createdAt;
  final DateTime updatedAt;

  const GroupPart({
    required this.id,
    required this.accountId,
    required this.expenseId,
    required this.rev,
    required this.personId,
    required this.amount,
    this.weight,
    required this.createdAt,
    required this.updatedAt,
  });

  factory GroupPart.fromRow(Map<String, Object?> r) => GroupPart(
    id: r['id'] as String,
    accountId: r['account_id'] as String,
    expenseId: r['expense_id'] as String,
    rev: r['rev'] as String,
    personId: r['person_id'] as String,
    amount: (r['amount'] as num).toDouble(),
    weight: (r['weight'] as num?)?.toDouble(),
    createdAt: fromIso(r['created_at'] as String),
    updatedAt: fromIso(r['updated_at'] as String),
  );

  Map<String, Object?> toRow({bool share = false}) => {
    'id': id,
    'account_id': accountId,
    'expense_id': expenseId,
    'rev': rev,
    'person_id': personId,
    'amount': amount,
    if (share) 'weight': weight,
    'created_at': toIso(createdAt),
    'updated_at': toIso(updatedAt),
  };
}

class GroupSettlement {
  final String id;
  final String accountId;
  final String fromId;
  final String toId;
  final double amount;
  final String note;
  final DateTime occurredAt;
  final String createdBy;
  final DateTime createdAt;
  final DateTime updatedAt;

  const GroupSettlement({
    required this.id,
    required this.accountId,
    required this.fromId,
    required this.toId,
    required this.amount,
    this.note = '',
    required this.occurredAt,
    required this.createdBy,
    required this.createdAt,
    required this.updatedAt,
  });

  factory GroupSettlement.fromRow(Map<String, Object?> r) => GroupSettlement(
    id: r['id'] as String,
    accountId: r['account_id'] as String,
    fromId: r['from_person'] as String,
    toId: r['to_person'] as String,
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
    'from_person': fromId,
    'to_person': toId,
    'amount': amount,
    'note': note.trim(),
    'occurred_at': toIso(occurredAt),
    'created_by': createdBy,
    'created_at': toIso(createdAt),
    'updated_at': toIso(updatedAt),
  };
}
