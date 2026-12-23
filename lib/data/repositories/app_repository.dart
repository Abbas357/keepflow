import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:uuid/uuid.dart';

import '../db/app_database.dart';
import '../models/models.dart';
import 'move_repository.dart';
import 'note_repository.dart';
import 'version_repository.dart';

/// A random id until the person signs in, when it becomes their Supabase user id.
class Actor {
  final String id;
  final String name;
  const Actor(this.id, this.name);
}

/// Every write here is local; the outbox triggers queue it for the cloud.
class AppRepository {
  final Database db;
  Actor actor;

  AppRepository(this.db, this.actor);

  static const _uuid = Uuid();
  static String newId() => _uuid.v4();

  static int _firstInt(List<Map<String, Object?>> rows) =>
      rows.isEmpty ? 0 : (rows.first.values.first as num? ?? 0).toInt();

  /// Every top category not deleted for good, the trashed ones too, in Home's order.
  Future<List<Account>> accounts() async {
    final rows = await db.query('accounts', where: 'deleted_at IS NULL', orderBy: 'sort_order, created_at, id');
    return rows.map(Account.fromRow).toList();
  }

  /// Every top category this device has had, those gone for good too: none means a new person.
  Future<int> accountCount() async => _firstInt(await db.rawQuery('SELECT COUNT(*) FROM accounts'));

  Future<Account> createAccount(String name, {String? icon, String? color, String? id}) async {
    final now = DateTime.now();
    final last = _firstInt(await db.rawQuery('SELECT MAX(sort_order) FROM accounts'));
    final account = Account(
      id: id ?? newId(),
      name: name.trim(),
      ownerId: actor.id,
      icon: icon,
      color: color,
      sortOrder: last + 1,
      createdAt: now,
      updatedAt: now,
    );
    await db.transaction((txn) async {
      await txn.insert('accounts', account.toRow());
      await txn.insert(
        'account_members',
        AccountMember(
          id: newId(),
          accountId: account.id,
          userId: actor.id,
          displayName: actor.name,
          role: AccountRole.owner,
          joinedAt: now,
        ).toRow(),
      );
    });
    return account;
  }

  Future<void> updateAccount(String id, {required String name, String? icon, String? color}) =>
      db.update(
        'accounts',
        {'name': name.trim(), 'icon': icon, 'color': color, 'updated_at': isoNow()},
        where: 'id = ?',
        whereArgs: [id],
      );

  /// This device's own order of the tiles on Home: it is not sent to the cloud.
  Future<void> orderAccounts(List<String> ids) async {
    final batch = db.batch();
    for (final (i, id) in ids.indexed) {
      batch.update('accounts', {'sort_order': i}, where: 'id = ?', whereArgs: [id]);
    }
    await batch.commit(noResult: true);
  }

  /// Into the trash, with everything in it; [at] null brings it back.
  Future<void> trashAccount(String id, DateTime? at) => db.update(
    'accounts',
    {'trashed_at': at == null ? null : toIso(at), 'updated_at': isoNow()},
    where: 'id = ?',
    whereArgs: [id],
  );

  /// Every sub-category not deleted for good, the trashed ones too.
  Future<List<Category>> categories() async {
    final rows = await db.query('categories', where: 'deleted_at IS NULL');
    return rows.map(Category.fromRow).toList();
  }

  Future<Category> createCategory(
    Place parent, {
    required String name,
    String? icon,
    String? color,
    required double position,
    String? id,
  }) async {
    final now = DateTime.now();
    final category = Category(
      id: id ?? newId(),
      accountId: parent.accountId!,
      parentId: parent.categoryId,
      name: name.trim(),
      icon: icon,
      color: color,
      position: position,
      createdAt: now,
      updatedAt: now,
    );
    await db.insert('categories', category.toRow());
    return category;
  }

  Future<void> updateCategory(String id, {required String name, String? icon, String? color}) => db.update(
    'categories',
    {'name': name.trim(), 'icon': icon, 'color': color, 'updated_at': isoNow()},
    where: 'id = ?',
    whereArgs: [id],
  );

  Future<void> placeCategories(Map<String, double> positions) async {
    final now = isoNow();
    await db.transaction((txn) async {
      for (final MapEntry(key: id, value: position) in positions.entries) {
        await txn.update('categories', {'position': position, 'updated_at': now}, where: 'id = ?', whereArgs: [id]);
      }
    });
  }

