import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:uuid/uuid.dart';

import '../db/app_database.dart';
import '../models/models.dart';

/// A random id until the person signs in, when it becomes their Supabase user id.
class Actor {
  final String id;
  final String name;
  const Actor(this.id, this.name);
}

/// Each write to an entry records an [EntryChange] in the same transaction, so history never drifts from the data.
class LedgerRepository {
  final Database db;
  Actor actor;

  LedgerRepository(this.db, this.actor);

  static const _uuid = Uuid();
  static String newId() => _uuid.v4();

  static int _firstInt(List<Map<String, Object?>> rows) =>
      rows.isEmpty ? 0 : (rows.first.values.first as num? ?? 0).toInt();

  Future<List<Account>> accounts() async {
    // A type row is read even when marked deleted: an account must never fall back to a cash book.
    final rows = await db.rawQuery('''
      SELECT a.*, t.type AS account_type FROM accounts a
      LEFT JOIN account_types t ON t.account_id = a.id
      WHERE a.deleted_at IS NULL
      ORDER BY a.sort_order, a.name COLLATE NOCASE''');
    return rows.map(Account.fromRow).toList();
  }

  /// The type is fixed from here on.
  Future<Account> createAccount(
    String name, {
    String description = '',
    AccountType type = AccountType.expense,
  }) async {
    final now = DateTime.now();
    final count = _firstInt(await db.rawQuery('SELECT COUNT(*) FROM accounts'));
    final account = Account(
      id: newId(),
      name: name.trim(),
      description: description.trim(),
      ownerId: actor.id,
      sortOrder: count,
      createdAt: now,
      updatedAt: now,
      typeCode: type.code,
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
      final code = type.code;
      if (code != null) {
        await txn.insert('account_types', {
          'id': newId(),
          'account_id': account.id,
          'type': code,
          'created_at': toIso(now),
          'updated_at': toIso(now),
        });
      }
    });
    return account;
  }

  Future<void> updateAccount(Account account) async {
    await db.update(
      'accounts',
      {
        'name': account.name.trim(),
        'description': account.description.trim(),
        'sort_order': account.sortOrder,
        'updated_at': isoNow(),
      },
      where: 'id = ?',
      whereArgs: [account.id],
    );
  }

  /// A soft delete, so sync can pass the deletion on to other devices.
  Future<void> deleteAccount(String id) async {
    final now = isoNow();
    await db.transaction((txn) async {
      await txn.update(
        'accounts',
        {'deleted_at': now, 'updated_at': now},
        where: 'id = ?',
        whereArgs: [id],
      );
      for (final t in [
        'entries',
        'account_types',
        'people',
        'debt_entries',
        ...AppDatabase.shopTables,
        ...AppDatabase.savingsTables,
        ...AppDatabase.committeeTables,
        ...AppDatabase.billsTables,
        ...AppDatabase.groupTables,
        ...AppDatabase.rentTables,
        ...AppDatabase.feeTables,
        ...AppDatabase.staffTables,
        ...AppDatabase.projectTables,
        ...AppDatabase.invoiceTables,
        ...AppDatabase.groceryTables,
        ...AppDatabase.bookingTables,
        ...AppDatabase.clinicTables,
      ]) {
        await txn.update(
          t,
          {'deleted_at': now, 'updated_at': now},
          where: 'account_id = ? AND deleted_at IS NULL',
          whereArgs: [id],
        );
      }
    });
  }

  Future<Map<String, (double, double, int)>> accountTotals() async {
    final rows = await db.rawQuery('''
      SELECT account_id,
             SUM(CASE WHEN type = 'in' THEN amount ELSE 0 END) AS cash_in,
             SUM(CASE WHEN type = 'out' THEN amount ELSE 0 END) AS cash_out,
             COUNT(*) AS n
      FROM entries WHERE deleted_at IS NULL GROUP BY account_id''');
    return {
      for (final r in rows)
        r['account_id'] as String: (
          (r['cash_in'] as num? ?? 0).toDouble(),
          (r['cash_out'] as num? ?? 0).toDouble(),
          r['n'] as int,
        ),
    };
  }

  Future<List<AccountMember>> members(String accountId) async {
    final rows = await db.query(
      'account_members',
      where: 'account_id = ?',
      whereArgs: [accountId],
      orderBy: 'joined_at',
    );
    return rows.map(AccountMember.fromRow).toList();
  }

  Future<void> invite({
    required String accountId,
    required String name,
    required String phone,
    required AccountRole role,
  }) async {
    final number = normalizePhone(phone);
    await db.transaction((txn) async {
      await txn.insert(
        'account_members',
        AccountMember(
          id: newId(),
          accountId: accountId,
          userId: 'phone:$number',
          displayName: name.trim(),
          phone: number,
          role: role,
          status: MemberStatus.pending,
          joinedAt: DateTime.now(),
        ).toRow(),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      await txn.update(
        'accounts',
        {'is_shared': 1, 'updated_at': isoNow()},
        where: 'id = ?',
        whereArgs: [accountId],
      );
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

  Future<Map<String, (int, DateTime?)>> entriesBy(String accountId) async {
    final rows = await db.rawQuery(
      '''SELECT created_by, COUNT(*) AS n, MAX(created_at) AS last FROM entries
         WHERE account_id = ? AND deleted_at IS NULL GROUP BY created_by''',
      [accountId],
    );
    return {
      for (final r in rows)
        r['created_by'] as String: (
          (r['n'] as num).toInt(),
          r['last'] == null ? null : fromIso(r['last'] as String),
        ),
    };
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

  Future<List<Entry>> entries({String? accountId}) async {
    final rows = await db.query(
      'entries',
      where: accountId == null
          ? 'deleted_at IS NULL'
          : 'deleted_at IS NULL AND account_id = ?',
      whereArgs: accountId == null ? null : [accountId],
      orderBy: 'occurred_at, created_at',
    );
    return rows.map(Entry.fromRow).toList();
  }

  Future<Entry?> entry(String id) async {
    final rows = await db.query('entries', where: 'id = ?', whereArgs: [id]);
    return rows.isEmpty ? null : Entry.fromRow(rows.first);
  }

  Future<Entry> addEntry({
    required String accountId,
    required EntryType type,
    required double amount,
    String note = '',
    required DateTime occurredAt,
    String? attachment,
    String? transferId,
    Transaction? txn,
  }) async {
    final now = DateTime.now();
    final entry = Entry(
      id: newId(),
      accountId: accountId,
      type: type,
      amount: amount,
      note: note.trim(),
      occurredAt: occurredAt,
      attachment: attachment,
      transferId: transferId,
      createdBy: actor.id,
      updatedBy: actor.id,
      createdAt: now,
      updatedAt: now,
    );
    Future<void> write(DatabaseExecutor ex) async {
      await ex.insert('entries', entry.toRow());
      await _log(ex, entry, ChangeAction.created, null, entry.snapshot());
    }

    if (txn != null) {
      await write(txn);
    } else {
      await db.transaction(write);
    }
    return entry;
  }

  /// When the entry is half of a transfer, the other half follows its amount and date.
  Future<void> updateEntry(Entry changed) async {
    await db.transaction((txn) async {
      final rows = await txn.query(
        'entries',
        where: 'id = ?',
        whereArgs: [changed.id],
      );
      if (rows.isEmpty) return;
      final old = Entry.fromRow(rows.first);
      await _writeUpdate(txn, old, changed);

      if (old.transferId != null) {
        final pair = await txn.query(
          'entries',
          where: 'transfer_id = ? AND id != ? AND deleted_at IS NULL',
          whereArgs: [old.transferId, old.id],
        );
        for (final r in pair) {
          final other = Entry.fromRow(r);
          await _writeUpdate(
            txn,
            other,
            other.copyWith(
              amount: changed.amount,
              occurredAt: changed.occurredAt,
            ),
          );
        }
      }
    });
  }

  Future<void> _writeUpdate(Transaction txn, Entry old, Entry changed) async {
    final before = old.snapshot();
    final after = changed.snapshot();
    final moved = after.keys.any((k) => before[k] != after[k]);
    final attachmentChanged = old.attachment != changed.attachment;
    final accountChanged = old.accountId != changed.accountId;
    if (!moved && !attachmentChanged && !accountChanged) return;

    await txn.update(
      'entries',
      {
        'account_id': changed.accountId,
        'type': changed.type.code,
        'amount': changed.amount,
        'note': changed.note.trim(),
        'occurred_at': toIso(changed.occurredAt),
        'attachment': changed.attachment,
        'updated_by': actor.id,
        'updated_at': isoNow(),
        'version': old.version + 1,
      },
      where: 'id = ?',
      whereArgs: [old.id],
    );
    if (moved) {
      await _log(txn, changed, ChangeAction.updated, before, after);
    }
  }

  /// For a transfer, its other half is deleted too.
  Future<void> deleteEntry(Entry entry, {Transaction? txn}) async {
    Future<void> write(Transaction txn) async {
      final targets = entry.transferId == null
          ? [entry]
          : (await txn.query(
              'entries',
              where: 'transfer_id = ? AND deleted_at IS NULL',
              whereArgs: [entry.transferId],
            )).map(Entry.fromRow).toList();
      final now = isoNow();
      for (final e in targets) {
        await txn.update(
          'entries',
          {
            'deleted_at': now,
            'updated_at': now,
            'updated_by': actor.id,
            'version': e.version + 1,
          },
          where: 'id = ?',
          whereArgs: [e.id],
        );
        await _log(txn, e, ChangeAction.deleted, e.snapshot(), null);
      }
    }

    if (txn != null) {
      await write(txn);
    } else {
      await db.transaction(write);
    }
  }

  Future<Map<String, (String, bool)>> entryAccounts(Iterable<String> entryIds) async {
    final ids = entryIds.toSet().toList();
    final out = <String, (String, bool)>{};
    // In parts: SQLite takes a limited number of values in one query.
    for (var i = 0; i < ids.length; i += 500) {
      final part = ids.sublist(i, i + 500 > ids.length ? ids.length : i + 500);
      for (final r in await db.query(
        'entries',
        columns: ['id', 'account_id', 'deleted_at'],
        where: 'id IN (${List.filled(part.length, '?').join(', ')})',
        whereArgs: part,
      )) {
        out[r['id'] as String] = (r['account_id'] as String, r['deleted_at'] != null);
      }
    }
    return out;
  }

  Future<void> transfer({
    required Account from,
    required Account to,
    required double amount,
    required DateTime at,
    String note = '',
  }) async {
    final transferId = newId();
    final extra = note.trim().isEmpty ? '' : ': ${note.trim()}';
    await db.transaction((txn) async {
      await addEntry(
        accountId: from.id,
        type: EntryType.cashOut,
        amount: amount,
        note: 'Transfer to ${to.name}$extra',
        occurredAt: at,
        transferId: transferId,
        txn: txn,
      );
      await addEntry(
        accountId: to.id,
        type: EntryType.cashIn,
        amount: amount,
        note: 'Transfer from ${from.name}$extra',
        occurredAt: at,
        transferId: transferId,
        txn: txn,
      );
    });
  }

  static const _liveAccount = 'account_id IN (SELECT id FROM accounts WHERE deleted_at IS NULL)';

  Future<List<Person>> people({String? accountId}) async {
    final rows = await db.query(
      'people',
      where: 'deleted_at IS NULL AND ${accountId == null ? _liveAccount : 'account_id = ?'}',
      whereArgs: accountId == null ? null : [accountId],
      orderBy: 'name COLLATE NOCASE',
    );
    return rows.map(Person.fromRow).toList();
  }

  Future<Person> addPerson({
    required String accountId,
    required String name,
    String phone = '',
    String email = '',
  }) async {
    final now = DateTime.now();
    final person = Person(
      id: newId(),
      accountId: accountId,
      name: name.trim(),
      phone: phone.trim(),
      email: email.trim().toLowerCase(),
      createdAt: now,
      updatedAt: now,
    );
    await db.insert('people', person.toRow());
    return person;
  }

  Future<void> updatePerson(Person p) async {
    final row = p.toRow()..['updated_at'] = isoNow();
    await db.update('people', row, where: 'id = ?', whereArgs: [p.id]);
  }

  Future<void> deletePerson(Person p) async {
    final now = isoNow();
    await db.transaction((txn) async {
      await txn.update('people', {'deleted_at': now, 'updated_at': now}, where: 'id = ?', whereArgs: [p.id]);
      await txn.update(
        'debt_entries',
        {'deleted_at': now, 'updated_at': now},
        where: 'person_id = ? AND deleted_at IS NULL',
        whereArgs: [p.id],
      );
    });
  }

  Future<List<DebtEntry>> debtEntries({String? accountId}) async {
    final rows = await db.query(
      'debt_entries',
      where: 'deleted_at IS NULL AND ${accountId == null ? _liveAccount : 'account_id = ?'}',
      whereArgs: accountId == null ? null : [accountId],
      orderBy: 'occurred_at, created_at',
    );
    return rows.map(DebtEntry.fromRow).toList();
  }

  Future<DebtEntry> addDebtEntry({
    required Person person,
    required DebtKind kind,
    required EntryType type,
    required double amount,
    String note = '',
    required DateTime occurredAt,
    DateTime? dueOn,
  }) async {
    final now = DateTime.now();
    final entry = DebtEntry(
      id: newId(),
      accountId: person.accountId,
      personId: person.id,
      kind: kind,
      type: type,
      amount: amount,
      note: note.trim(),
      occurredAt: occurredAt,
      dueOn: kind == DebtKind.settle ? null : dueOn,
      createdAt: now,
      updatedAt: now,
    );
    await db.insert('debt_entries', entry.toRow());
    return entry;
  }

  Future<void> updateDebtEntry(DebtEntry e) async {
    final row = e.toRow()..['updated_at'] = isoNow();
    await db.update('debt_entries', row, where: 'id = ?', whereArgs: [e.id]);
  }

  Future<void> deleteDebtEntry(DebtEntry e) async {
    final now = isoNow();
    await db.update('debt_entries', {'deleted_at': now, 'updated_at': now}, where: 'id = ?', whereArgs: [e.id]);
  }

  Future<List<String>> debtNoteSuggestions(String accountId) async {
    final rows = await db.rawQuery(
      '''SELECT note, COUNT(*) AS n FROM debt_entries
         WHERE account_id = ? AND deleted_at IS NULL AND note != ''
         GROUP BY note ORDER BY n DESC, MAX(occurred_at) DESC LIMIT 2000''',
      [accountId],
    );
    return rows.map((r) => r['note'] as String).toList();
  }

  Future<void> _log(
    DatabaseExecutor ex,
    Entry entry,
    ChangeAction action,
    Map<String, Object?>? before,
    Map<String, Object?>? after,
  ) {
    return ex.insert(
      'entry_changes',
      EntryChange(
        id: newId(),
        accountId: entry.accountId,
        entryId: entry.id,
        action: action,
        before: before,
        after: after,
        changedBy: actor.id,
        changedByName: actor.name,
        changedAt: DateTime.now(),
      ).toRow(),
    );
  }

  Future<List<EntryChange>> historyOf(String entryId) async {
    final rows = await db.query(
      'entry_changes',
      where: 'entry_id = ?',
      whereArgs: [entryId],
      orderBy: 'changed_at DESC',
    );
    return rows.map(EntryChange.fromRow).toList();
  }

  Future<List<EntryChange>> activity({String? accountId, int limit = 300}) async {
    final rows = await db.query(
      'entry_changes',
      where: accountId == null ? null : 'account_id = ?',
      whereArgs: accountId == null ? null : [accountId],
      orderBy: 'changed_at DESC',
      limit: limit,
    );
    return rows.map(EntryChange.fromRow).toList();
  }

  Future<List<EntryChange>> changesByOthers(String me, {int limit = 200}) async {
    final rows = await db.query(
      'entry_changes',
      where: 'changed_by != ?',
      whereArgs: [me],
      orderBy: 'changed_at DESC',
      limit: limit,
    );
    return rows.map(EntryChange.fromRow).toList();
  }

  Future<List<String>> noteSuggestions(String accountId) async {
    final rows = await db.rawQuery(
      '''SELECT note, COUNT(*) AS n FROM entries
         WHERE account_id = ? AND deleted_at IS NULL AND note != ''
           AND transfer_id IS NULL
         GROUP BY note ORDER BY n DESC, MAX(occurred_at) DESC LIMIT 2000''',
      [accountId],
    );
    return rows.map((r) => r['note'] as String).toList();
  }

  /// A backup made before a table existed has no rows for it, and still restores.
  static const _tables = [
    'accounts',
    'account_members',
    'entries',
    'entry_changes',
    'account_types',
    'people',
    'debt_entries',
    ...AppDatabase.shopTables,
    ...AppDatabase.savingsTables,
    ...AppDatabase.committeeTables,
    ...AppDatabase.billsTables,
    ...AppDatabase.groupTables,
    ...AppDatabase.rentTables,
    ...AppDatabase.feeTables,
    ...AppDatabase.staffTables,
    ...AppDatabase.projectTables,
    ...AppDatabase.invoiceTables,
    ...AppDatabase.groceryTables,
    ...AppDatabase.bookingTables,
    ...AppDatabase.clinicTables,
  ];

  Future<Map<String, List<Map<String, Object?>>>> dump() async {
    final out = <String, List<Map<String, Object?>>>{};
    for (final t in _tables) {
      out[t] = await db.query(t);
    }
    return out;
  }

  Future<void> restore(Map<String, List<Map<String, Object?>>> data) async {
    await db.transaction((txn) async {
      for (final t in _tables.reversed) {
        await txn.delete(t);
      }
      for (final t in _tables) {
        final batch = txn.batch();
        for (final row in data[t] ?? const <Map<String, Object?>>[]) {
          batch.insert(t, row, conflictAlgorithm: ConflictAlgorithm.replace);
        }
        await batch.commit(noResult: true);
      }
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
      for (final t in _tables.reversed) {
        await txn.delete(t);
      }
    });
  }
}
