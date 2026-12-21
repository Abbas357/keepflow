import 'models.dart';

class RentUnit {
  final String id;
  final String accountId;
  final String name;
  final String address;
  final int sortOrder;
  final DateTime createdAt;
  final DateTime updatedAt;

  const RentUnit({
    required this.id,
    required this.accountId,
    required this.name,
    this.address = '',
    this.sortOrder = 0,
    required this.createdAt,
    required this.updatedAt,
  });

  RentUnit copyWith({String? name, String? address}) => RentUnit(
    id: id,
    accountId: accountId,
    name: name ?? this.name,
    address: address ?? this.address,
    sortOrder: sortOrder,
    createdAt: createdAt,
    updatedAt: DateTime.now(),
  );

  factory RentUnit.fromRow(Map<String, Object?> r) => RentUnit(
    id: r['id'] as String,
    accountId: r['account_id'] as String,
    name: r['name'] as String,
    address: (r['address'] as String?) ?? '',
    sortOrder: (r['sort_order'] as num?)?.toInt() ?? 0,
    createdAt: fromIso(r['created_at'] as String),
    updatedAt: fromIso(r['updated_at'] as String),
  );

  Map<String, Object?> toRow() => {
    'id': id,
    'account_id': accountId,
    'name': name.trim(),
    'address': address.trim(),
    'sort_order': sortOrder,
    'created_at': toIso(createdAt),
    'updated_at': toIso(updatedAt),
  };
}

/// They owe the whole of the month they leave in and nothing after.
class Tenancy {
  final String id;
  final String accountId;
  final String unitId;
  final String personId;

  final double rent;

  /// 31 is the last day of a shorter month.
  final int dueDay;

  final double advance;
  final DateTime startOn;
  final DateTime? endOn;

  /// Empty while the advance is held, then `returned` or `kept`; a word only a newer app knows is kept as it is.
  final String advanceBack;
  final String note;
  final DateTime createdAt;
  final DateTime updatedAt;

  const Tenancy({
    required this.id,
    required this.accountId,
    required this.unitId,
    required this.personId,
    required this.rent,
    this.dueDay = 1,
    this.advance = 0,
    required this.startOn,
    this.endOn,
    this.advanceBack = '',
    this.note = '',
    required this.createdAt,
    required this.updatedAt,
  });

  bool get advanceReturned => advanceBack == 'returned';
  bool get advanceKept => advanceBack == 'kept';

  Tenancy copyWith({
    String? unitId,
    double? rent,
    int? dueDay,
    double? advance,
    DateTime? startOn,
    DateTime? endOn,
    bool stay = false,
    String? advanceBack,
    String? note,
  }) => Tenancy(
    id: id,
    accountId: accountId,
    unitId: unitId ?? this.unitId,
    personId: personId,
    rent: rent ?? this.rent,
    dueDay: dueDay ?? this.dueDay,
    advance: advance ?? this.advance,
    startOn: startOn ?? this.startOn,
    endOn: stay ? null : (endOn ?? this.endOn),
    advanceBack: advanceBack ?? this.advanceBack,
    note: note ?? this.note,
    createdAt: createdAt,
    updatedAt: DateTime.now(),
  );

  factory Tenancy.fromRow(Map<String, Object?> r) => Tenancy(
    id: r['id'] as String,
    accountId: r['account_id'] as String,
    unitId: r['unit_id'] as String,
    personId: r['person_id'] as String,
    rent: (r['rent'] as num).toDouble(),
    dueDay: (r['due_day'] as num?)?.toInt() ?? 1,
    advance: (r['advance'] as num?)?.toDouble() ?? 0,
    startOn: parseDay(r['start_on'] as String?)!,
    endOn: parseDay(r['end_on'] as String?),
    advanceBack: (r['advance_back'] as String?) ?? '',
    note: (r['note'] as String?) ?? '',
    createdAt: fromIso(r['created_at'] as String),
    updatedAt: fromIso(r['updated_at'] as String),
  );

