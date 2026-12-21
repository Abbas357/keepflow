import 'models.dart';

double _num(Object? v) => (v as num? ?? 0).toDouble();

enum GroceryCategory {
  staples('Staples'),
  produce('Vegetables and fruit'),
  dairy('Dairy'),
  meat('Meat'),
  cleaning('Cleaning'),
  other('Other');

  final String label;
  const GroceryCategory(this.label);

  static GroceryCategory parse(String? v) => values.where((c) => c.name == v).firstOrNull ?? other;
}

/// The household's list: what is usually bought in a month.
class GroceryItem {
  final String id;
  final String accountId;
  final String name;
  final ShopUnit unit;

  /// For a month; 0 keeps it on the list without planning it.
  final double usual;

  final GroceryCategory category;
  final int sortOrder;

  /// A price typed by the person; a purchase after [pricedAt] is newer.
  final double price;

  final DateTime? pricedAt;
  final DateTime createdAt;
  final DateTime updatedAt;

  const GroceryItem({
    required this.id,
    required this.accountId,
    required this.name,
    this.unit = ShopUnit.piece,
    this.usual = 0,
    this.category = GroceryCategory.other,
    this.sortOrder = 0,
    this.price = 0,
    this.pricedAt,
    required this.createdAt,
    required this.updatedAt,
  });

  factory GroceryItem.fromRow(Map<String, Object?> r) => GroceryItem(
    id: r['id'] as String,
    accountId: r['account_id'] as String,
    name: r['name'] as String,
    unit: ShopUnit.parse(r['unit'] as String?),
    usual: _num(r['usual']),
    category: GroceryCategory.parse(r['category'] as String?),
    sortOrder: (r['sort_order'] as num?)?.toInt() ?? 0,
    price: _num(r['price']),
    pricedAt: r['priced_at'] == null ? null : fromIso(r['priced_at'] as String),
    createdAt: fromIso(r['created_at'] as String),
    updatedAt: fromIso(r['updated_at'] as String),
  );

  Map<String, Object?> toRow() => {
    'id': id,
    'account_id': accountId,
    'name': name.trim(),
    'unit': unit.name,
    'usual': usual,
    'category': category.name,
    'sort_order': sortOrder,
    'price': price,
    'priced_at': pricedAt == null ? null : toIso(pricedAt!),
    'created_at': toIso(createdAt),
    'updated_at': toIso(updatedAt),
  };
}

class GroceryMonth {
  final String id;
  final String accountId;

  /// The 1st of the month.
  final DateTime month;

  final double budget;
  final DateTime createdAt;
  final DateTime updatedAt;

  const GroceryMonth({
    required this.id,
    required this.accountId,
    required this.month,
    this.budget = 0,
    required this.createdAt,
    required this.updatedAt,
  });

  factory GroceryMonth.fromRow(Map<String, Object?> r) => GroceryMonth(
    id: r['id'] as String,
    accountId: r['account_id'] as String,
    month: parseDay(r['month'] as String?)!,
    budget: _num(r['budget']),
    createdAt: fromIso(r['created_at'] as String),
    updatedAt: fromIso(r['updated_at'] as String),
  );

  Map<String, Object?> toRow() => {
    'id': id,
    'account_id': accountId,
    'month': dayCode(month),
    'budget': budget,
    'created_at': toIso(createdAt),
    'updated_at': toIso(updatedAt),
  };
}

/// One thing on a month's list. [name], [unit] and [category] are kept for a one-off, and for an item that was removed later.
class GroceryLine {
  final String id;
  final String accountId;
  final String monthId;

  /// Null for something on this month's list only.
  final String? itemId;

  final String name;
  final ShopUnit unit;
  final GroceryCategory category;

  /// 0 for something bought that was not on the list.
  final double planned;

  /// The latest price when it was planned.
  final double price;

  final DateTime createdAt;
  final DateTime updatedAt;

  const GroceryLine({
    required this.id,
    required this.accountId,
    required this.monthId,
    this.itemId,
    required this.name,
    this.unit = ShopUnit.piece,
    this.category = GroceryCategory.other,
    this.planned = 0,
    this.price = 0,
    required this.createdAt,
    required this.updatedAt,
  });

  factory GroceryLine.fromRow(Map<String, Object?> r) => GroceryLine(
    id: r['id'] as String,
    accountId: r['account_id'] as String,
    monthId: r['month_id'] as String,
    itemId: r['item_id'] as String?,
    name: r['name'] as String? ?? '',
    unit: ShopUnit.parse(r['unit'] as String?),
    category: GroceryCategory.parse(r['category'] as String?),
    planned: _num(r['planned']),
    price: _num(r['price']),
    createdAt: fromIso(r['created_at'] as String),
    updatedAt: fromIso(r['updated_at'] as String),
  );

  Map<String, Object?> toRow() => {
    'id': id,
    'account_id': accountId,
    'month_id': monthId,
    'item_id': itemId,
    'name': name.trim(),
    'unit': unit.name,
    'category': category.name,
    'planned': planned,
    'price': price,
    'created_at': toIso(createdAt),
    'updated_at': toIso(updatedAt),
  };
}

class GroceryPurchase {
  final String id;
  final String accountId;
  final String lineId;

  /// The same for everything bought on one trip, which writes at most one Cash Out line.
  final String tripId;

  final double quantity;

  /// For one unit.
  final double price;

  final DateTime boughtOn;
  final String shop;
  final String? entryId;
  final String createdBy;
  final DateTime createdAt;
  final DateTime updatedAt;

  const GroceryPurchase({
    required this.id,
    required this.accountId,
    required this.lineId,
    required this.tripId,
    required this.quantity,
    required this.price,
    required this.boughtOn,
    this.shop = '',
    this.entryId,
    required this.createdBy,
    required this.createdAt,
    required this.updatedAt,
  });

  /// In whole cents, as the total is counted.
  int get cents => (quantity * price * 100).round();

  double get amount => cents / 100;

  factory GroceryPurchase.fromRow(Map<String, Object?> r) => GroceryPurchase(
    id: r['id'] as String,
    accountId: r['account_id'] as String,
    lineId: r['line_id'] as String,
    tripId: r['trip_id'] as String,
    quantity: _num(r['quantity']),
    price: _num(r['price']),
    boughtOn: parseDay(r['bought_on'] as String?)!,
    shop: r['shop'] as String? ?? '',
    entryId: r['entry_id'] as String?,
    createdBy: r['created_by'] as String? ?? '',
    createdAt: fromIso(r['created_at'] as String),
    updatedAt: fromIso(r['updated_at'] as String),
  );

  Map<String, Object?> toRow() => {
    'id': id,
    'account_id': accountId,
    'line_id': lineId,
    'trip_id': tripId,
    'quantity': quantity,
    'price': price,
    'bought_on': dayCode(boughtOn),
    'shop': shop.trim(),
    'entry_id': entryId,
    'created_by': createdBy,
    'created_at': toIso(createdAt),
    'updated_at': toIso(updatedAt),
  };
}
