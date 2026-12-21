import 'models.dart';

double _num(Object? v) => (v as num? ?? 0).toDouble();

DateTime? _at(Object? v) => v == null ? null : fromIso(v as String);

String? _iso(DateTime? d) => d == null ? null : toIso(d);

bool _flag(Object? v) => (v as num? ?? 0) != 0;

/// The clinic printed at the top of a receipt. One per account: its id is the account's.
class ClinicDetails {
  final String accountId;
  final String name;
  final String address;
  final String phone;

  /// A patient seen again within this many days is offered the follow up fee.
  final int followUpDays;

  final DateTime? createdAt;

  const ClinicDetails({
    required this.accountId,
    this.name = '',
    this.address = '',
    this.phone = '',
    this.followUpDays = 7,
    this.createdAt,
  });

  String get id => accountId;

  bool get setUp => createdAt != null;

  ClinicDetails copyWith({String? name, String? address, String? phone, int? followUpDays}) => ClinicDetails(
    accountId: accountId,
    name: name ?? this.name,
    address: address ?? this.address,
    phone: phone ?? this.phone,
    followUpDays: followUpDays ?? this.followUpDays,
    createdAt: createdAt,
  );

  factory ClinicDetails.fromRow(Map<String, Object?> r) => ClinicDetails(
    accountId: r['account_id'] as String,
    name: r['name'] as String? ?? '',
    address: r['address'] as String? ?? '',
    phone: r['phone'] as String? ?? '',
    followUpDays: (r['follow_up_days'] as num?)?.toInt() ?? 7,
    createdAt: fromIso(r['created_at'] as String),
  );

  Map<String, Object?> toRow(DateTime now) => {
    'id': id,
    'account_id': accountId,
    'name': name.trim(),
    'address': address.trim(),
    'phone': phone.trim(),
    'follow_up_days': followUpDays < 0 ? 0 : followUpDays,
    'created_at': toIso(createdAt ?? now),
    'updated_at': toIso(now),
  };
}

enum ShareKind {
  percent('A percent of the fees'),
  fixed('A fixed amount per patient'),
  none('No share');

  final String label;
  const ShareKind(this.label);

  static ShareKind parse(String? v) => values.where((k) => k.name == v).firstOrNull ?? none;
}

typedef ShareRule = ({ShareKind kind, double value});

class ClinicDoctor {
  final String id;
  final String accountId;
  final String name;
  final ShareKind shareKind;

  /// The percent, or the amount per patient.
  final double shareValue;

  /// No longer takes new visits; their visits and share stay.
  final DateTime? leftAt;

  final DateTime createdAt;
  final DateTime updatedAt;

  const ClinicDoctor({
    required this.id,
    required this.accountId,
    required this.name,
    this.shareKind = ShareKind.none,
    this.shareValue = 0,
    this.leftAt,
    required this.createdAt,
    required this.updatedAt,
  });

  ShareRule get rule => (kind: shareKind, value: shareValue);

  bool get active => leftAt == null;

  factory ClinicDoctor.fromRow(Map<String, Object?> r) => ClinicDoctor(
    id: r['id'] as String,
    accountId: r['account_id'] as String,
    name: r['name'] as String,
    shareKind: ShareKind.parse(r['share_kind'] as String?),
    shareValue: _num(r['share_value']),
    leftAt: _at(r['left_at']),
    createdAt: fromIso(r['created_at'] as String),
    updatedAt: fromIso(r['updated_at'] as String),
  );

  Map<String, Object?> toRow() => {
    'id': id,
    'account_id': accountId,
    'name': name.trim(),
    'share_kind': shareKind.name,
    'share_value': shareKind == ShareKind.none ? 0.0 : shareValue,
    'left_at': _iso(leftAt),
    'created_at': toIso(createdAt),
    'updated_at': toIso(updatedAt),
  };
}

enum ServiceKind {
  consultation('Consultation'),
  followUp('Follow up'),
  other('Other');

  final String label;
  const ServiceKind(this.label);

  String get code => this == followUp ? 'follow_up' : name;

  static ServiceKind parse(String? v) => values.where((k) => k.code == v).firstOrNull ?? other;
}

class ClinicService {
  final String id;
  final String accountId;
  final String name;
  final double fee;

  /// The doctor's share is worked out on this service's fee.
  final bool shareApplies;

  final ServiceKind kind;
  final int sortOrder;
  final DateTime createdAt;
  final DateTime updatedAt;

  const ClinicService({
    required this.id,
    required this.accountId,
    required this.name,
    required this.fee,
    this.shareApplies = true,
    this.kind = ServiceKind.other,
    this.sortOrder = 0,
    required this.createdAt,
    required this.updatedAt,
  });

