import 'models.dart';

enum ShopUnit {
  piece('Piece', 'pc'),
  kg('Kilogram', 'kg'),
  litre('Litre', 'L'),
  pack('Pack', 'pack');

  final String label;
  final String short;
  const ShopUnit(this.label, this.short);

  bool get loose => this == kg || this == litre;

  static ShopUnit parse(String? v) => values.where((u) => u.name == v).firstOrNull ?? piece;
}

/// Credit is not a method: it is what was left unpaid.
enum PayMethod {
  cash('Cash'),
  card('Card'),
  bank('Bank transfer'),
  wallet('Mobile wallet');

  final String label;
  const PayMethod(this.label);

  static PayMethod parse(String? v) => values.where((m) => m.name == v).firstOrNull ?? cash;
}

String qtyText(double q) {
  final r = (q * 1000).roundToDouble() / 1000;
  return r == r.roundToDouble() ? r.toInt().toString() : r.toString();
}

double _num(Object? v) => (v as num? ?? 0).toDouble();

class ShopDetails {
  final String accountId;
  final String address;
  final String phone;

  final String footer;

  const ShopDetails({required this.accountId, this.address = '', this.phone = '', this.footer = ''});

  factory ShopDetails.fromRow(Map<String, Object?> r) => ShopDetails(
    accountId: r['account_id'] as String,
    address: (r['address'] as String?) ?? '',
    phone: (r['phone'] as String?) ?? '',
    footer: (r['footer'] as String?) ?? '',
  );
}

class ShopCategory {
  final String id;
  final String accountId;
  final String name;
  final int color;
  final int sortOrder;

  const ShopCategory({
    required this.id,
    required this.accountId,
    required this.name,
    required this.color,
    this.sortOrder = 0,
  });

  ShopCategory copyWith({String? name, int? color, int? sortOrder}) => ShopCategory(
    id: id,
    accountId: accountId,
    name: name ?? this.name,
    color: color ?? this.color,
    sortOrder: sortOrder ?? this.sortOrder,
  );

  factory ShopCategory.fromRow(Map<String, Object?> r) => ShopCategory(
    id: r['id'] as String,
    accountId: r['account_id'] as String,
    name: r['name'] as String,
    color: (r['color'] as num).toInt(),
    sortOrder: (r['sort_order'] as num? ?? 0).toInt(),
  );

  Map<String, Object?> toRow() => {
    'id': id,
    'account_id': accountId,
    'name': name.trim(),
    'color': color,
    'sort_order': sortOrder,
  };
}

class ShopProduct {
  final String id;
  final String accountId;
  final String? categoryId;
  final String name;
  final String barcode;
  final ShopUnit unit;
  final double price;
  final double cost;

  final double wholesale;
  final double minStock;

  final String? photo;

  const ShopProduct({
    required this.id,
    required this.accountId,
    this.categoryId,
    required this.name,
    this.barcode = '',
    this.unit = ShopUnit.piece,
    required this.price,
    this.cost = 0,
    this.wholesale = 0,
    this.minStock = 0,
    this.photo,
  });

  double priceFor({required bool wholesale}) => wholesale && this.wholesale > 0 ? this.wholesale : price;

  ShopProduct copyWith({
    String? categoryId,
    bool clearCategory = false,
    String? name,
    String? barcode,
    ShopUnit? unit,
    double? price,
    double? cost,
    double? wholesale,
    double? minStock,
    String? photo,
    bool clearPhoto = false,
  }) => ShopProduct(
    id: id,
    accountId: accountId,
    categoryId: clearCategory ? null : (categoryId ?? this.categoryId),
    name: name ?? this.name,
    barcode: barcode ?? this.barcode,
    unit: unit ?? this.unit,
    price: price ?? this.price,
    cost: cost ?? this.cost,
    wholesale: wholesale ?? this.wholesale,
    minStock: minStock ?? this.minStock,
    photo: clearPhoto ? null : (photo ?? this.photo),
  );

