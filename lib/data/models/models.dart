enum AccountRole {
  owner,
  editor,
  viewer;

  bool get canEdit => this != AccountRole.viewer;
  bool get canManage => this == AccountRole.owner;

  String get label => switch (this) {
    AccountRole.owner => 'Owner',
    AccountRole.editor => 'Can edit',
    AccountRole.viewer => 'View only',
  };

  static AccountRole parse(String? v) =>
      AccountRole.values.firstWhere((r) => r.name == v, orElse: () => owner);
}

/// UTC ISO-8601 text: the same shape works in SQLite and in Postgres `timestamptz`.
String isoNow() => DateTime.now().toUtc().toIso8601String();
String toIso(DateTime d) => d.toUtc().toIso8601String();
DateTime fromIso(String s) => DateTime.parse(s).toLocal();

/// A top category: a tile on Home, and the thing that is shared.
class Account {
  final String id;
  final String name;
  final String ownerId;
  final String? icon;
  final String? color;

  /// This person's role in it; the cloud keeps the roles in `account_members`.
  final AccountRole role;
  final bool isShared;

  /// The order on Home, this device's own.
  final int sortOrder;
  final DateTime createdAt;
  final DateTime updatedAt;
  final DateTime? trashedAt;

  const Account({
    required this.id,
    required this.name,
    required this.ownerId,
    this.icon,
    this.color,
    this.role = AccountRole.owner,
    this.isShared = false,
    this.sortOrder = 0,
    required this.createdAt,
    required this.updatedAt,
    this.trashedAt,
  });

  bool get canEdit => role.canEdit;
  bool get canManage => role.canManage;

  /// Shared by its owner, or shared with this person by someone else.
  bool get sharedLook => isShared || role != AccountRole.owner;

  factory Account.fromRow(Map<String, Object?> r) => Account(
    id: r['id'] as String,
    name: r['name'] as String,
    ownerId: r['owner_id'] as String,
    icon: r['icon'] as String?,
    color: r['color'] as String?,
    role: AccountRole.parse(r['role'] as String?),
    isShared: (r['is_shared'] as int? ?? 0) == 1,
    sortOrder: r['sort_order'] as int? ?? 0,
    createdAt: fromIso(r['created_at'] as String),
    updatedAt: fromIso(r['updated_at'] as String),
    trashedAt: r['trashed_at'] == null ? null : fromIso(r['trashed_at'] as String),
  );

  Map<String, Object?> toRow() => {
    'id': id,
    'name': name,
    'owner_id': ownerId,
    'icon': icon,
    'color': color,
    'role': role.name,
    'is_shared': isShared ? 1 : 0,
    'sort_order': sortOrder,
    'created_at': toIso(createdAt),
    'updated_at': toIso(updatedAt),
    'trashed_at': trashedAt == null ? null : toIso(trashedAt!),
  };
}

/// A sub-category, inside one account. [parentId] is empty for one that sits directly in the top category.
class Category {
  final String id;
  final String accountId;
  final String? parentId;
  final String name;
  final String? icon;
  final String? color;
  final double position;
  final DateTime createdAt;
  final DateTime updatedAt;
  final DateTime? trashedAt;

  const Category({
    required this.id,
    required this.accountId,
    this.parentId,
    required this.name,
    this.icon,
    this.color,
    required this.position,
    required this.createdAt,
    required this.updatedAt,
    this.trashedAt,
  });

  factory Category.fromRow(Map<String, Object?> r) => Category(
    id: r['id'] as String,
    accountId: r['account_id'] as String,
    parentId: r['parent_id'] as String?,
    name: r['name'] as String,
    icon: r['icon'] as String?,
    color: r['color'] as String?,
    position: (r['position'] as num).toDouble(),
    createdAt: fromIso(r['created_at'] as String),
    updatedAt: fromIso(r['updated_at'] as String),
    trashedAt: r['trashed_at'] == null ? null : fromIso(r['trashed_at'] as String),
  );

  Map<String, Object?> toRow() => {
    'id': id,
    'account_id': accountId,
    'parent_id': parentId,
    'name': name,
    'icon': icon,
    'color': color,
    'position': position,
    'created_at': toIso(createdAt),
    'updated_at': toIso(updatedAt),
    'trashed_at': trashedAt == null ? null : toIso(trashedAt!),
  };
}

/// Where a sub-category or a note sits. Home is the place above every account.
class Place {
  final String? accountId;

  /// Empty for the top category itself.
  final String? categoryId;

  const Place.home() : accountId = null, categoryId = null;
  const Place.top(String this.accountId) : categoryId = null;
  const Place.sub(String this.accountId, String this.categoryId);

  bool get isHome => accountId == null;
  bool get isTop => accountId != null && categoryId == null;

  @override
  bool operator ==(Object other) =>
      other is Place && other.accountId == accountId && other.categoryId == categoryId;

  @override
  int get hashCode => Object.hash(accountId, categoryId);

  @override
  String toString() => isHome ? 'Home' : '$accountId/${categoryId ?? ''}';
}

/// Only after accepting an invite does a person see the category.
enum MemberStatus {
  active,
  pending,
  declined;

  static MemberStatus parse(String? v) =>
      MemberStatus.values.firstWhere((s) => s.name == v, orElse: () => active);
}

class AccountMember {
  final String id;
  final String accountId;

  /// Until the person accepts: `email:<address>`.
  final String userId;
  final String displayName;
  final String email;
  final AccountRole role;
  final MemberStatus status;
  final DateTime joinedAt;

  const AccountMember({
    required this.id,
    required this.accountId,
    required this.userId,
    required this.displayName,
    this.email = '',
    required this.role,
    this.status = MemberStatus.active,
    required this.joinedAt,
  });

  bool get isPending => status == MemberStatus.pending;

  String get label => displayName.isNotEmpty ? displayName : email;

  factory AccountMember.fromRow(Map<String, Object?> r) => AccountMember(
    id: r['id'] as String,
    accountId: r['account_id'] as String,
    userId: r['user_id'] as String,
    displayName: (r['display_name'] as String?) ?? '',
    email: (r['email'] as String?) ?? '',
    role: AccountRole.parse(r['role'] as String?),
    status: MemberStatus.parse(r['status'] as String?),
    joinedAt: fromIso(r['joined_at'] as String),
  );

  Map<String, Object?> toRow() => {
    'id': id,
    'account_id': accountId,
    'user_id': userId,
    'display_name': displayName,
    'email': email,
    'role': role.name,
    'status': status.name,
    'joined_at': toIso(joinedAt),
  };
}
