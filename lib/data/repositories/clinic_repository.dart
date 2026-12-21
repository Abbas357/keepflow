import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:uuid/uuid.dart';

import '../../core/utils/formatters.dart';
import '../../state/clinic.dart';
import '../models/models.dart';
import 'ledger_repository.dart';

/// Refused: money that does not add up, or a row that others depend on.
class ClinicLocked implements Exception {
  final String message;
  const ClinicLocked(this.message);

  @override
  String toString() => message;
}

typedef NewPerson = ({String name, String phone, String email});

typedef DoctorDraft = ({String name, ShareKind kind, double value});

typedef ServiceSetup = ({String name, double fee, bool shareApplies, ServiceKind kind});

/// Nothing here writes to `entries`, except the Cash In line a payment is asked to write.
class ClinicRepository {
  final LedgerRepository ledger;

  ClinicRepository(this.ledger);

  Database get db => ledger.db;

  /// The same on every device: a visit's lines are 'line:n', so two changing one visit offline write the same rows.
  static String partId(String visitId, String part) => const Uuid().v5(Namespace.url.value, 'cashflow:clinic:$visitId:$part');

  /// A starter doctor or service, the same on every device, so setting up on two before a sync gives one list.
  static String starterId(String accountId, String what) =>
      const Uuid().v5(Namespace.url.value, 'cashflow:clinic:$accountId:starter:${what.trim().toLowerCase()}');

  static double cents(double v) => (v * 100).roundToDouble() / 100;

  static Map<String, Object?> get _gone {
    final now = isoNow();
    return {'deleted_at': now, 'updated_at': now};
  }

  static Future<List<Map<String, Object?>>> _rows(DatabaseExecutor ex, String table, String accountId, [String orderBy = 'created_at']) =>
      ex.query(table, where: 'deleted_at IS NULL AND account_id = ?', whereArgs: [accountId], orderBy: orderBy);

  static Future<ClinicDetails> _details(DatabaseExecutor ex, String accountId) async {
    final rows = await ex.query('clinic_details', where: 'id = ? AND deleted_at IS NULL', whereArgs: [accountId]);
    return rows.isEmpty ? ClinicDetails(accountId: accountId) : ClinicDetails.fromRow(rows.first);
  }

  Future<ClinicDetails> details(String accountId) => _details(db, accountId);

  Future<ClinicBook> book(String accountId, {DateTime? now}) => _book(db, accountId, now: now);

  static Future<ClinicBook> _book(DatabaseExecutor ex, String accountId, {DateTime? now}) async => ClinicBook.of(
    details: await _details(ex, accountId),
    doctors: [for (final r in await _rows(ex, 'clinic_doctors', accountId)) ClinicDoctor.fromRow(r)],
    services: [for (final r in await _rows(ex, 'clinic_services', accountId)) ClinicService.fromRow(r)],
    visits: [for (final r in await _rows(ex, 'clinic_visits', accountId)) ClinicVisit.fromRow(r)],
    lines: [for (final r in await _rows(ex, 'clinic_visit_lines', accountId)) VisitLine.fromRow(r)],
    payments: [for (final r in await _rows(ex, 'clinic_payments', accountId)) ClinicPayment.fromRow(r)],
    costs: [for (final r in await _rows(ex, 'clinic_costs', accountId)) ClinicCost.fromRow(r)],
    payouts: [for (final r in await _rows(ex, 'clinic_payouts', accountId)) ClinicPayout.fromRow(r)],
    people: [for (final r in await _rows(ex, 'people', accountId)) Person.fromRow(r)],
    now: now,
  );

  static Future<void> _upsert(DatabaseExecutor txn, String table, Map<String, Object?> row) async {
    final changed = await txn.update(table, {...row}..remove('created_at'), where: 'id = ?', whereArgs: [row['id']]);
    if (changed == 0) await txn.insert(table, row);
  }

  Future<void> saveDetails(ClinicDetails d) => db.transaction((txn) => _upsert(txn, 'clinic_details', {...d.toRow(DateTime.now()), 'deleted_at': null}));

