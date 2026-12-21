import 'dart:math' as math;

import '../core/utils/formatters.dart';
import '../data/models/models.dart';
import '../data/repositories/clinic_repository.dart';
import '../data/repositories/ledger_repository.dart';
import '../services/receipt.dart';
import '../services/reminders.dart';
import 'dues.dart';

export 'dues.dart';

int _cents(num v) => (v * 100).round();

double _money(int cents) => cents / 100;

typedef ServiceDraft = ({String serviceId, String name, double fee, bool shareApplies});

/// A visit's money in whole cents: the fees, less the discount, and the part of what is left that a share is worked out on.
class VisitSums {
  final int fees;
  final int shareable;
  final int discount;

  /// What was charged on the services the share applies to: the discount is spread over the services by their fees.
  final int shareBase;

  const VisitSums._(this.fees, this.shareable, this.discount, this.shareBase);

  factory VisitSums.of(Iterable<ServiceDraft> lines, {double discount = 0, bool free = false}) {
    final fees = lines.fold(0, (s, l) => s + _cents(l.fee));
    final shareable = lines.where((l) => l.shareApplies).fold(0, (s, l) => s + _cents(l.fee));
    final off = free ? fees : math.min(math.max(_cents(discount), 0), fees);
    final base = fees == 0 ? 0 : shareable - (off * shareable / fees).round();
    return VisitSums._(fees, shareable, off, base);
  }

  int get charged => fees - discount;

  double get feesAmount => _money(fees);
  double get discountAmount => _money(discount);
  double get chargedAmount => _money(charged);
}

/// A doctor's share of one visit, in cents: a percent of what was charged, or a fixed amount, never more than was charged.
int shareCents(ShareRule rule, int base) {
  if (base <= 0) return 0;
  return switch (rule.kind) {
    ShareKind.percent => math.min(base, (base * rule.value / 100).round()),
    ShareKind.fixed => math.min(base, _cents(rule.value)),
    ShareKind.none => 0,
  };
}

String shareText(ShareRule rule) => switch (rule.kind) {
  ShareKind.percent => '${_plain(rule.value)}% of what is charged',
  ShareKind.fixed => '${Fmt.money(rule.value)} a patient',
  ShareKind.none => 'No share',
};