  /// Into another parent ([parentId] null: directly in the top category), last there. Only this row changes: what is
  /// in it goes with it.
  Future<void> moveCategory(String id, String? parentId, double position) => db.update(
    'categories',
    {'parent_id': parentId, 'position': position, 'updated_at': isoNow()},
    where: 'id = ?',
    whereArgs: [id],
  );

  /// Out of a loop of parents, directly into the top category.
  Future<void> categoriesToTop(Iterable<String> ids) async {
    final now = isoNow();
    final batch = db.batch();
    for (final id in ids) {
      batch.update('categories', {'parent_id': null, 'updated_at': now}, where: 'id = ?', whereArgs: [id]);
    }
    await batch.commit(noResult: true);
  }

  /// Only this row changes: what is under it hides with it and comes back with it.
  Future<void> trashCategory(String id, DateTime? at) => db.update(
    'categories',
    {'trashed_at': at == null ? null : toIso(at), 'updated_at': isoNow()},
    where: 'id = ?',
    whereArgs: [id],
  );

  /// Out of the trash; [toTop] when the category it sat in is gone, so it sits directly in its top category.
  Future<void> untrashCategory(String id, {bool toTop = false}) => db.update(
    'categories',
    {'trashed_at': null, if (toTop) 'parent_id': null, 'updated_at': isoNow()},
    where: 'id = ?',
    whereArgs: [id],
  );

  Future<List<AccountMember>> members(String accountId) async {
    final rows = await db.query(
      'account_members',
      where: 'account_id = ?',
      whereArgs: [accountId],
      orderBy: 'joined_at',
    );
    return rows.map(AccountMember.fromRow).toList();
  }

  /// The people of every category who are in it now.
  Future<List<AccountMember>> allMembers() async => [
    for (final r in await db.query('account_members', where: 'status = ?', whereArgs: [MemberStatus.active.name]))
      AccountMember.fromRow(r),
  ];

  /// Notes and sub-categories of [accounts] that sit in a category gone for good before [since] go directly into
  /// their top category. True when there were some.
  Future<bool> bringHome(List<String> accounts, DateTime since) async {
    if (accounts.isEmpty) return false;
    final now = isoNow();
    final marks = List.filled(accounts.length, '?').join(', ');
    final gone = 'account_id IN ($marks) AND deleted_at IS NULL';
    // One that is moving to another top category is gone on this device only, until the cloud has the move.
    const before =
        "(SELECT id FROM categories WHERE deleted_at < ? AND id NOT IN (SELECT old_id FROM moves WHERE kind = 'category'))";
    return db.transaction((txn) async {
      final notes = await txn.rawUpdate(
        'UPDATE notes SET category_id = NULL, updated_at = ${NoteRepository.bump} WHERE $gone AND category_id IN $before',
        [now, now, ...accounts, toIso(since)],
      );
      final categories = await txn.rawUpdate(
        'UPDATE categories SET parent_id = NULL, updated_at = ? WHERE $gone AND parent_id IN $before',
        [now, ...accounts, toIso(since)],
      );
      return notes + categories > 0;
    });
  }

  Future<void> inviteByEmail({
    required String accountId,
    required String email,
    required AccountRole role,
  }) async {
    final address = email.trim().toLowerCase();
    await db.transaction((txn) async {
      final existing = await txn.query(
        'account_members',
        where: 'account_id = ? AND lower(email) = ?',
        whereArgs: [accountId, address],
      );
      if (existing.isEmpty) {
        await txn.insert(
          'account_members',
          AccountMember(
            id: newId(),
            accountId: accountId,
            userId: 'email:$address',
            displayName: '',
            email: address,
            role: role,
            status: MemberStatus.pending,
            joinedAt: DateTime.now(),
          ).toRow(),
        );
      } else {
        final m = AccountMember.fromRow(existing.first);
        await txn.update(
          'account_members',
          {
            'role': role.name,
            if (m.status == MemberStatus.declined) 'status': MemberStatus.pending.name,
          },
          where: 'id = ?',
          whereArgs: [m.id],
        );
      }
      await txn.update(
        'accounts',
        {'is_shared': 1, 'updated_at': isoNow()},
        where: 'id = ?',
        whereArgs: [accountId],
      );
    });
  }

