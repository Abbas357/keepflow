import 'models.dart';

class Person {
  final String id;
  final String accountId;
  final String name;
  final String phone;
  final String email;
  final DateTime createdAt;
  final DateTime updatedAt;

  const Person({
    required this.id,
    required this.accountId,
    required this.name,
    this.phone = '',
    this.email = '',
    required this.createdAt,
    required this.updatedAt,
  });

  String get initial => name.trim().isEmpty ? '?' : String.fromCharCode(name.trim().runes.first).toUpperCase();

  Person copyWith({String? name, String? phone, String? email}) => Person(
    id: id,
    accountId: accountId,
    name: name ?? this.name,
    phone: phone ?? this.phone,
    email: email ?? this.email,
    createdAt: createdAt,
    updatedAt: DateTime.now(),
  );

  factory Person.fromRow(Map<String, Object?> r) => Person(
    id: r['id'] as String,
    accountId: r['account_id'] as String,
    name: r['name'] as String,
    phone: (r['phone'] as String?) ?? '',
    email: (r['email'] as String?) ?? '',
    createdAt: fromIso(r['created_at'] as String),
    updatedAt: fromIso(r['updated_at'] as String),
  );

  Map<String, Object?> toRow() => {
    'id': id,
    'account_id': accountId,
    'name': name.trim(),
    'phone': phone.trim(),
    'email': email.trim().toLowerCase(),
    'created_at': toIso(createdAt),
    'updated_at': toIso(updatedAt),
  };
}

final _emailShape = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');

bool looksLikeEmail(String s) => _emailShape.hasMatch(s.trim());
