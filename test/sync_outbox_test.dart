import 'package:keepflow/data/db/app_database.dart';
import 'package:keepflow/data/models/models.dart';
import 'package:keepflow/data/repositories/app_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();

  late AppRepository repo;

  setUp(() async {
    final db = await AppDatabase.openWith(databaseFactoryFfi, inMemoryDatabasePath);
    repo = AppRepository(db, const Actor('user-1', 'Ali'));
  });

  tearDown(() => repo.db.close());

  Future<List<(String, String)>> outbox() async => [
    for (final r in await repo.db.query('sync_outbox', orderBy: 'seq')) (r['tbl'] as String, r['op'] as String),
  ];

  test('every local write waits in the outbox, and Home\'s order of tiles does not', () async {
    final a = await repo.createAccount('Work');
    final b = await repo.createAccount('Home');
    final c = await repo.createCategory(Place.top(a.id), name: 'Meetings', position: 1);
    await repo.updateCategory(c.id, name: 'Meetings 2026');
    await repo.createCategory(Place.sub(a.id, c.id), name: 'Weekly', position: 1);

    final queued = await outbox();
    expect(queued.where((q) => q.$1 == 'accounts'), hasLength(2));
    expect(queued.where((q) => q.$1 == 'account_members'), hasLength(2));
    // Added then renamed: still one upload of the latest row.
    expect(queued.where((q) => q.$1 == 'categories'), hasLength(2));
    expect(queued.every((q) => q.$2 == 'upsert'), isTrue);

    await repo.db.delete('sync_outbox');
    await repo.orderAccounts([b.id, a.id]);
    expect(await outbox(), isEmpty);
    expect((await repo.accounts()).map((x) => x.name), ['Home', 'Work']);
  });

  test('removing a person queues a delete', () async {
    final a = await repo.createAccount('Flat');
    await repo.inviteByEmail(accountId: a.id, email: 'sara@example.com', role: AccountRole.viewer);
    await repo.db.delete('sync_outbox');

    final invited = (await repo.members(a.id)).firstWhere((m) => m.role == AccountRole.viewer);
    await repo.removeMember(invited);

    expect(await outbox(), contains(('account_members', 'delete')));
    expect((await repo.accounts()).single.isShared, isFalse);
  });

  test('inviting by email waits as pending, and asks again after a decline', () async {
    final a = await repo.createAccount('Flat');
    await repo.inviteByEmail(accountId: a.id, email: ' Ali.Khan@Gmail.com ', role: AccountRole.viewer);

    var invited = (await repo.members(a.id)).singleWhere((m) => m.role != AccountRole.owner);
    expect(invited.email, 'ali.khan@gmail.com');
    expect(invited.userId, 'email:ali.khan@gmail.com');
    expect(invited.isPending, isTrue);
    expect((await repo.accounts()).single.isShared, isTrue);

    await repo.db.update('account_members', {'status': 'declined'}, where: 'id = ?', whereArgs: [invited.id]);
    await repo.inviteByEmail(accountId: a.id, email: 'ali.khan@gmail.com', role: AccountRole.editor);
    invited = (await repo.members(a.id)).singleWhere((m) => m.role != AccountRole.owner);
    expect(invited.isPending, isTrue);
    expect(invited.role, AccountRole.editor);
  });

  test('rows written while applying downloads are not sent back', () async {
    await repo.db.transaction((txn) async {
      await txn.insert('sync_meta', {'key': 'applying', 'value': '1'});
      await txn.insert('accounts', {
        'id': 'from-cloud',
        'name': 'Shop',
        'owner_id': 'user-2',
        'created_at': isoNow(),
        'updated_at': isoNow(),
      });
      await txn.insert('categories', {
        'id': 'sub-from-cloud',
        'account_id': 'from-cloud',
        'name': 'Suppliers',
        'position': 1,
        'created_at': isoNow(),
        'updated_at': isoNow(),
      });
      await txn.delete('sync_meta', where: 'key = ?', whereArgs: ['applying']);
    });

    expect(await outbox(), isEmpty);
    expect((await repo.accounts()).single.name, 'Shop');
    expect((await repo.categories()).single.name, 'Suppliers');
  });

  test('a fresh database is version 10 with the shell\'s tables, the notes\', the reminders\', the files\', history\'s, this device\'s own, and those of title order and search', () async {
    expect(await repo.db.getVersion(), 10);
    final tables = [
      for (final r in await repo.db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%' ORDER BY name",
      ))
        r['name'],
    ];
    expect(tables, [
      'account_members',
      'accounts',
      'activity',
      'categories',
      'file_copies',
      'file_uploads',
      'files_let_go',
      'moves',
      'note_blocks',
      'note_files',
      'note_keys',
      'note_search',
      'note_seen',
      'note_versions',
      'notes',
      'reminders',
      'sync_meta',
      'sync_outbox',
    ]);
  });
}
