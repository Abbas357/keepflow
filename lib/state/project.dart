import '../core/utils/days.dart';
import '../core/utils/formatters.dart';
import '../data/models/models.dart';
import '../services/receipt.dart';
import 'group.dart' show fromCents, toCents;

export '../core/utils/days.dart';

int _cents(Iterable<double> amounts) => amounts.fold(0, (s, a) => s + toCents(a));

/// A heading planned at nothing has no budget to go over.
class HeadingState {
  final ProjectHeading? heading;
  final double planned;
  final double spent;
  final int costs;

  const HeadingState({required this.heading, required this.planned, required this.spent, required this.costs});

  String get id => heading?.id ?? '';
  String get name => heading?.name ?? 'No heading';
  bool get budgeted => planned >= 0.005;

  double get left => fromCents(toCents(planned) - toCents(spent));
  bool get over => budgeted && left <= -0.005;
  double get overBy => over ? -left : 0;

  double get used => budgeted ? spent / planned : 0;
}

enum ProjectLineKind { cost, receipt, price }

class ProjectLine {
  final ProjectCost? cost;
  final ProjectReceipt? receipt;
  final ProjectPriceChange? change;

  final ProjectHeading? heading;

  final double priceAfter;

  const ProjectLine._({this.cost, this.receipt, this.change, this.heading, this.priceAfter = 0});

  ProjectLineKind get kind => cost != null
      ? ProjectLineKind.cost
      : receipt != null
      ? ProjectLineKind.receipt
      : ProjectLineKind.price;

  String get id => cost?.id ?? receipt?.id ?? change!.id;
  DateTime get at => cost?.occurredAt ?? receipt?.occurredAt ?? change!.occurredAt;
  DateTime get _made => cost?.createdAt ?? receipt?.createdAt ?? change!.createdAt;

  double get amount => cost?.amount ?? receipt?.amount ?? change!.amount;
  String get note => cost?.note ?? receipt?.note ?? change!.reason;
}

/// Money is added up in whole cents.
class ProjectBook {
  final Project? project;
  final Person? client;
  final List<ProjectHeading> headings;

  final List<ProjectPriceChange> changes;
  final List<ProjectCost> costs;
  final List<ProjectReceipt> receipts;

  ProjectBook._({
    required this.project,
    required this.client,
    required this.headings,
    required this.changes,
    required this.costs,
    required this.receipts,
  });

  static final empty = ProjectBook._(project: null, client: null, headings: const [], changes: const [], costs: const [], receipts: const []);

  factory ProjectBook.of({
    required Project? project,
    List<Person> people = const [],
    List<ProjectHeading> headings = const [],
    List<ProjectPriceChange> changes = const [],
    List<ProjectCost> costs = const [],
    List<ProjectReceipt> receipts = const [],
  }) {
    int byTime(DateTime a, DateTime b, DateTime ma, DateTime mb) => a != b ? a.compareTo(b) : ma.compareTo(mb);
    return ProjectBook._(
      project: project,
      client: people.where((p) => p.id == project?.clientId).firstOrNull,
      headings: [...headings]..sort((a, b) => a.sortOrder != b.sortOrder ? a.sortOrder - b.sortOrder : a.createdAt.compareTo(b.createdAt)),
      changes: [...changes]..sort((a, b) => byTime(a.occurredAt, b.occurredAt, a.createdAt, b.createdAt)),
      costs: [...costs]..sort((a, b) => byTime(a.occurredAt, b.occurredAt, a.createdAt, b.createdAt)),
      receipts: [...receipts]..sort((a, b) => byTime(a.occurredAt, b.occurredAt, a.createdAt, b.createdAt)),
    );
  }

  bool get setUp => project != null;
  bool get finished => project?.finished ?? false;
  String get clientName => client?.name ?? '';

  double get firstPrice => project?.price ?? 0;

  double get agreed => fromCents(toCents(firstPrice) + _cents(changes.map((c) => c.amount)));

  double agreedAt(DateTime at) => fromCents(
    toCents(firstPrice) + _cents([
      for (final c in changes)
        if (!c.occurredAt.isAfter(at)) c.amount,
    ]),
  );

  double get received => fromCents(_cents(receipts.map((r) => r.amount)));

  /// Below zero when they paid more.
  double get toCome => fromCents(toCents(agreed) - toCents(received));

  double get spent => fromCents(_cents(costs.map((c) => c.amount)));

  double get budget => fromCents(_cents(headings.map((h) => h.planned)));
  bool get budgeted => budget >= 0.005;

  /// Below zero when over budget.
  double get budgetLeft => fromCents(toCents(budget) - toCents(spent));

  double get overBudget => budgeted && spent - budget >= 0.005 ? fromCents(toCents(spent) - toCents(budget)) : 0;

  double get profit => fromCents(toCents(received) - toCents(spent));

  double? get expectedProfit => budgeted ? fromCents(toCents(agreed) - toCents(budget)) : null;

  late final List<HeadingState> byHeading = () {
    final known = {for (final h in headings) h.id};
    HeadingState of(ProjectHeading? h) {
      final under = [
        for (final c in costs)
          if (h == null ? !known.contains(c.headingId) : c.headingId == h.id) c.amount,
      ];
      return HeadingState(heading: h, planned: h?.planned ?? 0, spent: fromCents(_cents(under)), costs: under.length);
    }

    final none = of(null);
    return [for (final h in headings) of(h), if (none.costs > 0) none];
  }();

  List<HeadingState> get overHeadings => [for (final h in byHeading) if (h.over) h];

