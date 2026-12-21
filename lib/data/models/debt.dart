import 'models.dart';

enum DebtKind {
  give('Give', 'Gave'),

  take('Take', 'Took'),

  settle('Settle', 'Settled');

  final String label;
  final String past;
  const DebtKind(this.label, this.past);

  static DebtKind parse(String v) => DebtKind.values.firstWhere((k) => k.name == v, orElse: () => give);
}

/// A calendar day, kept as `YYYY-MM-DD` so it is the same day everywhere.
String dayCode(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

DateTime? parseDay(String? s) {
  if (s == null || s.length < 10) return null;
  final d = DateTime.tryParse(s.substring(0, 10));
  return d == null ? null : DateTime(d.year, d.month, d.day);
}

class DebtEntry {
  final String id;
  final String accountId;
  final String personId;
  final DebtKind kind;

  /// Out when I gave or paid back, in when I took or got paid back.
  final EntryType type;
  final double amount;
  final String note;
  final DateTime occurredAt;

  final DateTime? dueOn;
  final DateTime createdAt;
  final DateTime updatedAt;

  const DebtEntry({
    required this.id,
    required this.accountId,
    required this.personId,
    required this.kind,
    required this.type,
    required this.amount,
    this.note = '',
    required this.occurredAt,
    this.dueOn,
    required this.createdAt,
    required this.updatedAt,
  });

  bool get isIn => type.isIn;

  String get label => switch (kind) {
    DebtKind.settle => isIn ? 'Got back' : 'Paid back',
    _ => kind.past,
  };

  DebtEntry copyWith({double? amount, String? note, DateTime? occurredAt, DateTime? dueOn, bool clearDue = false}) =>
      DebtEntry(
        id: id,
        accountId: accountId,
        personId: personId,
        kind: kind,
        type: type,
        amount: amount ?? this.amount,
        note: note ?? this.note,
        occurredAt: occurredAt ?? this.occurredAt,
        dueOn: clearDue ? null : (dueOn ?? this.dueOn),
        createdAt: createdAt,
        updatedAt: DateTime.now(),
      );

  factory DebtEntry.fromRow(Map<String, Object?> r) => DebtEntry(
    id: r['id'] as String,
    accountId: r['account_id'] as String,
    personId: r['person_id'] as String,
    kind: DebtKind.parse(r['kind'] as String),
    type: EntryType.parse(r['type'] as String),
    amount: (r['amount'] as num).toDouble(),
    note: (r['note'] as String?) ?? '',
    occurredAt: fromIso(r['occurred_at'] as String),
    dueOn: parseDay(r['due_on'] as String?),
    createdAt: fromIso(r['created_at'] as String),
    updatedAt: fromIso(r['updated_at'] as String),
  );

  Map<String, Object?> toRow() => {
    'id': id,
    'account_id': accountId,
    'person_id': personId,
    'kind': kind.name,
    'type': type.code,
    'amount': amount,
    'note': note.trim(),
    'occurred_at': toIso(occurredAt),
    'due_on': dueOn == null || kind == DebtKind.settle ? null : dayCode(dueOn!),
    'created_at': toIso(createdAt),
    'updated_at': toIso(updatedAt),
  };
}