  /// The clinic, its doctors and its services in one go, from the first screen.
  Future<void> setUp(String accountId, ClinicDetails details, List<DoctorDraft> doctors, List<ServiceSetup> services) =>
      db.transaction((txn) async {
        final now = DateTime.now();
        // Two typed with the same name stay two: the second and later take their place among those names in the id.
        final seen = <String, int>{};
        String key(String what, String name) {
          final k = '$what:${name.trim().toLowerCase()}';
          final n = seen.update(k, (n) => n + 1, ifAbsent: () => 0);
          return n == 0 ? k : '$k:$n';
        }
        await _upsert(txn, 'clinic_details', {...details.toRow(now), 'deleted_at': null});
        for (final d in doctors) {
          if (d.name.trim().isEmpty) continue;
          await _upsert(txn, 'clinic_doctors', {
            ...ClinicDoctor(
              id: starterId(accountId, key('doctor', d.name)),
              accountId: accountId,
              name: d.name.trim(),
              shareKind: d.kind,
              shareValue: cents(d.value < 0 ? 0 : d.value),
              createdAt: now,
              updatedAt: now,
            ).toRow(),
            'deleted_at': null,
          });
        }
        for (final (i, s) in services.indexed) {
          if (s.name.trim().isEmpty) continue;
          await _upsert(txn, 'clinic_services', {
            ...ClinicService(
              id: starterId(accountId, key('service', s.name)),
              accountId: accountId,
              name: s.name.trim(),
              fee: cents(s.fee < 0 ? 0 : s.fee),
              shareApplies: s.shareApplies,
              kind: s.kind,
              sortOrder: i,
              createdAt: now,
              updatedAt: now,
            ).toRow(),
            'deleted_at': null,
          });
        }
      });

  Future<ClinicDoctor> saveDoctor({required String accountId, String? id, required String name, required ShareKind kind, double value = 0}) async {
    final now = DateTime.now();
    if (name.trim().isEmpty) throw ArgumentError('A doctor needs a name');
    if (kind == ShareKind.percent && value > 100) throw ArgumentError('A share is at most 100%');
    final old = id == null ? null : await db.query('clinic_doctors', where: 'id = ? AND account_id = ?', whereArgs: [id, accountId]);
    final d = ClinicDoctor(
      id: id ?? LedgerRepository.newId(),
      accountId: accountId,
      name: name.trim(),
      shareKind: kind,
      shareValue: cents(value < 0 ? 0 : value),
      leftAt: old == null || old.isEmpty ? null : ClinicDoctor.fromRow(old.first).leftAt,
      createdAt: now,
      updatedAt: now,
    );
    if (id == null) {
      await db.insert('clinic_doctors', d.toRow());
    } else {
      await db.update('clinic_doctors', d.toRow()..remove('created_at'), where: 'id = ? AND account_id = ?', whereArgs: [id, accountId]);
    }
    return d;
  }

  Future<void> setDoctorLeft(ClinicDoctor d, {required bool left}) => db.update(
    'clinic_doctors',
    {'left_at': left ? isoNow() : null, 'updated_at': isoNow()},
    where: 'id = ? AND account_id = ?',
    whereArgs: [d.id, d.accountId],
  );

  /// Only a doctor with no visits and no payouts: one who worked here is marked as no longer here instead.
  Future<void> deleteDoctor(ClinicDoctor d) => db.transaction((txn) async {
    for (final t in ['clinic_visits', 'clinic_payouts']) {
      final used = await txn.query(t, columns: ['id'], where: 'doctor_id = ? AND deleted_at IS NULL', whereArgs: [d.id], limit: 1);
      if (used.isNotEmpty) throw const ClinicLocked('This doctor has visits or payments, so they stay. Mark them as no longer here instead.');
    }
    await txn.update('clinic_doctors', _gone, where: 'id = ? AND account_id = ?', whereArgs: [d.id, d.accountId]);
  });

  Future<ClinicService> saveService({
    required String accountId,
    String? id,
    required String name,
    required double fee,
    bool shareApplies = true,
    ServiceKind kind = ServiceKind.other,
    int? sortOrder,
  }) => db.transaction((txn) async {
    final now = DateTime.now();
    if (name.trim().isEmpty) throw ArgumentError('A service needs a name');
    // A service changed keeps its place in the list; a new one goes last.
    final own = id == null
        ? const <Map<String, Object?>>[]
        : await txn.query('clinic_services', columns: ['sort_order'], where: 'id = ? AND account_id = ?', whereArgs: [id, accountId]);
    final last = await txn.rawQuery('SELECT MAX(sort_order) AS n FROM clinic_services WHERE account_id = ? AND deleted_at IS NULL', [accountId]);
    final s = ClinicService(
      id: id ?? LedgerRepository.newId(),
      accountId: accountId,
      name: name.trim(),
      fee: cents(fee < 0 ? 0 : fee),
      shareApplies: shareApplies,
      kind: kind,
      sortOrder: sortOrder ?? (own.firstOrNull?['sort_order'] as num?)?.toInt() ?? (((last.first['n'] as num?)?.toInt() ?? -1) + 1),
      createdAt: now,
      updatedAt: now,
    );
    // One consultation and one follow up: the form offers their fees.
    if (kind != ServiceKind.other) {
      await txn.update(
        'clinic_services',
        {'kind': ServiceKind.other.code, 'updated_at': isoNow()},
        where: 'account_id = ? AND kind = ? AND id != ? AND deleted_at IS NULL',
        whereArgs: [accountId, kind.code, s.id],
      );
    }
    if (id == null) {
      await txn.insert('clinic_services', s.toRow());
    } else {
      await txn.update('clinic_services', s.toRow()..remove('created_at'), where: 'id = ? AND account_id = ?', whereArgs: [id, accountId]);
    }
    return s;
  });