  HeadingState? headingState(String id) => byHeading.where((h) => h.id == id).firstOrNull;

  ProjectHeading? heading(String? id) => headings.where((h) => h.id == id).firstOrNull;

  List<(ProjectPriceChange, double)> get priceSteps {
    var cents = toCents(firstPrice);
    return [
      for (final c in changes) (c, fromCents(cents += toCents(c.amount))),
    ];
  }

  List<ProjectLine> lines({ProjectLineKind? kind, String? heading}) {
    final known = {for (final h in headings) h.id: h};
    final steps = {for (final (c, after) in priceSteps) c.id: after};
    final all = [
      if (kind == null || kind == ProjectLineKind.cost)
        for (final c in costs)
          if (heading == null || (heading.isEmpty ? !known.containsKey(c.headingId) : c.headingId == heading))
            ProjectLine._(cost: c, heading: known[c.headingId]),
      if (heading == null && (kind == null || kind == ProjectLineKind.receipt))
        for (final r in receipts) ProjectLine._(receipt: r),
      if (heading == null && (kind == null || kind == ProjectLineKind.price))
        for (final c in changes) ProjectLine._(change: c, priceAfter: steps[c.id] ?? 0),
    ];
    return all..sort((a, b) => a.at != b.at ? b.at.compareTo(a.at) : b._made.compareTo(a._made));
  }

  ProjectLine? line(String id) => lines().where((l) => l.id == id).firstOrNull;

  int? daysLeft(DateTime now) {
    final end = project?.endOn;
    if (end == null || finished) return null;
    return daysBetween(now, end);
  }
}

String daysLeftText(int days) => switch (days) {
  0 => 'Ends today',
  1 => 'Ends tomorrow',
  > 1 => 'Ends in $days days',
  -1 => '1 day past the end day',
  _ => '${-days} days past the end day',
};

class ProjectStatement {
  final String issuer;
  final List<String> issuerLines;
  final String project;
  final String client;
  final String clientPhone;
  final DateTime date;
  final double firstPrice;

  final List<(DateTime, String, double)> changes;
  final double agreed;

  final List<(DateTime, String, double)> payments;
  final double received;

  const ProjectStatement({
    required this.issuer,
    this.issuerLines = const [],
    required this.project,
    required this.client,
    this.clientPhone = '',
    required this.date,
    required this.firstPrice,
    required this.changes,
    required this.agreed,
    required this.payments,
    required this.received,
  });

  /// Below zero when the client paid more than the price.
  double get due => fromCents(toCents(agreed) - toCents(received));

  String get dueLabel => due <= -0.005 ? 'Paid more than the price' : 'Balance due';

  static String line((DateTime, String, double) l, {bool signed = false}) {
    final (day, note, amount) = l;
    return '${Fmt.dayShort(day)}${note.isEmpty ? '' : ', $note'}: ${Fmt.money(amount, signed: signed)}';
  }

  String get text {
    final b = StringBuffer()
      ..writeln(issuer)
      ..writeln('Statement for $project, ${Fmt.dayShort(date)}');
    if (client.isNotEmpty) b.writeln('To $client');
    b
      ..writeln()
      ..writeln('Price agreed: ${Fmt.money(firstPrice)}');
    for (final c in changes) {
      b.writeln(line(c, signed: true));
    }
    if (changes.isNotEmpty) b.writeln('Price now: ${Fmt.money(agreed)}');
    b.writeln();
    if (payments.isEmpty) {
      b.writeln('No payments received yet.');
    } else {
      b.writeln('Payments received:');
      for (final p in payments) {
        b.writeln(line(p));
      }
      b.writeln('Total received: ${Fmt.money(received)}');
    }
    b
      ..writeln()
      ..writeln('$dueLabel: ${Fmt.money(due.abs())}')
      ..writeln()
      ..write('Thank you');
    return b.toString();
  }
}

ProjectStatement projectStatement(
  ProjectBook b, {
  required String name,
  required String issuer,
  List<String> issuerLines = const [],
  DateTime? date,
}) => ProjectStatement(
  issuer: issuer,
  issuerLines: issuerLines,
  project: name,
  client: b.clientName,
  clientPhone: b.client?.phone ?? '',
  date: date ?? DateTime.now(),
  firstPrice: b.firstPrice,
  changes: [for (final c in b.changes) (c.occurredAt, c.reason, c.amount)],
  agreed: b.agreed,
  payments: [for (final r in b.receipts) (r.occurredAt, r.note, r.amount)],
  received: b.received,
);

MoneyReceipt? projectReceipt(
  ProjectBook b,
  String receiptId, {
  required String name,
  required String issuer,
  List<String> issuerLines = const [],
}) {
  final i = b.receipts.indexWhere((r) => r.id == receiptId);
  if (i < 0) return null;
  final r = b.receipts[i];
  final agreed = b.agreedAt(r.occurredAt);
  final before = fromCents(_cents([for (final p in b.receipts.take(i)) p.amount]));
  return MoneyReceipt(
    title: 'Payment receipt',
    number: receiptNumber(r.id),
    date: r.occurredAt,
    issuer: issuer,
    issuerLines: issuerLines,
    payer: b.clientName.isEmpty ? 'The client' : b.clientName,
    payerPhone: b.client?.phone ?? '',
    about: name,
    lines: [('Agreed price', agreed), if (before >= 0.005) ('Received before', before)],
    amountLabel: 'Received now',
    amount: r.amount,
    outstandingLabel: 'Balance due',
    outstanding: fromCents(toCents(agreed) - toCents(before) - toCents(r.amount)),
    note: r.note,
  );
}
