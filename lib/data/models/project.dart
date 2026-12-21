import 'models.dart';

/// One per account: its id is the account's id.
class Project {
  final String accountId;

  final String? clientId;

  final double price;
  final DateTime startOn;
  final DateTime? endOn;
  final DateTime? finishedOn;
  final DateTime createdAt;
  final DateTime updatedAt;

  const Project({
    required this.accountId,
    this.clientId,
    required this.price,
    required this.startOn,
    this.endOn,
    this.finishedOn,
    required this.createdAt,
    required this.updatedAt,
  });

  String get id => accountId;

  bool get finished => finishedOn != null;

  Project copyWith({
    String? clientId,
    double? price,
    DateTime? startOn,
    DateTime? endOn,
    bool noEnd = false,
    DateTime? finishedOn,
    bool reopen = false,
  }) => Project(
    accountId: accountId,
    clientId: clientId ?? this.clientId,
    price: price ?? this.price,
    startOn: startOn ?? this.startOn,
    endOn: noEnd ? null : (endOn ?? this.endOn),
    finishedOn: reopen ? null : (finishedOn ?? this.finishedOn),
    createdAt: createdAt,
    updatedAt: DateTime.now(),
  );

  factory Project.fromRow(Map<String, Object?> r) => Project(
    accountId: r['account_id'] as String,
    clientId: r['client_id'] as String?,
    price: (r['price'] as num).toDouble(),
    startOn: parseDay(r['start_on'] as String?)!,
    endOn: parseDay(r['end_on'] as String?),
    finishedOn: parseDay(r['finished_on'] as String?),
    createdAt: fromIso(r['created_at'] as String),
    updatedAt: fromIso(r['updated_at'] as String),
  );

  Map<String, Object?> toRow() => {
    'id': id,
    'account_id': accountId,
    'client_id': clientId,
    'price': price,
    'start_on': dayCode(startOn),
    'end_on': endOn == null ? null : dayCode(endOn!),
    'finished_on': finishedOn == null ? null : dayCode(finishedOn!),
    'created_at': toIso(createdAt),
    'updated_at': toIso(updatedAt),
  };
}

class ProjectHeading {
  static const starting = [('materials', 'Materials'), ('labour', 'Labour'), ('transport', 'Transport'), ('other', 'Other')];

  final String id;
  final String accountId;
  final String name;
  final double planned;
  final int sortOrder;
  final DateTime createdAt;
  final DateTime updatedAt;

  const ProjectHeading({
    required this.id,
    required this.accountId,
    required this.name,
    this.planned = 0,
    this.sortOrder = 0,
    required this.createdAt,
    required this.updatedAt,
  });

  ProjectHeading copyWith({String? name, double? planned, int? sortOrder}) => ProjectHeading(
    id: id,
    accountId: accountId,
    name: name ?? this.name,
    planned: planned ?? this.planned,
    sortOrder: sortOrder ?? this.sortOrder,
    createdAt: createdAt,
    updatedAt: DateTime.now(),
  );

  factory ProjectHeading.fromRow(Map<String, Object?> r) => ProjectHeading(
    id: r['id'] as String,
    accountId: r['account_id'] as String,
    name: r['name'] as String,
    planned: (r['planned'] as num?)?.toDouble() ?? 0,
    sortOrder: (r['sort_order'] as num?)?.toInt() ?? 0,
    createdAt: fromIso(r['created_at'] as String),
    updatedAt: fromIso(r['updated_at'] as String),
  );

  Map<String, Object?> toRow() => {
    'id': id,
    'account_id': accountId,
    'name': name.trim(),
    'planned': planned,
    'sort_order': sortOrder,
    'created_at': toIso(createdAt),
    'updated_at': toIso(updatedAt),
  };
}

class ProjectPriceChange {
  final String id;
  final String accountId;
  final double amount;
  final String reason;
  final DateTime occurredAt;
  final String createdBy;
  final DateTime createdAt;
  final DateTime updatedAt;

  const ProjectPriceChange({
    required this.id,
    required this.accountId,
    required this.amount,
    this.reason = '',
    required this.occurredAt,
    required this.createdBy,
    required this.createdAt,
    required this.updatedAt,
  });

  ProjectPriceChange copyWith({double? amount, String? reason, DateTime? occurredAt}) => ProjectPriceChange(
    id: id,
    accountId: accountId,
    amount: amount ?? this.amount,
    reason: reason ?? this.reason,
    occurredAt: occurredAt ?? this.occurredAt,
    createdBy: createdBy,
    createdAt: createdAt,
    updatedAt: DateTime.now(),
  );

