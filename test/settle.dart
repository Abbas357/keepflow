import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Lets the database answer, which it does outside the test's fake clock, then settles the frames.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pump(const Duration(milliseconds: 50));
  }
  await tester.pumpAndSettle();
}

const _later = {'edited_by', 'private', 'private_at'};

/// Rows of [table] as they were before `edited_by` and `private` were added, which have nothing in them for these.
List<Map<String, Object?>> withoutLater(String table, List<Map<String, Object?>> rows) => [
  for (final r in rows)
    {
      for (final MapEntry(:key, :value) in r.entries)
        if (table != 'notes' || !_later.contains(key) || value != null && value != '' && value != 0) key: value,
    },
];

/// Runs [work], which writes notes with today's code, on a database from before `edited_by`.
Future<void> writingOld(Database db, Future<void> Function() work) async {
  await db.execute("ALTER TABLE notes ADD COLUMN edited_by TEXT NOT NULL DEFAULT ''");
  await work();
  await db.execute('ALTER TABLE notes DROP COLUMN edited_by');
}