  factory ShopProduct.fromRow(Map<String, Object?> r) => ShopProduct(
    id: r['id'] as String,
    accountId: r['account_id'] as String,
    categoryId: r['category_id'] as String?,
    name: r['name'] as String,
    barcode: (r['barcode'] as String?) ?? '',
    unit: ShopUnit.parse(r['unit'] as String?),
    price: _num(r['price']),
    cost: _num(r['cost']),
    wholesale: _num(r['wholesale']),
    minStock: _num(r['min_stock']),
    photo: r['photo'] as String?,
  );

  Map<String, Object?> toRow() => {
    'id': id,
    'account_id': accountId,
    'category_id': categoryId,
    'name': name.trim(),
    'barcode': barcode.trim(),
    'unit': unit.name,
    'price': price,
    'cost': cost,
    'wholesale': wholesale,
    'min_stock': minStock,
    'photo': photo,
  };
}

class SaleLine {
  final String id;
  final String saleId;

  final String? productId;
  final String? categoryId;
  final String name;
  final ShopUnit unit;
  final double quantity;
  final double price;
  final double cost;

  const SaleLine({
    required this.id,
    required this.saleId,
    this.productId,
    this.categoryId,
    required this.name,
    this.unit = ShopUnit.piece,
    required this.quantity,
    required this.price,
    this.cost = 0,
  });

  double get total => quantity * price;

  factory SaleLine.fromRow(Map<String, Object?> r) => SaleLine(
    id: r['id'] as String,
    saleId: r['sale_id'] as String,
    productId: r['product_id'] as String?,
    categoryId: r['category_id'] as String?,
    name: r['name'] as String,
    unit: ShopUnit.parse(r['unit'] as String?),
    quantity: _num(r['quantity']),
    price: _num(r['price']),
    cost: _num(r['cost']),
  );

  Map<String, Object?> toRow(String accountId) => {
    'id': id,
    'account_id': accountId,
    'sale_id': saleId,
    'product_id': productId,
    'category_id': categoryId,
    'name': name,
    'unit': unit.name,
    'quantity': quantity,
    'price': price,
    'cost': cost,
  };
}

class ShopSale {
  final String id;
  final String accountId;

  /// Counts up in each shop; two devices offline can give the same number.
  final int number;
  final String? customerId;
  final double subtotal;
  final double discount;
  final double total;

  final double paid;

  final double received;
  final PayMethod method;
  final DateTime? dueOn;
  final String note;
  final String? entryId;
  final DateTime occurredAt;
  final String createdBy;
  final List<SaleLine> lines;

  final List<StockMove> returns;

  const ShopSale({
    required this.id,
    required this.accountId,
    required this.number,
    this.customerId,
    required this.subtotal,
    this.discount = 0,
    required this.total,
    required this.paid,
    this.received = 0,
    this.method = PayMethod.cash,
    this.dueOn,
    this.note = '',
    this.entryId,
    required this.occurredAt,
    required this.createdBy,
    this.lines = const [],
    this.returns = const [],
  });

  double get owed => total - paid;
  bool get onCredit => owed >= 0.005;
  double get change => received > paid ? received - paid : 0;
  double get cost => lines.fold(0, (s, l) => s + l.cost * l.quantity);
  double get refunded => returns.fold(0, (s, m) => s + m.refund);
  double get returnedCost => returns.fold(0, (s, m) => s + m.cost * m.quantity);
  double returnedOf(String lineId) => returns.where((m) => m.lineId == lineId).fold(0, (s, m) => s + m.quantity);

  String get payLabel {
    if (paid < 0.005 && onCredit) return 'Credit';
    return onCredit ? '${method.label} and credit' : method.label;
  }

  ShopSale withDetail(List<SaleLine> lines, List<StockMove> returns) => ShopSale(
    id: id,
    accountId: accountId,
    number: number,
    customerId: customerId,
    subtotal: subtotal,
    discount: discount,
    total: total,
    paid: paid,
    received: received,
    method: method,
    dueOn: dueOn,
    note: note,
    entryId: entryId,
    occurredAt: occurredAt,
    createdBy: createdBy,
    lines: lines,
    returns: returns,
  );