  /// Earlier visits keep the service's name and fee.
  Future<void> deleteService(ClinicService s) =>
      db.update('clinic_services', _gone, where: 'id = ? AND account_id = ?', whereArgs: [s.id, s.accountId]);

  static Future<ClinicVisit?> _visit(DatabaseExecutor ex, String id) async {
    final rows = await ex.query('clinic_visits', where: 'id = ? AND deleted_at IS NULL', whereArgs: [id]);
    return rows.isEmpty ? null : ClinicVisit.fromRow(rows.first);
  }

  Future<String?> _cashIn(Transaction txn, String? cashBook, double amount, String note, DateTime at) async {
    if (cashBook == null || cents(amount) < 0.01) return null;
    final e = await ledger.addEntry(accountId: cashBook, type: EntryType.cashIn, amount: cents(amount), note: note, occurredAt: at, txn: txn);
    return e.id;
  }

  Future<void> _pay(DatabaseExecutor txn, ClinicVisit v, String receiptId, double amount, DateTime at, PayMethod method, String note, String? entryId) async {
    final now = DateTime.now();
    await txn.insert(
      'clinic_payments',
      ClinicPayment(
        id: LedgerRepository.newId(),
        accountId: v.accountId,
        visitId: v.id,
        receiptId: receiptId,
        amount: cents(amount),
        occurredAt: at,
        method: method,
        note: note.trim(),
        entryId: entryId,
        createdBy: ledger.actor.id,
        createdAt: now,
        updatedAt: now,
      ).toRow(),
    );
  }

