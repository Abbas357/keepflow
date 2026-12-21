import 'models.dart';

double _num(Object? v) => (v as num? ?? 0).toDouble();

/// One per account: its id is the account's id.
class InvoiceSettings {
  final String accountId;
  final String name;
  final String address;
  final String phone;
  final String taxNumber;

  /// Bank details or terms, printed at the foot of every invoice.
  final String footer;

  final String prefix;

  /// The first number to give; the next is never below one already used.
  final int startNumber;

  final int dueDays;
  final double taxPercent;
  final DateTime? createdAt;

  const InvoiceSettings({
    required this.accountId,
    this.name = '',
    this.address = '',
    this.phone = '',
    this.taxNumber = '',
    this.footer = '',
    this.prefix = '',
    this.startNumber = 1,
    this.dueDays = 0,
    this.taxPercent = 0,
    this.createdAt,
  });

  String get id => accountId;

  bool get setUp => createdAt != null;

  InvoiceSettings copyWith({
    String? name,
    String? address,
    String? phone,
    String? taxNumber,
    String? footer,
    String? prefix,
    int? startNumber,
    int? dueDays,
    double? taxPercent,
  }) => InvoiceSettings(
    accountId: accountId,
    name: name ?? this.name,
    address: address ?? this.address,
    phone: phone ?? this.phone,
    taxNumber: taxNumber ?? this.taxNumber,
    footer: footer ?? this.footer,
    prefix: prefix ?? this.prefix,
    startNumber: startNumber ?? this.startNumber,
    dueDays: dueDays ?? this.dueDays,
    taxPercent: taxPercent ?? this.taxPercent,
    createdAt: createdAt,
  );

  factory InvoiceSettings.fromRow(Map<String, Object?> r) => InvoiceSettings(
    accountId: r['account_id'] as String,
    name: r['name'] as String? ?? '',
    address: r['address'] as String? ?? '',
    phone: r['phone'] as String? ?? '',
    taxNumber: r['tax_number'] as String? ?? '',
    footer: r['footer'] as String? ?? '',
    prefix: r['prefix'] as String? ?? '',
    startNumber: (r['start_number'] as num?)?.toInt() ?? 1,
    dueDays: (r['due_days'] as num?)?.toInt() ?? 0,
    taxPercent: _num(r['tax_percent']),
    createdAt: fromIso(r['created_at'] as String),
  );

  Map<String, Object?> toRow(DateTime now) => {
    'id': id,
    'account_id': accountId,
    'name': name.trim(),
    'address': address.trim(),
    'phone': phone.trim(),
    'tax_number': taxNumber.trim(),
    'footer': footer.trim(),
    'prefix': prefix.trim(),
    'start_number': startNumber < 1 ? 1 : startNumber,
    'due_days': dueDays < 0 ? 0 : dueDays,
    'tax_percent': taxPercent,
    'created_at': toIso(createdAt ?? now),
    'updated_at': toIso(now),
  };
}

class InvoiceItem {
  final String id;
  final String accountId;
  final String name;
  final double price;
  final DateTime createdAt;
  final DateTime updatedAt;

  const InvoiceItem({
    required this.id,
    required this.accountId,
    required this.name,
    required this.price,
    required this.createdAt,
    required this.updatedAt,
  });

  factory InvoiceItem.fromRow(Map<String, Object?> r) => InvoiceItem(
    id: r['id'] as String,
    accountId: r['account_id'] as String,
    name: r['name'] as String,
    price: _num(r['price']),
    createdAt: fromIso(r['created_at'] as String),
    updatedAt: fromIso(r['updated_at'] as String),
  );

  Map<String, Object?> toRow() => {
    'id': id,
    'account_id': accountId,
    'name': name.trim(),
    'price': price,
    'created_at': toIso(createdAt),
    'updated_at': toIso(updatedAt),
  };
}

enum DiscountKind { amount, percent }

class Invoice {
  final String id;
  final String accountId;
  final String personId;
  final String prefix;

  /// Null for an estimate.
  final int? number;

  final DateTime issuedOn;
  final DateTime dueOn;
  final double discount;
  final DiscountKind discountKind;
  final double taxPercent;
  final String note;

  /// When it stopped being an estimate; null while it is one.
  final DateTime? issuedAt;

  final DateTime? cancelledAt;
  final String createdBy;
  final DateTime createdAt;
  final DateTime updatedAt;

  const Invoice({
    required this.id,
    required this.accountId,
    required this.personId,
    this.prefix = '',
    this.number,
    required this.issuedOn,
    required this.dueOn,
    this.discount = 0,
    this.discountKind = DiscountKind.amount,
    this.taxPercent = 0,
    this.note = '',
    this.issuedAt,
    this.cancelledAt,
    required this.createdBy,
    required this.createdAt,
    required this.updatedAt,
  });