  factory ShopSale.fromRow(Map<String, Object?> r) => ShopSale(
    id: r['id'] as String,
    accountId: r['account_id'] as String,
    number: (r['number'] as num).toInt(),
    customerId: r['customer_id'] as String?,
    subtotal: _num(r['subtotal']),
    discount: _num(r['discount']),
    total: _num(r['total']),
    paid: _num(r['paid']),
    received: _num(r['received']),
    method: PayMethod.parse(r['method'] as String?),
    dueOn: parseDay(r['due_on'] as String?),
    note: (r['note'] as String?) ?? '',
    entryId: r['entry_id'] as String?,
    occurredAt: fromIso(r['occurred_at'] as String),
    createdBy: r['created_by'] as String,
  );

  Map<String, Object?> toRow() => {
    'id': id,
    'account_id': accountId,
    'number': number,
    'customer_id': customerId,
    'subtotal': subtotal,
    'discount': discount,
    'total': total,
    'paid': paid,
    'received': received,
    'method': method.name,
    'due_on': dueOn == null ? null : dayCode(dueOn!),
    'note': note.trim(),
    'entry_id': entryId,
    'occurred_at': toIso(occurredAt),
    'created_by': createdBy,
  };
}

enum StockKind {
  opening('Opening stock'),
  restock('Restock'),
  correction('Correction'),
  returned('Returned');

  final String label;
  const StockKind(this.label);

  String get code => this == returned ? 'return' : name;

  static StockKind parse(String v) =>
      v == 'return' ? returned : values.firstWhere((k) => k.name == v, orElse: () => correction);
}

class StockMove {
  final String id;
  final String accountId;
  final String productId;
  final StockKind kind;

  /// Above zero adds stock, below zero takes it away.
  final double quantity;

  final double cost;
  final String? purchaseId;

  final String? saleId;
  final String? lineId;

  final double refund;
  final double credited;
  final String? entryId;
  final String reason;
  final DateTime? expiryOn;
  final DateTime occurredAt;
  final String createdBy;

  const StockMove({
    required this.id,
    required this.accountId,
    required this.productId,
    required this.kind,
    required this.quantity,
    this.cost = 0,
    this.purchaseId,
    this.saleId,
    this.lineId,
    this.refund = 0,
    this.credited = 0,
    this.entryId,
    this.reason = '',
    this.expiryOn,
    required this.occurredAt,
    required this.createdBy,
  });

  factory StockMove.fromRow(Map<String, Object?> r) => StockMove(
    id: r['id'] as String,
    accountId: r['account_id'] as String,
    productId: r['product_id'] as String,
    kind: StockKind.parse(r['kind'] as String),
    quantity: _num(r['quantity']),
    cost: _num(r['cost']),
    purchaseId: r['purchase_id'] as String?,
    saleId: r['sale_id'] as String?,
    lineId: r['line_id'] as String?,
    refund: _num(r['refund']),
    credited: _num(r['credited']),
    entryId: r['entry_id'] as String?,
    reason: (r['reason'] as String?) ?? '',
    expiryOn: parseDay(r['expiry_on'] as String?),
    occurredAt: fromIso(r['occurred_at'] as String),
    createdBy: r['created_by'] as String,
  );

  Map<String, Object?> toRow() => {
    'id': id,
    'account_id': accountId,
    'product_id': productId,
    'kind': kind.code,
    'quantity': quantity,
    'cost': cost,
    'purchase_id': purchaseId,
    'sale_id': saleId,
    'line_id': lineId,
    'refund': refund,
    'credited': credited,
    'entry_id': entryId,
    'reason': reason.trim(),
    'expiry_on': expiryOn == null ? null : dayCode(expiryOn!),
    'occurred_at': toIso(occurredAt),
    'created_by': createdBy,
  };
}

class ShopPurchase {
  final String id;
  final String accountId;
  final String? supplierId;
  final double total;
  final double paid;
  final PayMethod method;
  final String note;
  final String? entryId;
  final DateTime occurredAt;
  final String createdBy;