String _plain(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(2).replaceAll(RegExp(r'0$'), '');

enum VisitStatus {
  waiting('Waiting'),
  seen('Seen');

  final String label;
  const VisitStatus(this.label);
}

class VisitState {
  final ClinicVisit visit;

  /// Null while the person or doctor has not reached this device yet.
  final Person? person;
  final ClinicDoctor? doctor;

  final List<VisitLine> lines;
  final List<ClinicPayment> payments;

  /// From 1 each day for each doctor, in the order the patients came.
  final int token;

  const VisitState(this.visit, this.person, this.doctor, this.lines, this.payments, this.token);

  String get id => visit.id;
  String get name => person?.name ?? 'Patient';
  String get doctorName => doctor?.name ?? 'Doctor';
  DateTime get at => visit.occurredAt;
  DateTime get day => dayOf(visit.occurredAt);
  bool get seen => visit.seen;
  VisitStatus get status => seen ? VisitStatus.seen : VisitStatus.waiting;

  List<ServiceDraft> get drafts => [
    for (final l in lines) (serviceId: l.serviceId, name: l.name, fee: l.fee, shareApplies: l.shareApplies),
  ];

  VisitSums get sums => VisitSums.of(drafts, discount: visit.discount, free: visit.free);

  int get _paidCents => payments.fold(0, (s, p) => s + _cents(p.amount));

  double get fees => sums.feesAmount;
  double get discount => sums.discountAmount;
  double get charged => sums.chargedAmount;
  double get paid => _money(_paidCents);
  double get owed => _money(math.max(0, sums.charged - _paidCents));
  bool get owing => owed >= 0.005;

  /// Paid past what is charged: it was changed after a payment, maybe on another device.
  double get overpaid => _money(math.max(0, _paidCents - sums.charged));

  int get shareCentsOf => shareCents(visit.rule, sums.shareBase);
  double get share => _money(shareCentsOf);

  /// "Consultation, Injection".
  String get services {
    final names = [for (final l in lines) l.name];
    if (names.isEmpty) return visit.free ? 'Free visit' : 'No service';
    if (names.length <= 3) return names.join(', ');
    return '${names.take(2).join(', ')} and ${names.length - 2} more';
  }

  String get tokenText => 'Token $token';

  String get payText {
    if (visit.free) return 'Free';
    if (charged < 0.005) return 'Nothing charged';
    if (!owing) return 'Paid';
    return paid >= 0.005 ? 'Part paid' : 'Owed';
  }
}

typedef DoctorCount = ({ClinicDoctor? doctor, String name, int patients});

/// One day of the clinic: the visits of that day, and the money that came in on it.
class ClinicDay {
  final DateTime day;
  final List<VisitState> visits;

  /// Payments made on this day, for any visit.
  final List<ClinicPayment> payments;

  final List<ClinicCost> costs;
  final List<ClinicPayout> payouts;
  final List<ClinicDoctor> doctors;

  const ClinicDay(this.day, this.visits, this.payments, this.costs, this.payouts, this.doctors);

  int get patients => visits.length;
  int get seen => visits.where((v) => v.seen).length;
  int get waiting => patients - seen;

  List<DoctorCount> get byDoctor {
    final counts = <String, int>{};
    for (final v in visits) {
      counts[v.visit.doctorId] = (counts[v.visit.doctorId] ?? 0) + 1;
    }
    final known = {for (final d in doctors) d.id: d};
    return [
      for (final MapEntry(key: id, value: n) in counts.entries)
        (doctor: known[id], name: known[id]?.name ?? 'Doctor', patients: n),
    ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  }

  double get charged => _money(visits.fold(0, (s, v) => s + v.sums.charged));
  double get discounts => _money(visits.fold(0, (s, v) => s + v.sums.discount));

  /// What the day's patients still owe for that day.
  double get owed => _money(visits.fold(0, (s, v) => s + _cents(v.owed)));

  double get collected => _money(payments.fold(0, (s, p) => s + _cents(p.amount)));

  Map<PayMethod, double> get byMethod {
    final out = <PayMethod, int>{};
    for (final p in payments) {
      out[p.method] = (out[p.method] ?? 0) + _cents(p.amount);
    }
    return {for (final m in PayMethod.values) if (out[m] case final c?) m: _money(c)};
  }

  double get cashIn => byMethod[PayMethod.cash] ?? 0;

  double get cashCosts => _money(costs.where((c) => c.fromCash).fold(0, (s, c) => s + _cents(c.amount)));
  double get cashPayouts => _money(payouts.where((p) => p.fromCash).fold(0, (s, p) => s + _cents(p.amount)));

  /// The cash that should be in the drawer: cash collected, less costs and doctors paid from it.
  double get drawer => _money(_cents(cashIn) - _cents(cashCosts) - _cents(cashPayouts));
}

class PatientDue {
  final Person person;

  /// Oldest first.
  final List<VisitState> visits;

  const PatientDue(this.person, this.visits);

  double get owed => _money(visits.fold(0, (s, v) => s + _cents(v.owed)));

  DateTime get since => visits.first.day;
}

/// A doctor's share for a period by the rule of each visit, and what is owed to them up to now.
class DoctorShare {
  final ClinicDoctor doctor;
  final int patients;
  final double charged;
  final double share;
  final double paidInPeriod;

  /// Every share earned up to now, less every payout.
  final double owed;

  const DoctorShare(this.doctor, this.patients, this.charged, this.share, this.paidInPeriod, this.owed);
}

typedef ServiceUse = ({String name, int times, double amount});

/// One payment from a patient: the visits it covered, oldest first.
class ClinicReceipt {
  final String id;
  final Person? person;
  final List<(VisitState, ClinicPayment)> rows;

  const ClinicReceipt(this.id, this.person, this.rows);

  ClinicPayment get first => rows.first.$2;
  DateTime get at => first.occurredAt;
  PayMethod get method => first.method;
  String get note => first.note;
  String get name => person?.name ?? rows.first.$1.name;
  String? get entryId => rows.map((r) => r.$2.entryId).whereType<String>().firstOrNull;
  double get amount => _money(rows.fold(0, (s, r) => s + _cents(r.$2.amount)));
}

class ClinicBook {
  final ClinicDetails details;

  /// Those still here first, then by name.
  final List<ClinicDoctor> doctors;

  final List<ClinicService> services;

  /// In the order the patients came.
  final List<VisitState> visits;

  final List<ClinicCost> costs;
  final List<ClinicPayout> payouts;
  final List<Person> people;
  final DateTime now;

  const ClinicBook(this.details, this.doctors, this.services, this.visits, this.costs, this.payouts, this.people, this.now);

  static final empty = ClinicBook(const ClinicDetails(accountId: ''), const [], const [], const [], const [], const [], const [], DateTime(2000));

  DateTime get today => dayOf(now);

  bool get setUp => details.setUp || doctors.isNotEmpty || services.isNotEmpty;

  List<ClinicDoctor> get activeDoctors => [for (final d in doctors) if (d.active) d];

  VisitState? visit(String id) => visits.where((v) => v.id == id).firstOrNull;
  ClinicDoctor? doctor(String id) => doctors.where((d) => d.id == id).firstOrNull;
  ClinicService? service(String id) => services.where((s) => s.id == id).firstOrNull;
  Person? person(String id) => people.where((p) => p.id == id).firstOrNull;

  ClinicService? get consultation => services.where((s) => s.kind == ServiceKind.consultation).firstOrNull;
  ClinicService? get followUpService => services.where((s) => s.kind == ServiceKind.followUp).firstOrNull;

  Iterable<ClinicPayment> get _payments => visits.expand((v) => v.payments);

  static bool _within(DateTime at, DateTime from, DateTime to) => !at.isBefore(from) && at.isBefore(to);

  List<VisitState> onDay(DateTime day, {String? doctorId}) => [
    for (final v in visits)
      if (v.day == dayOf(day) && (doctorId == null || v.visit.doctorId == doctorId)) v,
  ];

  ClinicDay day(DateTime day) {
    final from = dayOf(day), to = dayAfter(from, 1);
    return ClinicDay(
      from,
      onDay(from),
      [for (final p in _payments) if (_within(p.occurredAt, from, to)) p],
      [for (final c in costs) if (_within(c.occurredAt, from, to)) c],
      [for (final p in payouts) if (_within(p.occurredAt, from, to)) p],
      doctors,
    );
  }

  /// Each day of [month] that has a visit or money, up to today.
  List<ClinicDay> daily(DateTime month) {
    final m = monthOf(month), next = monthAfter(m, 1);
    return [
      for (var d = m; d.isBefore(next) && !d.isAfter(today); d = dayAfter(d, 1))
        if (day(d) case final cd when cd.patients > 0 || cd.collected >= 0.005 || cd.costs.isNotEmpty) cd,
    ];
  }

  double collectedIn(DateTime from, DateTime to) =>
      _money([for (final p in _payments) if (_within(p.occurredAt, from, to)) p].fold(0, (s, p) => s + _cents(p.amount)));

  double costsIn(DateTime from, DateTime to) =>
      _money([for (final c in costs) if (_within(c.occurredAt, from, to)) c].fold(0, (s, c) => s + _cents(c.amount)));

  double payoutsIn(DateTime from, DateTime to) =>
      _money([for (final p in payouts) if (_within(p.occurredAt, from, to)) p].fold(0, (s, p) => s + _cents(p.amount)));

  /// Patients told at their last visit to come back on [day]; one who has come since drops off.
  List<VisitState> dueBack(DateTime day) {
    final last = <String, VisitState>{};
    for (final v in visits) {
      last[v.visit.personId] = v;
    }
    return [for (final v in last.values) if (v.visit.nextOn == dayOf(day)) v];
  }

  double get owedTotal =>_money(visits.fold(0, (s, v) => s + _cents(v.owed)));

  /// Patients who owe, the longest owing first.
  List<PatientDue> get dues {
    final byPerson = <String, List<VisitState>>{};
    for (final v in visits) {
      if (v.owing) (byPerson[v.visit.personId] ??= []).add(v);
    }
    return [
      for (final p in people)
        if (byPerson[p.id] case final list?) PatientDue(p, list),
    ]..sort((a, b) {
      final d = a.since.compareTo(b.since);
      return d != 0 ? d : b.owed.compareTo(a.owed);
    });
  }

  PatientDue? dueOf(String personId) => dues.where((d) => d.person.id == personId).firstOrNull;

  /// Oldest visit owed first. Refused for more than the patient owes.
  List<(VisitState, double)> allocate(String personId, double amount) {
    final due = dueOf(personId);
    var left = _cents(amount);
    if (left <= 0) throw ArgumentError.value(amount, 'amount', 'Nothing to receive');
    if (due == null || left > _cents(due.owed)) throw ArgumentError.value(amount, 'amount', 'More than the patient owes');
    final out = <(VisitState, double)>[];
    for (final v in due.visits) {
      if (left <= 0) break;
      final take = math.min(left, _cents(v.owed));
      if (take <= 0) continue;
      out.add((v, _money(take)));
      left -= take;
    }
    return out;
  }

  /// A patient's visits, newest first.
  List<VisitState> history(String personId) => [
    for (final v in visits.reversed)
      if (v.visit.personId == personId) v,
  ];

  /// The patient's visit before [at], leaving out [except].
  VisitState? lastVisit(String personId, DateTime at, {String? except}) {
    for (final v in visits.reversed) {
      if (v.visit.personId == personId && v.id != except && v.at.isBefore(at)) return v;
    }
    return null;
  }

  /// Seen within the follow up days before [at]: the follow up fee is offered in place of the consultation fee.
  bool followUp(String personId, DateTime at, {String? except}) {
    final last = lastVisit(personId, at, except: except);
    if (last == null || details.followUpDays <= 0) return false;
    return daysBetween(last.day, dayOf(at)) <= details.followUpDays;
  }

  /// The age at the last visit that had one.
  int? ageOf(String personId) {
    for (final v in visits.reversed) {
      if (v.visit.personId == personId && v.visit.age != null) return v.visit.age;
    }
    return null;
  }

  DoctorShare shareOf(ClinicDoctor d, DateTime from, DateTime to) {
    final mine = [for (final v in visits) if (v.visit.doctorId == d.id) v];
    final inPeriod = [for (final v in mine) if (_within(v.at, from, to)) v];
    final paid = [for (final p in payouts) if (p.doctorId == d.id) p];
    final earned = mine.where((v) => !v.at.isAfter(now)).fold(0, (s, v) => s + v.shareCentsOf);
    final paidAll = paid.fold(0, (s, p) => s + _cents(p.amount));
    return DoctorShare(
      d,
      inPeriod.length,
      _money(inPeriod.fold(0, (s, v) => s + v.sums.charged)),
      _money(inPeriod.fold(0, (s, v) => s + v.shareCentsOf)),
      _money(paid.where((p) => _within(p.occurredAt, from, to)).fold(0, (s, p) => s + _cents(p.amount))),
      _money(earned - paidAll),
    );
  }

  List<DoctorShare> shares(DateTime from, DateTime to) => [for (final d in doctors) shareOf(d, from, to)];

  /// Each service: how many times it was given in [from, to) and its fees, before any discount.
  List<ServiceUse> serviceUse(DateTime from, DateTime to) {
    final times = <String, int>{}, amount = <String, int>{}, names = <String, String>{};
    for (final v in visits) {
      if (!_within(v.at, from, to)) continue;
      for (final l in v.lines) {
        final key = service(l.serviceId) == null ? 'name:${l.name.toLowerCase()}' : l.serviceId;
        names[key] ??= service(l.serviceId)?.name ?? l.name;
        times[key] = (times[key] ?? 0) + 1;
        amount[key] = (amount[key] ?? 0) + _cents(l.fee);
      }
    }
    final order = {for (final (i, s) in services.indexed) s.id: i};
    final keys = times.keys.toList()
      ..sort((a, b) {
        final d = (order[a] ?? 1 << 20).compareTo(order[b] ?? 1 << 20);
        return d != 0 ? d : names[a]!.toLowerCase().compareTo(names[b]!.toLowerCase());
      });
    return [for (final k in keys) (name: names[k]!, times: times[k]!, amount: _money(amount[k]!))];
  }

  List<ClinicReceipt> get receipts {
    final rows = <String, List<(VisitState, ClinicPayment)>>{};
    for (final v in visits) {
      for (final p in v.payments) {
        (rows[p.receiptId] ??= []).add((v, p));
      }
    }
    return [
      for (final MapEntry(:key, :value) in rows.entries)
        ClinicReceipt(key, person(value.first.$1.visit.personId), value..sort((a, b) => a.$1.at.compareTo(b.$1.at))),
    ]..sort((a, b) {
      final d = b.at.compareTo(a.at);
      return d != 0 ? d : b.first.createdAt.compareTo(a.first.createdAt);
    });
  }

  ClinicReceipt? receipt(String id) => receipts.where((r) => r.id == id).firstOrNull;

  DateTime? get firstMonth {
    final days = [for (final v in visits) v.at, for (final c in costs) c.occurredAt]..sort();
    return days.isEmpty ? null : monthOf(days.first);
  }

  static ClinicBook of({
    required ClinicDetails details,
    required List<ClinicDoctor> doctors,
    required List<ClinicService> services,
    required List<ClinicVisit> visits,
    required List<VisitLine> lines,
    required List<ClinicPayment> payments,
    List<ClinicCost> costs = const [],
    List<ClinicPayout> payouts = const [],
    required List<Person> people,
    DateTime? now,
  }) {
    final byPerson = {for (final p in people) p.id: p};
    final byDoctor = {for (final d in doctors) d.id: d};
    final linesOf = <String, List<VisitLine>>{};
    for (final l in lines) {
      (linesOf[l.visitId] ??= []).add(l);
    }
    final paidOf = <String, List<ClinicPayment>>{};
    for (final p in payments) {
      (paidOf[p.visitId] ??= []).add(p);
    }
    // Worked out, never stored: two devices taking visits offline cannot end with the same token.
    final ordered = [...visits]..sort((a, b) {
      final d = a.occurredAt.compareTo(b.occurredAt);
      if (d != 0) return d;
      final c = a.createdAt.compareTo(b.createdAt);
      return c != 0 ? c : a.id.compareTo(b.id);
    });
    final counter = <String, int>{};
    final states = [
      for (final v in ordered)
        VisitState(
          v,
          byPerson[v.personId],
          byDoctor[v.doctorId],
          (linesOf[v.id] ?? [])..sort((x, y) => x.sortOrder.compareTo(y.sortOrder)),
          (paidOf[v.id] ?? [])..sort((x, y) => x.occurredAt.compareTo(y.occurredAt)),
          counter.update('${dayCode(v.occurredAt)}|${v.doctorId}', (n) => n + 1, ifAbsent: () => 1),
        ),
    ];
    final docs = [...doctors]..sort((a, b) {
      if (a.active != b.active) return a.active ? -1 : 1;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    final names = [...people]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return ClinicBook(
      details,
      docs,
      [...services]..sort((a, b) => a.sortOrder != b.sortOrder ? a.sortOrder.compareTo(b.sortOrder) : a.name.compareTo(b.name)),
      states,
      [...costs]..sort((a, b) => b.occurredAt.compareTo(a.occurredAt)),
      [...payouts]..sort((a, b) => b.occurredAt.compareTo(a.occurredAt)),
      names,
      now ?? DateTime.now(),
    );
  }
}

String _first(String name) => name.trim().split(RegExp(r'\s+')).first;

String clinicName(ClinicDetails d, String account) => d.name.trim().isEmpty ? account : d.name.trim();

List<String> clinicLines(ClinicDetails d) => [d.address, d.phone];

String nextVisitText(VisitState v, String clinic) =>
    'Hello ${_first(v.name)}, a reminder from $clinic: your next visit is on ${Fmt.day(v.visit.nextOn!)}. Thank you.';

String duesAskText(PatientDue d, String clinic) =>
    'Hello ${_first(d.person.name)}, a reminder from $clinic: ${Fmt.money(d.owed)} is still to pay for '
    '${d.visits.length == 1 ? 'your visit of ${Fmt.dayShort(d.since)}' : '${d.visits.length} visits since ${Fmt.dayShort(d.since)}'}. Thank you.';

String nextDueText(VisitState v) => 'Due back today: ${v.name}, to see ${v.doctorName}';

MoneyReceipt visitReceipt(VisitState v, {required String issuer, List<String> issuerLines = const []}) => MoneyReceipt(
  title: 'Visit receipt',
  number: v.tokenText,
  date: v.at,
  issuer: issuer,
  issuerLines: issuerLines,
  payerLabel: 'Patient',
  payer: [v.name, if (v.visit.age case final age?) 'age $age'].join(', '),
  payerPhone: v.person?.phone ?? '',
  about: '${v.doctorName}, ${Fmt.dayShort(v.at)} at ${Fmt.time(v.at)}',
  lines: [
    for (final l in v.lines) (l.name, l.fee),
    if (v.sums.discount > 0)
      (
        [v.visit.free ? 'Free visit' : 'Discount', if (v.visit.reason.trim().isNotEmpty) v.visit.reason.trim()].join(': '),
        -v.discount,
      ),
  ],
  net: ('Charged', v.charged),
  amountLabel: 'Paid',
  amount: v.paid,
  outstandingLabel: 'Owed',
  outstanding: v.owed,
  note: [
    if (v.payments.isNotEmpty) {for (final p in v.payments) p.method.label}.join(', '),
    if (v.visit.nextOn case final next?) 'Next visit ${Fmt.dayShort(next)}',
  ].join('. '),
);

MoneyReceipt paymentReceipt(ClinicReceipt r, ClinicBook book, {required String issuer, List<String> issuerLines = const []}) {
  final left = r.rows.first.$1.visit.personId;
  return MoneyReceipt(
    title: 'Payment receipt',
    number: receiptNumber(r.id),
    date: r.at,
    issuer: issuer,
    issuerLines: issuerLines,
    payer: r.name,
    payerPhone: r.person?.phone ?? '',
    about: r.rows.length == 1 ? 'Visit of ${Fmt.dayShort(r.rows.first.$1.at)}' : '${r.rows.length} visits',
    lines: [for (final (v, p) in r.rows) ('Visit of ${Fmt.dayShort(v.at)}, ${v.services}', p.amount)],
    amount: r.amount,
    outstanding: book.dueOf(left)?.owed ?? 0,
    outstandingFor: 'earlier visits',
    note: [r.method.label, if (r.note.trim().isNotEmpty) r.note.trim()].join(', '),
  );
}

/// The morning of a next visit, while the patient has not come back since.
Future<List<DueItem>> clinicDue(LedgerRepository repo) async {
  final accounts = {
    for (final a in await repo.accounts())
      if (a.type == AccountType.clinic && a.canEdit) a.id: a.name,
  };
  if (accounts.isEmpty) return const [];
  final store = ClinicRepository(repo);
  final out = <DueItem>[];
  for (final MapEntry(key: id, value: name) in accounts.entries) {
    final book = await store.book(id);
    final latest = <String, VisitState>{};
    for (final v in book.visits) {
      latest[v.visit.personId] = v;
    }
    for (final v in latest.values) {
      final next = v.visit.nextOn;
      if (next == null || next.isBefore(book.today)) continue;
      out.add(DueItem(key: 'clinic:next:${v.id}', due: next, title: name, say: (_) => nextDueText(v), nudge: true));
    }
  }
  return out;
}