  factory ProjectPriceChange.fromRow(Map<String, Object?> r) => ProjectPriceChange(
    id: r['id'] as String,
    accountId: r['account_id'] as String,
    amount: (r['amount'] as num).toDouble(),
    reason: (r['reason'] as String?) ?? '',
    occurredAt: fromIso(r['occurred_at'] as String),
    createdBy: r['created_by'] as String,
    createdAt: fromIso(r['created_at'] as String),
    updatedAt: fromIso(r['updated_at'] as String),
  );

  Map<String, Object?> toRow() => {
    'id': id,
    'account_id': accountId,
    'amount': amount,
    'reason': reason.trim(),
    'occurred_at': toIso(occurredAt),
    'created_by': createdBy,
    'created_at': toIso(createdAt),
    'updated_at': toIso(updatedAt),
  };
}

class ProjectCost {
  final String id;
  final String accountId;

  /// Null, or a heading since deleted: the cost counts under no heading.
  final String? headingId;
  final double amount;
  final DateTime occurredAt;
  final String note;

  final String? photo;
  final String createdBy;
  final DateTime createdAt;
  final DateTime updatedAt;

  const ProjectCost({
    required this.id,
    required this.accountId,
    this.headingId,
    required this.amount,
    required this.occurredAt,
    this.note = '',
    this.photo,
    required this.createdBy,
    required this.createdAt,
    required this.updatedAt,
  });

  ProjectCost copyWith({
    String? headingId,
    bool noHeading = false,
    double? amount,
    DateTime? occurredAt,
    String? note,
    String? photo,
    bool noPhoto = false,
  }) => ProjectCost(
    id: id,
    accountId: accountId,
    headingId: noHeading ? null : (headingId ?? this.headingId),
    amount: amount ?? this.amount,
    occurredAt: occurredAt ?? this.occurredAt,
    note: note ?? this.note,
    photo: noPhoto ? null : (photo ?? this.photo),
    createdBy: createdBy,
    createdAt: createdAt,
    updatedAt: DateTime.now(),
  );

  factory ProjectCost.fromRow(Map<String, Object?> r) => ProjectCost(
    id: r['id'] as String,
    accountId: r['account_id'] as String,
    headingId: r['heading_id'] as String?,
    amount: (r['amount'] as num).toDouble(),
    occurredAt: fromIso(r['occurred_at'] as String),
    note: (r['note'] as String?) ?? '',
    photo: r['photo'] as String?,
    createdBy: r['created_by'] as String,
    createdAt: fromIso(r['created_at'] as String),
    updatedAt: fromIso(r['updated_at'] as String),
  );

  Map<String, Object?> toRow() => {
    'id': id,
    'account_id': accountId,
    'heading_id': headingId,
    'amount': amount,
    'occurred_at': toIso(occurredAt),
    'note': note.trim(),
    'photo': photo,
    'created_by': createdBy,
    'created_at': toIso(createdAt),
    'updated_at': toIso(updatedAt),
  };
}

class ProjectReceipt {
  final String id;
  final String accountId;
  final double amount;
  final DateTime occurredAt;
  final String note;
  final String createdBy;
  final DateTime createdAt;
  final DateTime updatedAt;

  const ProjectReceipt({
    required this.id,
    required this.accountId,
    required this.amount,
    required this.occurredAt,
    this.note = '',
    required this.createdBy,
    required this.createdAt,
    required this.updatedAt,
  });

  ProjectReceipt copyWith({double? amount, DateTime? occurredAt, String? note}) => ProjectReceipt(
    id: id,
    accountId: accountId,
    amount: amount ?? this.amount,
    occurredAt: occurredAt ?? this.occurredAt,
    note: note ?? this.note,
    createdBy: createdBy,
    createdAt: createdAt,
    updatedAt: DateTime.now(),
  );

  factory ProjectReceipt.fromRow(Map<String, Object?> r) => ProjectReceipt(
    id: r['id'] as String,
    accountId: r['account_id'] as String,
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
    'amount': amount,
    'occurred_at': toIso(occurredAt),
    'note': note.trim(),
    'created_by': createdBy,
    'created_at': toIso(createdAt),
    'updated_at': toIso(updatedAt),
  };
}