  factory ClinicService.fromRow(Map<String, Object?> r) => ClinicService(
    id: r['id'] as String,
    accountId: r['account_id'] as String,
    name: r['name'] as String,
    fee: _num(r['fee']),
    shareApplies: _flag(r['share_applies']),
    kind: ServiceKind.parse(r['kind'] as String?),
    sortOrder: (r['sort_order'] as num?)?.toInt() ?? 0,
    createdAt: fromIso(r['created_at'] as String),
    updatedAt: fromIso(r['updated_at'] as String),
  );

  Map<String, Object?> toRow() => {
    'id': id,
    'account_id': accountId,
    'name': name.trim(),
    'fee': fee,
    'share_applies': shareApplies ? 1 : 0,
    'kind': kind.code,
    'sort_order': sortOrder,
    'created_at': toIso(createdAt),
    'updated_at': toIso(updatedAt),
  };
}

/// Money only: there is no field for a diagnosis, a prescription or a test result (decision 19).
class ClinicVisit {
  final String id;
  final String accountId;
  final String personId;
  final String doctorId;

  /// When the patient came; the token is worked out from it and never stored.
  final DateTime occurredAt;

  final int? age;
  final double discount;
  final bool free;

  /// Why there is a discount or why it is free.
  final String reason;

  /// The doctor's rule when the visit was taken, so a later change does not alter what was earned.
  final ShareKind shareKind;
  final double shareValue;

  final DateTime? seenAt;

  /// A calendar day.
  final DateTime? nextOn;

  final String createdBy;
  final DateTime createdAt;
  final DateTime updatedAt;

  const ClinicVisit({
    required this.id,
    required this.accountId,
    required this.personId,
    required this.doctorId,
    required this.occurredAt,
    this.age,
    this.discount = 0,
    this.free = false,
    this.reason = '',
    this.shareKind = ShareKind.none,
    this.shareValue = 0,
    this.seenAt,
    this.nextOn,
    required this.createdBy,
    required this.createdAt,
    required this.updatedAt,
  });

  bool get seen => seenAt != null;

  ShareRule get rule => (kind: shareKind, value: shareValue);

  factory ClinicVisit.fromRow(Map<String, Object?> r) => ClinicVisit(
    id: r['id'] as String,
    accountId: r['account_id'] as String,
    personId: r['person_id'] as String,
    doctorId: r['doctor_id'] as String,
    occurredAt: fromIso(r['occurred_at'] as String),
    age: (r['age'] as num?)?.toInt(),
    discount: _num(r['discount']),
    free: _flag(r['free']),
    reason: r['reason'] as String? ?? '',
    shareKind: ShareKind.parse(r['share_kind'] as String?),
    shareValue: _num(r['share_value']),
    seenAt: _at(r['seen_at']),
    nextOn: parseDay(r['next_on'] as String?),
    createdBy: r['created_by'] as String? ?? '',
    createdAt: fromIso(r['created_at'] as String),
    updatedAt: fromIso(r['updated_at'] as String),
  );

  Map<String, Object?> toRow() => {
    'id': id,
    'account_id': accountId,
    'person_id': personId,
    'doctor_id': doctorId,
    'occurred_at': toIso(occurredAt),
    'age': age,
    'discount': free ? 0.0 : discount,
    'free': free ? 1 : 0,
    'reason': reason.trim(),
    'share_kind': shareKind.name,
    'share_value': shareKind == ShareKind.none ? 0.0 : shareValue,
    'seen_at': _iso(seenAt),
    'next_on': nextOn == null ? null : dayCode(nextOn!),
    'created_by': createdBy,
    'created_at': toIso(createdAt),
    'updated_at': toIso(updatedAt),
  };
}

class VisitLine {
  final String id;
  final String accountId;
  final String visitId;
  final String serviceId;

  /// The service's name when the visit was taken.
  final String name;

  final double fee;
  final bool shareApplies;
  final int sortOrder;
  final DateTime createdAt;
  final DateTime updatedAt;

  const VisitLine({
    required this.id,
    required this.accountId,
    required this.visitId,
    required this.serviceId,
    this.name = '',
    required this.fee,
    this.shareApplies = true,
    this.sortOrder = 0,
    required this.createdAt,
    required this.updatedAt,
  });

  factory VisitLine.fromRow(Map<String, Object?> r) => VisitLine(
    id: r['id'] as String,
    accountId: r['account_id'] as String,
    visitId: r['visit_id'] as String,
    serviceId: r['service_id'] as String,
    name: r['name'] as String? ?? '',
    fee: _num(r['fee']),
    shareApplies: _flag(r['share_applies']),
    sortOrder: (r['sort_order'] as num?)?.toInt() ?? 0,
    createdAt: fromIso(r['created_at'] as String),
    updatedAt: fromIso(r['updated_at'] as String),
  );

  Map<String, Object?> toRow() => {
    'id': id,
    'account_id': accountId,
    'visit_id': visitId,
    'service_id': serviceId,
    'name': name.trim(),
    'fee': fee,
    'share_applies': shareApplies ? 1 : 0,
    'sort_order': sortOrder,
    'created_at': toIso(createdAt),
    'updated_at': toIso(updatedAt),
  };
}