  Future<void> setMemberRole(String memberId, AccountRole role) =>
      db.update('account_members', {'role': role.name}, where: 'id = ?', whereArgs: [memberId]);

  Future<void> removeMember(AccountMember m) async {
    await db.transaction((txn) async {
      await txn.delete('account_members', where: 'id = ?', whereArgs: [m.id]);
      final left = _firstInt(
        await txn.rawQuery(
          "SELECT COUNT(*) FROM account_members WHERE account_id = ? AND role != 'owner'",
          [m.accountId],
        ),
      );
      if (left == 0) {
        await txn.update(
          'accounts',
          {'is_shared': 0, 'updated_at': isoNow()},
          where: 'id = ?',
          whereArgs: [m.accountId],
        );
      }
    });
  }

  /// Parents first. A backup made before a table existed has no rows for it, and still restores.
  static const backupTables = [
    'accounts',
    'account_members',
    'categories',
    'notes',
    'note_blocks',
    'reminders',
    'note_files',
    'note_versions',
    'activity',
  ];

  /// Rows of these are judged by their stamp in the cloud (0002_notes.sql), so restored ones are stamped now and win.
  static const _stampedTables = {'notes', 'note_blocks', 'reminders', 'note_files'};

  /// Files still to be copied for a move, and from where: an extra in a backup made meanwhile, or the note there
  /// would never get them.
  static const _copies = 'file_copies';

  Future<Map<String, List<Map<String, Object?>>>> dump() async => {
    for (final t in backupTables) t: t == 'note_versions' ? await VersionRepository.rows(db) : await db.query(t),
    if (await db.query(_copies, where: 'path IS NOT NULL') case final rows when rows.isNotEmpty) _copies: rows,
  };

  Future<void> restore(Map<String, List<Map<String, Object?>>> data) async {
    await db.transaction((txn) async {
      // Not file_copies: a file the backup knows may still be waiting for its bytes here.
      for (final t in ['moves', 'note_seen', ...backupTables.reversed]) {
        await txn.delete(t);
      }
      for (final t in backupTables) {
        final columns = {for (final r in await txn.rawQuery('PRAGMA table_info($t)')) r['name'] as String};
        final batch = txn.batch();
        final now = isoNow();
        for (final row in data[t] ?? const <Map<String, Object?>>[]) {
          // A column a newer version added is left out here rather than refusing the whole file.
          batch.insert(t, {
            for (final e in row.entries) if (columns.contains(e.key)) e.key: e.value,
            if (_stampedTables.contains(t)) 'updated_at': now,
            // The file says that it is private: a later choice in the cloud does not show its words again.
            if (t == 'notes' && row['private'] == 1) 'private_at': now,
            // A backup holds only its maker's own reminders and those for everyone: they are this person's now.
            if (t == 'reminders' && row['user_id'] != null) 'user_id': actor.id,
          });
        }
        await batch.commit(noResult: true);
      }
      for (final row in data[_copies] ?? const <Map<String, Object?>>[]) {
        await txn.insert(_copies, {
          for (final c in ['file_id', 'from_id', 'path']) c: row[c],
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
      }
      // A backup made in the middle of a move holds the note's words in the place it was leaving too.
      await MoveRepository.clearLeft(txn, 'deleted_at IS NOT NULL', const []);
      // Who opened what is not in a backup: nothing in it is news.
      await NoteRepository.seeAll(txn, [
        for (final r in await txn.query('accounts', columns: ['id'])) r['id']! as String,
      ]);
    });
  }

  Future<List<String>> sharedAccountNames() async => [
    for (final r in await db.rawQuery(
      '''SELECT a.name FROM accounts a
         WHERE a.role = 'owner' AND a.deleted_at IS NULL
           AND EXISTS (SELECT 1 FROM account_members m
                       WHERE m.account_id = a.id AND m.role != 'owner' AND m.status = 'active')
         ORDER BY a.sort_order, a.name''',
    ))
      r['name'] as String,
  ];

  Future<void> wipe() async {
    await db.transaction((txn) async {
      for (final t in [...AppDatabase.ownTables, ...backupTables.reversed]) {
        await txn.delete(t);
      }
      await txn.delete('sync_outbox');
      await txn.delete('file_uploads');
      await txn.delete('files_let_go');
    });
  }
}