  /// A new visit, or [id] changed, with [paidNow] taken on it. Refused when a change leaves less charged than was paid.
  Future<ClinicVisit> saveVisit({
    required String accountId,
    String? id,
    String? personId,
    NewPerson? newPerson,
    required String doctorId,
    required DateTime at,
    int? age,
    required List<ServiceDraft> lines,
    double discount = 0,
    bool free = false,
    String reason = '',
    DateTime? nextOn,
    double paidNow = 0,
    PayMethod method = PayMethod.cash,
    String? cashBook,
  }) => db.transaction((txn) async {
    final old = id == null ? null : await _visit(txn, id);
    if (id != null && old == null) throw StateError('This visit is no longer here');
    final kept = [
      for (final l in lines)
        if (l.serviceId.isNotEmpty) (serviceId: l.serviceId, name: l.name.trim(), fee: cents(l.fee < 0 ? 0 : l.fee), shareApplies: l.shareApplies),
    ];
    if (kept.isEmpty && !free) throw ArgumentError('A visit needs at least one service');
    final sums = VisitSums.of(kept, discount: cents(discount), free: free);
    final book = await _book(txn, accountId);
    final paid = old == null ? 0.0 : book.visit(old.id)?.paid ?? 0;
    if ((paid * 100).round() > sums.charged) {
      throw ClinicLocked('${Fmt.money(paid)} is paid on this visit, more than the ${Fmt.money(sums.chargedAmount)} it would charge. Take a payment back first.');
    }
    if ((cents(paidNow) * 100).round() > sums.charged - (paid * 100).round()) {
      throw ArgumentError('More than the visit charges');
    }
    final doctor = book.doctor(doctorId);
    if (doctor == null) throw StateError('This doctor is no longer here');

    final now = DateTime.now();
    var person = personId;
    if (newPerson != null && newPerson.name.trim().isNotEmpty) {
      final p = Person(
        id: LedgerRepository.newId(),
        accountId: accountId,
        name: newPerson.name.trim(),
        phone: newPerson.phone.trim(),
        email: newPerson.email.trim().toLowerCase(),
        createdAt: now,
        updatedAt: now,
      );
      await txn.insert('people', p.toRow());
      person = p.id;
    }
    if (person == null) throw ArgumentError('A visit needs a patient');
    final sameDoctor = old != null && old.doctorId == doctorId;
    final visit = ClinicVisit(
      id: old?.id ?? LedgerRepository.newId(),
      accountId: accountId,
      personId: person,
      doctorId: doctorId,
      occurredAt: at,
      age: age == null || age < 0 ? null : age,
      discount: free ? 0 : sums.discountAmount,
      free: free,
      reason: reason.trim(),
      shareKind: sameDoctor ? old.shareKind : doctor.shareKind,
      shareValue: sameDoctor ? old.shareValue : doctor.shareValue,
      seenAt: old?.seenAt,
      nextOn: nextOn == null ? null : dayOf(nextOn),
      createdBy: old?.createdBy ?? ledger.actor.id,
      createdAt: old?.createdAt ?? now,
      updatedAt: now,
    );
    if (old == null) {
      await txn.insert('clinic_visits', visit.toRow());
    } else {
      await txn.update('clinic_visits', visit.toRow(), where: 'id = ?', whereArgs: [visit.id]);
    }

    final keep = <String>[];
    for (final (i, l) in kept.indexed) {
      final row = {
        ...VisitLine(
          id: partId(visit.id, 'line:$i'),
          accountId: accountId,
          visitId: visit.id,
          serviceId: l.serviceId,
          name: l.name.isEmpty ? (book.service(l.serviceId)?.name ?? 'Service') : l.name,
          fee: l.fee,
          shareApplies: l.shareApplies,
          sortOrder: i,
          createdAt: now,
          updatedAt: now,
        ).toRow(),
        'deleted_at': null,
      };
      keep.add(row['id'] as String);
      await _upsert(txn, 'clinic_visit_lines', row);
    }
    await txn.update(
      'clinic_visit_lines',
      _gone,
      where: 'visit_id = ? AND deleted_at IS NULL${keep.isEmpty ? '' : ' AND id NOT IN (${List.filled(keep.length, '?').join(', ')})'}',
      whereArgs: [visit.id, ...keep],
    );

    if (cents(paidNow) >= 0.01) {
      final name = newPerson?.name.trim() ?? book.person(person)?.name ?? 'Patient';
      final entry = await _cashIn(txn, cashBook, paidNow, 'Clinic: $name, ${doctor.name}', at);
      await _pay(txn, visit, LedgerRepository.newId(), paidNow, at, method, '', entry);
    }
    return visit;
  });

  Future<void> setSeen(ClinicVisit v, {required bool seen}) => db.update(
    'clinic_visits',
    {'seen_at': seen ? isoNow() : null, 'updated_at': isoNow()},
    where: 'id = ? AND account_id = ? AND deleted_at IS NULL',
    whereArgs: [v.id, v.accountId],
  );

  Future<void> setNext(ClinicVisit v, DateTime? day) => db.update(
    'clinic_visits',
    {'next_on': day == null ? null : dayCode(day), 'updated_at': isoNow()},
    where: 'id = ? AND account_id = ? AND deleted_at IS NULL',
    whereArgs: [v.id, v.accountId],
  );

  /// Only a visit with no money on it.
  Future<void> deleteVisit(ClinicVisit v) => db.transaction((txn) async {
    final paid = await txn.query('clinic_payments', columns: ['id'], where: 'visit_id = ? AND deleted_at IS NULL', whereArgs: [v.id], limit: 1);
    if (paid.isNotEmpty) throw const ClinicLocked('Money was paid on this visit. Take the payment back first.');
    await txn.update('clinic_visit_lines', _gone, where: 'visit_id = ? AND deleted_at IS NULL', whereArgs: [v.id]);
    await txn.update('clinic_visits', _gone, where: 'id = ? AND account_id = ?', whereArgs: [v.id, v.accountId]);
  });

  /// One payment from a patient, on the oldest visit owed first: one receipt, and one Cash In line.
  Future<String> receive({
    required String accountId,
    required String personId,
    required double amount,
    required DateTime at,
    PayMethod method = PayMethod.cash,
    String note = '',
    String? cashBook,
  }) => db.transaction((txn) async {
    final book = await _book(txn, accountId);
    final split = book.allocate(personId, cents(amount));
    final receiptId = LedgerRepository.newId();
    final name = book.person(personId)?.name ?? 'Patient';
    final entry = await _cashIn(txn, cashBook, amount, 'Clinic: $name${note.trim().isEmpty ? '' : ', ${note.trim()}'}', at);
    for (final (v, part) in split) {
      await _pay(txn, v.visit, receiptId, part, at, method, note, entry);
    }
    return receiptId;
  });