  const ShopPurchase({
    required this.id,
    required this.accountId,
    this.supplierId,
    required this.total,
    required this.paid,
    this.method = PayMethod.cash,
    this.note = '',
    this.entryId,
    required this.occurredAt,
    required this.createdBy,
  });

  double get owed => total - paid;

  factory ShopPurchase.fromRow(Map<String, Object?> r) => ShopPurchase(
    id: r['id'] as String,
    accountId: r['account_id'] as String,
    supplierId: r['supplier_id'] as String?,
    total: _num(r['total']),
    paid: _num(r['paid']),
    method: PayMethod.parse(r['method'] as String?),
    note: (r['note'] as String?) ?? '',
    entryId: r['entry_id'] as String?,
    occurredAt: fromIso(r['occurred_at'] as String),
    createdBy: r['created_by'] as String,
  );

  Map<String, Object?> toRow() => {
    'id': id,
    'account_id': accountId,
    'supplier_id': supplierId,
    'total': total,
    'paid': paid,
    'method': method.name,
    'note': note.trim(),
    'entry_id': entryId,
    'occurred_at': toIso(occurredAt),
    'created_by': createdBy,
  };
}

class ShopPayment {
  final String id;
  final String accountId;
  final String personId;
  final EntryType type;
  final PayMethod method;
  final double amount;
  final String note;
  final String? entryId;
  final DateTime occurredAt;
  final String createdBy;

  const ShopPayment({
    required this.id,
    required this.accountId,
    required this.personId,
    required this.type,
    this.method = PayMethod.cash,
    required this.amount,
    this.note = '',
    this.entryId,
    required this.occurredAt,
    required this.createdBy,
  });

  bool get isIn => type.isIn;

  factory ShopPayment.fromRow(Map<String, Object?> r) => ShopPayment(
    id: r['id'] as String,
    accountId: r['account_id'] as String,
    personId: r['person_id'] as String,
    type: EntryType.parse(r['type'] as String),
    method: PayMethod.parse(r['method'] as String?),
    amount: _num(r['amount']),
    note: (r['note'] as String?) ?? '',
    entryId: r['entry_id'] as String?,
    occurredAt: fromIso(r['occurred_at'] as String),
    createdBy: r['created_by'] as String,
  );

  Map<String, Object?> toRow() => {
    'id': id,
    'account_id': accountId,
    'person_id': personId,
    'type': type.code,
    'method': method.name,
    'amount': amount,
    'note': note.trim(),
    'entry_id': entryId,
    'occurred_at': toIso(occurredAt),
    'created_by': createdBy,
  };
}

class ShopShift {
  final String id;
  final String accountId;
  final DateTime openedAt;
  final double opening;
  final DateTime? closedAt;
  final double? counted;
  final double? expected;
  final String note;
  final String createdBy;

  const ShopShift({
    required this.id,
    required this.accountId,
    required this.openedAt,
    this.opening = 0,
    this.closedAt,
    this.counted,
    this.expected,
    this.note = '',
    required this.createdBy,
  });

  bool get isOpen => closedAt == null;

  /// Counted less expected: above zero the till has more than it should.
  double? get difference => counted == null || expected == null ? null : counted! - expected!;

  factory ShopShift.fromRow(Map<String, Object?> r) => ShopShift(
    id: r['id'] as String,
    accountId: r['account_id'] as String,
    openedAt: fromIso(r['opened_at'] as String),
    opening: _num(r['opening']),
    closedAt: r['closed_at'] == null ? null : fromIso(r['closed_at'] as String),
    counted: (r['counted'] as num?)?.toDouble(),
    expected: (r['expected'] as num?)?.toDouble(),
    note: (r['note'] as String?) ?? '',
    createdBy: r['created_by'] as String,
  );

  Map<String, Object?> toRow() => {
    'id': id,
    'account_id': accountId,
    'opened_at': toIso(openedAt),
    'opening': opening,
    'closed_at': closedAt == null ? null : toIso(closedAt!),
    'counted': counted,
    'expected': expected,
    'note': note.trim(),
    'created_by': createdBy,
  };
}