  bool get issued => issuedAt != null;
  bool get cancelled => cancelledAt != null;
  bool get estimate => !issued;

  String get numberText => number == null ? 'Estimate' : '$prefix$number';

  Invoice copyWith({
    String? personId,
    DateTime? issuedOn,
    DateTime? dueOn,
    double? discount,
    DiscountKind? discountKind,
    double? taxPercent,
    String? note,
  }) => Invoice(
    id: id,
    accountId: accountId,
    personId: personId ?? this.personId,
    prefix: prefix,
    number: number,
    issuedOn: issuedOn ?? this.issuedOn,
    dueOn: dueOn ?? this.dueOn,
    discount: discount ?? this.discount,
    discountKind: discountKind ?? this.discountKind,
    taxPercent: taxPercent ?? this.taxPercent,
    note: note ?? this.note,
    issuedAt: issuedAt,
    cancelledAt: cancelledAt,
    createdBy: createdBy,
    createdAt: createdAt,
    updatedAt: DateTime.now(),
  );

  factory Invoice.fromRow(Map<String, Object?> r) => Invoice(
    id: r['id'] as String,
    accountId: r['account_id'] as String,
    personId: r['person_id'] as String,
    prefix: r['prefix'] as String? ?? '',
    number: (r['number'] as num?)?.toInt(),
    issuedOn: parseDay(r['issued_on'] as String?)!,
    dueOn: parseDay(r['due_on'] as String?)!,
    discount: _num(r['discount']),
    discountKind: r['discount_kind'] == 'percent' ? DiscountKind.percent : DiscountKind.amount,
    taxPercent: _num(r['tax_percent']),
    note: r['note'] as String? ?? '',
    issuedAt: r['issued_at'] == null ? null : fromIso(r['issued_at'] as String),
    cancelledAt: r['cancelled_at'] == null ? null : fromIso(r['cancelled_at'] as String),
    createdBy: r['created_by'] as String? ?? '',
    createdAt: fromIso(r['created_at'] as String),
    updatedAt: fromIso(r['updated_at'] as String),
  );

  Map<String, Object?> toRow() => {
    'id': id,
    'account_id': accountId,
    'person_id': personId,
    'prefix': prefix,
    'number': number,
    'issued_on': dayCode(issuedOn),
    'due_on': dayCode(dueOn),
    'discount': discount,
    'discount_kind': discountKind.name,
    'tax_percent': taxPercent,
    'note': note.trim(),
    'issued_at': issuedAt == null ? null : toIso(issuedAt!),
    'cancelled_at': cancelledAt == null ? null : toIso(cancelledAt!),
    'created_by': createdBy,
    'created_at': toIso(createdAt),
    'updated_at': toIso(updatedAt),
  };
}

class InvoiceLine {
  final String id;
  final String accountId;
  final String invoiceId;
  final String what;
  final double quantity;
  final double price;
  final int sortOrder;
  final DateTime createdAt;
  final DateTime updatedAt;

  const InvoiceLine({
    required this.id,
    required this.accountId,
    required this.invoiceId,
    required this.what,
    required this.quantity,
    required this.price,
    this.sortOrder = 0,
    required this.createdAt,
    required this.updatedAt,
  });

  factory InvoiceLine.fromRow(Map<String, Object?> r) => InvoiceLine(
    id: r['id'] as String,
    accountId: r['account_id'] as String,
    invoiceId: r['invoice_id'] as String,
    what: r['what'] as String,
    quantity: _num(r['quantity']),
    price: _num(r['price']),
    sortOrder: (r['sort_order'] as num?)?.toInt() ?? 0,
    createdAt: fromIso(r['created_at'] as String),
    updatedAt: fromIso(r['updated_at'] as String),
  );

  Map<String, Object?> toRow() => {
    'id': id,
    'account_id': accountId,
    'invoice_id': invoiceId,
    'what': what.trim(),
    'quantity': quantity,
    'price': price,
    'sort_order': sortOrder,
    'created_at': toIso(createdAt),
    'updated_at': toIso(updatedAt),
  };
}

class InvoicePayment {
  final String id;
  final String accountId;
  final String invoiceId;

  /// The same for every row of one payment that paid several invoices.
  final String receiptId;

  final double amount;
  final DateTime occurredAt;
  final PayMethod method;
  final String note;
  final String? entryId;
  final String createdBy;
  final DateTime createdAt;
  final DateTime updatedAt;

  const InvoicePayment({
    required this.id,
    required this.accountId,
    required this.invoiceId,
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

  factory InvoicePayment.fromRow(Map<String, Object?> r) => InvoicePayment(
    id: r['id'] as String,
    accountId: r['account_id'] as String,
    invoiceId: r['invoice_id'] as String,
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
    'invoice_id': invoiceId,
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