  /// Takes back every row of the receipt, and its Cash In line when it is in a cash book this person can change.
  Future<void> deleteReceipt(String accountId, String receiptId, {required Set<String> cashBooks}) => db.transaction((txn) async {
    final rows = await txn.query(
      'clinic_payments',
      where: 'receipt_id = ? AND account_id = ? AND deleted_at IS NULL',
      whereArgs: [receiptId, accountId],
    );
    if (rows.isEmpty) return;
    await txn.update('clinic_payments', _gone, where: 'receipt_id = ? AND account_id = ? AND deleted_at IS NULL', whereArgs: [receiptId, accountId]);
    final entryId = rows.map((r) => r['entry_id'] as String?).whereType<String>().firstOrNull;
    if (entryId == null) return;
    final line = await txn.query('entries', where: 'id = ? AND deleted_at IS NULL', whereArgs: [entryId]);
    if (line.isEmpty || !cashBooks.contains(line.first['account_id'])) return;
    await ledger.deleteEntry(Entry.fromRow(line.first), txn: txn);
  });

  Future<ClinicCost> addCost({required String accountId, String? id, required String what, required double amount, required DateTime at, bool fromCash = true}) async {
    if (cents(amount) < 0.01) throw ArgumentError('Enter the amount');
    final now = DateTime.now();
    final c = ClinicCost(
      id: id ?? LedgerRepository.newId(),
      accountId: accountId,
      what: what.trim().isEmpty ? 'Cost' : what.trim(),
      amount: cents(amount),
      occurredAt: at,
      fromCash: fromCash,
      createdBy: ledger.actor.id,
      createdAt: now,
      updatedAt: now,
    );
    if (id == null) {
      await db.insert('clinic_costs', c.toRow());
    } else {
      final row = c.toRow()
        ..remove('created_at')
        ..remove('created_by');
      await db.update('clinic_costs', row, where: 'id = ? AND account_id = ?', whereArgs: [id, accountId]);
    }
    return c;
  }

  Future<void> deleteCost(ClinicCost c) => db.update('clinic_costs', _gone, where: 'id = ? AND account_id = ?', whereArgs: [c.id, c.accountId]);

  Future<ClinicPayout> payDoctor({
    required String accountId,
    required String doctorId,
    required double amount,
    required DateTime at,
    bool fromCash = true,
    String note = '',
  }) async {
    if (cents(amount) < 0.01) throw ArgumentError('Enter the amount');
    final now = DateTime.now();
    final p = ClinicPayout(
      id: LedgerRepository.newId(),
      accountId: accountId,
      doctorId: doctorId,
      amount: cents(amount),
      occurredAt: at,
      fromCash: fromCash,
      note: note.trim(),
      createdBy: ledger.actor.id,
      createdAt: now,
      updatedAt: now,
    );
    await db.insert('clinic_payouts', p.toRow());
    return p;
  }

  Future<void> deletePayout(ClinicPayout p) => db.update('clinic_payouts', _gone, where: 'id = ? AND account_id = ?', whereArgs: [p.id, p.accountId]);

  Future<String?> lastCashBook(String accountId) async {
    final last = await db.rawQuery(
      '''SELECT e.account_id FROM clinic_payments p LEFT JOIN entries e ON e.id = p.entry_id
         WHERE p.account_id = ? AND p.deleted_at IS NULL ORDER BY p.created_at DESC LIMIT 1''',
      [accountId],
    );
    return last.isEmpty ? null : last.first['account_id'] as String?;
  }

  /// Costs typed before, most used first.
  Future<List<String>> costNames(String accountId) async => [
    for (final r in await db.rawQuery(
      '''SELECT what, COUNT(*) AS n FROM clinic_costs
         WHERE account_id = ? AND deleted_at IS NULL AND what != ''
         GROUP BY what ORDER BY n DESC, MAX(occurred_at) DESC LIMIT 200''',
      [accountId],
    ))
      r['what'] as String,
  ];

  Future<List<String>> reasons(String accountId) async => [
    for (final r in await db.rawQuery(
      '''SELECT reason, COUNT(*) AS n FROM clinic_visits
         WHERE account_id = ? AND deleted_at IS NULL AND reason != ''
         GROUP BY reason ORDER BY n DESC, MAX(occurred_at) DESC LIMIT 200''',
      [accountId],
    ))
      r['reason'] as String,
  ];
}