  Map<String, Object?> toRow() => {
    'id': id,
    'account_id': accountId,
    'unit_id': unitId,
    'person_id': personId,
    'rent': rent,
    'due_day': dueDay,
    'advance': advance,
    'start_on': dayCode(startOn),
    'end_on': endOn == null ? null : dayCode(endOn!),
    'advance_back': advanceBack,
    'note': note.trim(),
    'created_at': toIso(createdAt),
    'updated_at': toIso(updatedAt),
  };
}

class RentChange {
  final String id;
  final String accountId;
  final String tenancyId;
  final double amount;
  final DateTime fromMonth;
  final DateTime createdAt;
  final DateTime updatedAt;

  const RentChange({
    required this.id,
    required this.accountId,
    required this.tenancyId,
    required this.amount,
    required this.fromMonth,
    required this.createdAt,
    required this.updatedAt,
  });

  factory RentChange.fromRow(Map<String, Object?> r) => RentChange(
    id: r['id'] as String,
    accountId: r['account_id'] as String,
    tenancyId: r['tenancy_id'] as String,
    amount: (r['amount'] as num).toDouble(),
    fromMonth: parseDay(r['from_month'] as String?)!,
    createdAt: fromIso(r['created_at'] as String),
    updatedAt: fromIso(r['updated_at'] as String),
  );

  Map<String, Object?> toRow() => {
    'id': id,
    'account_id': accountId,
    'tenancy_id': tenancyId,
    'amount': amount,
    'from_month': dayCode(DateTime(fromMonth.year, fromMonth.month)),
    'created_at': toIso(createdAt),
    'updated_at': toIso(updatedAt),
  };
}

/// It names no month: payments pay off the oldest month still owed first.
class RentPayment {
  final String id;
  final String accountId;
  final String tenancyId;
  final double amount;
  final DateTime occurredAt;
  final String note;
  final String createdBy;
  final DateTime createdAt;
  final DateTime updatedAt;

  const RentPayment({
    required this.id,
    required this.accountId,
    required this.tenancyId,
    required this.amount,
    required this.occurredAt,
    this.note = '',
    required this.createdBy,
    required this.createdAt,
    required this.updatedAt,
  });

  factory RentPayment.fromRow(Map<String, Object?> r) => RentPayment(
    id: r['id'] as String,
    accountId: r['account_id'] as String,
    tenancyId: r['tenancy_id'] as String,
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
    'tenancy_id': tenancyId,
    'amount': amount,
    'occurred_at': toIso(occurredAt),
    'note': note.trim(),
    'created_by': createdBy,
    'created_at': toIso(createdAt),
    'updated_at': toIso(updatedAt),
  };
}

class RentCost {
  final String id;
  final String accountId;
  final String unitId;
  final String what;
  final double amount;
  final DateTime occurredAt;
  final String createdBy;
  final DateTime createdAt;
  final DateTime updatedAt;

  const RentCost({
    required this.id,
    required this.accountId,
    required this.unitId,
    required this.what,
    required this.amount,
    required this.occurredAt,
    required this.createdBy,
    required this.createdAt,
    required this.updatedAt,
  });

  factory RentCost.fromRow(Map<String, Object?> r) => RentCost(
    id: r['id'] as String,
    accountId: r['account_id'] as String,
    unitId: r['unit_id'] as String,
    what: r['what'] as String,
    amount: (r['amount'] as num).toDouble(),
    occurredAt: fromIso(r['occurred_at'] as String),
    createdBy: r['created_by'] as String,
    createdAt: fromIso(r['created_at'] as String),
    updatedAt: fromIso(r['updated_at'] as String),
  );

  Map<String, Object?> toRow() => {
    'id': id,
    'account_id': accountId,
    'unit_id': unitId,
    'what': what.trim(),
    'amount': amount,
    'occurred_at': toIso(occurredAt),
    'created_by': createdBy,
    'created_at': toIso(createdAt),
    'updated_at': toIso(updatedAt),
  };
}
