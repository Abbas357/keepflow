import 'models.dart';

enum BillEvery {
  weekly('weekly'),
  monthly('monthly'),
  yearly('yearly'),
  once('once');

  final String code;
  const BillEvery(this.code);

  /// A rule this version does not know comes once, so it is never asked for twice by mistake.
  static BillEvery parse(String? v) => values.where((e) => e.code == v).firstOrNull ?? once;
}

enum BillPaymentKind {
  paid,
  skipped;

  static BillPaymentKind parse(String? v) => v == 'skipped' ? skipped : paid;
}

class Bill {
  final String id;
  final String accountId;
  final String name;

  final double amount;
  final bool varies;
  final BillEvery every;

  /// A repeat rule only a newer version knows, kept to be saved back as it was.
  final String? newerEvery;

  final int everyN;

  /// Every due day is worked out from here, so the 31st stays the 31st after February.
  final DateTime startsOn;

  /// 31 is the last day of a shorter month.
  final int dueDay;

  final int remindDays;

  final String category;
  final String note;
  final DateTime? pausedOn;
  final DateTime? endedOn;
  final DateTime createdAt;
  final DateTime updatedAt;

  Bill({
    required this.id,
    required this.accountId,
    required this.name,
    this.amount = 0,
    this.varies = false,
    this.every = BillEvery.monthly,
    this.newerEvery,
    this.everyN = 1,
    required this.startsOn,
    int? dueDay,
    this.remindDays = 3,
    this.category = '',
    this.note = '',
    this.pausedOn,
    this.endedOn,
    required this.createdAt,
    required this.updatedAt,
  }) : dueDay = dueDay ?? startsOn.day;

  bool get paused => pausedOn != null;
  bool get ended => endedOn != null;
  bool get active => !paused && !ended;

  Bill copyWith({
    String? name,
    double? amount,
    bool? varies,
    BillEvery? every,
    int? everyN,
    DateTime? startsOn,
    int? dueDay,
    int? remindDays,
    String? category,
    String? note,
    DateTime? pausedOn,
    bool resume = false,
    DateTime? endedOn,
    bool reopen = false,
  }) => Bill(
    id: id,
    accountId: accountId,
    name: name ?? this.name,
    amount: amount ?? this.amount,
    varies: varies ?? this.varies,
    every: every ?? this.every,
    newerEvery: every == null ? newerEvery : null,
    everyN: everyN ?? this.everyN,
    startsOn: startsOn ?? this.startsOn,
    dueDay: dueDay ?? this.dueDay,
    remindDays: remindDays ?? this.remindDays,
    category: category ?? this.category,
    note: note ?? this.note,
    pausedOn: resume ? null : (pausedOn ?? this.pausedOn),
    endedOn: reopen ? null : (endedOn ?? this.endedOn),
    createdAt: createdAt,
    updatedAt: DateTime.now(),
  );

  factory Bill.fromRow(Map<String, Object?> r) => Bill(
    id: r['id'] as String,
    accountId: r['account_id'] as String,
    name: r['name'] as String,
    amount: (r['amount'] as num).toDouble(),
    varies: ((r['varies'] as num?) ?? 0) != 0,
    every: BillEvery.parse(r['every'] as String?),
    newerEvery: BillEvery.values.any((e) => e.code == r['every']) ? null : r['every'] as String?,
    everyN: (r['every_n'] as num?)?.toInt() ?? 1,
    startsOn: parseDay(r['starts_on'] as String?)!,
    dueDay: (r['due_day'] as num?)?.toInt(),
    remindDays: (r['remind_days'] as num?)?.toInt() ?? 3,
    category: (r['category'] as String?) ?? '',
    note: (r['note'] as String?) ?? '',
    pausedOn: parseDay(r['paused_on'] as String?),
    endedOn: parseDay(r['ended_on'] as String?),
    createdAt: fromIso(r['created_at'] as String),
    updatedAt: fromIso(r['updated_at'] as String),
  );

  Map<String, Object?> toRow() => {
    'id': id,
    'account_id': accountId,
    'name': name.trim(),
    'amount': amount,
    'varies': varies ? 1 : 0,
    'every': newerEvery ?? every.code,
    'every_n': everyN,
    'starts_on': dayCode(startsOn),
    'due_day': dueDay,
    'remind_days': remindDays,
    'category': category,
    'note': note.trim(),
    'paused_on': pausedOn == null ? null : dayCode(pausedOn!),
    'ended_on': endedOn == null ? null : dayCode(endedOn!),
    'created_at': toIso(createdAt),
    'updated_at': toIso(updatedAt),
  };
}

class BillPayment {
  final String id;
  final String accountId;
  final String billId;
  final BillPaymentKind kind;

  final DateTime period;

  final double amount;
  final DateTime occurredAt;
  final String note;

  final String? entryId;
  final String createdBy;
  final DateTime createdAt;
  final DateTime updatedAt;

  const BillPayment({
    required this.id,
    required this.accountId,
    required this.billId,
    this.kind = BillPaymentKind.paid,
    required this.period,
    this.amount = 0,
    required this.occurredAt,
    this.note = '',
    this.entryId,
    required this.createdBy,
    required this.createdAt,
    required this.updatedAt,
  });

  bool get skipped => kind == BillPaymentKind.skipped;

  factory BillPayment.fromRow(Map<String, Object?> r) => BillPayment(
    id: r['id'] as String,
    accountId: r['account_id'] as String,
    billId: r['bill_id'] as String,
    kind: BillPaymentKind.parse(r['kind'] as String?),
    period: parseDay(r['period'] as String?)!,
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
    'bill_id': billId,
    'kind': kind.name,
    'period': dayCode(period),
    'amount': amount,
    'occurred_at': toIso(occurredAt),
    'note': note.trim(),
    'entry_id': entryId,
    'created_by': createdBy,
    'created_at': toIso(createdAt),
    'updated_at': toIso(updatedAt),
  };
}