class ClinicPayment {
  final String id;
  final String accountId;
  final String visitId;

  /// One payment from a patient: every visit it covered shares this.
  final String receiptId;

  final double amount;
  final DateTime occurredAt;
  final PayMethod method;
  final String note;
  final String? entryId;
  final String createdBy;
  final DateTime createdAt;
  final DateTime updatedAt;

  const ClinicPayment({
    required this.id,
    required this.accountId,
    required this.visitId,
    required this.receiptId,
    required this.amount,
    required this.occurredAt,
    this.method = PayMethod.cash,
    this.note = '',
    this.entryId,
    required this.createdBy,
    required this.createdAt,
    required this.updatedAt,
  });

  factory ClinicPayment.fromRow(Map<String, Object?> r) => ClinicPayment(
    id: r['id'] as String,
    accountId: r['account_id'] as String,
    visitId: r['visit_id'] as String,
    receiptId: r['receipt_id'] as String,
    amount: _num(r['amount']),
    occurredAt: fromIso(r['occurred_at'] as String),
    method: PayMethod.parse(r['method'] as String?),
    note: r['note'] as String? ?? '',
    entryId: r['entry_id'] as String?,
    createdBy: r['created_by'] as String? ?? '',
    createdAt: fromIso(r['created_at'] as String),
    updatedAt: fromIso(r['updated_at'] as String),
  );

  Map<String, Object?> toRow() => {
    'id': id,
    'account_id': accountId,
    'visit_id': visitId,
    'receipt_id': receiptId,
    'amount': amount,
    'occurred_at': toIso(occurredAt),
    'method': method.name,
    'note': note.trim(),
    'entry_id': entryId,
    'created_by': createdBy,
    'created_at': toIso(createdAt),
    'updated_at': toIso(updatedAt),
  };
}

class ClinicCost {
  final String id;
  final String accountId;
  final String what;
  final double amount;
  final DateTime occurredAt;

  /// Paid from the cash drawer, so it comes off the day's closing.
  final bool fromCash;

  final String createdBy;
  final DateTime createdAt;
  final DateTime updatedAt;

  const ClinicCost({
    required this.id,
    required this.accountId,
    required this.what,
    required this.amount,
    required this.occurredAt,
    this.fromCash = true,
    required this.createdBy,
    required this.createdAt,
    required this.updatedAt,
  });

  factory ClinicCost.fromRow(Map<String, Object?> r) => ClinicCost(
    id: r['id'] as String,
    accountId: r['account_id'] as String,
    what: r['what'] as String? ?? '',
    amount: _num(r['amount']),
    occurredAt: fromIso(r['occurred_at'] as String),
    fromCash: _flag(r['from_cash']),
    createdBy: r['created_by'] as String? ?? '',
    createdAt: fromIso(r['created_at'] as String),
    updatedAt: fromIso(r['updated_at'] as String),
  );

  Map<String, Object?> toRow() => {
    'id': id,
    'account_id': accountId,
    'what': what.trim(),
    'amount': amount,
    'occurred_at': toIso(occurredAt),
    'from_cash': fromCash ? 1 : 0,
    'created_by': createdBy,
    'created_at': toIso(createdAt),
    'updated_at': toIso(updatedAt),
  };
}

class ClinicPayout {
  final String id;
  final String accountId;
  final String doctorId;
  final double amount;
  final DateTime occurredAt;
  final bool fromCash;
  final String note;
  final String createdBy;
  final DateTime createdAt;
  final DateTime updatedAt;

  const ClinicPayout({
    required this.id,
    required this.accountId,
    required this.doctorId,
    required this.amount,
    required this.occurredAt,
    this.fromCash = true,
    this.note = '',
    required this.createdBy,
    required this.createdAt,
    required this.updatedAt,
  });

  factory ClinicPayout.fromRow(Map<String, Object?> r) => ClinicPayout(
    id: r['id'] as String,
    accountId: r['account_id'] as String,
    doctorId: r['doctor_id'] as String,
    amount: _num(r['amount']),
    occurredAt: fromIso(r['occurred_at'] as String),
    fromCash: _flag(r['from_cash']),
    note: r['note'] as String? ?? '',
    createdBy: r['created_by'] as String? ?? '',
    createdAt: fromIso(r['created_at'] as String),
    updatedAt: fromIso(r['updated_at'] as String),
  );

  Map<String, Object?> toRow() => {
    'id': id,
    'account_id': accountId,
    'doctor_id': doctorId,
    'amount': amount,
    'occurred_at': toIso(occurredAt),
    'from_cash': fromCash ? 1 : 0,
    'note': note.trim(),
    'created_by': createdBy,
    'created_at': toIso(createdAt),
    'updated_at': toIso(updatedAt),
  };
}
