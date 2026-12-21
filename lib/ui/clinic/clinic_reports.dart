import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/utils/formatters.dart';
import '../../state/clinic_controller.dart';
import '../../state/ledger_controller.dart';
import '../reports/type_report.dart';
import 'visit_pane.dart';

Widget clinicReport(String name) => _Provide(switch (name) {
  'clinic-doctors' => const _ByDoctor(),
  'clinic-services' => const _ByService(),
  'clinic-dues' => const _Dues(),
  _ => const _Daily(),
});

class _Provide extends StatelessWidget {
  final Widget child;

  const _Provide(this.child);

  @override
  Widget build(BuildContext context) {
    final id = context.select<LedgerController, String?>((l) => l.current?.id);
    return ChangeNotifierProvider(
      key: ValueKey(id),
      create: (_) => ClinicController(context.read<LedgerController>())..load(),
      child: child,
    );
  }
}

String _account(BuildContext context) => context.select<LedgerController, String>((l) => l.current?.name ?? '');

String _money(double v) => v.abs() < 0.005 ? '' : Fmt.money(v);

ReportTone _owedTone(double v) => v >= 0.005 ? ReportTone.bad : ReportTone.plain;

/// Each day of a month: patients, charged, discounts, collected and owed.
class _Daily extends StatefulWidget {
  const _Daily();

  @override
  State<_Daily> createState() => _DailyState();
}

class _DailyState extends State<_Daily> {
  Period _period = Period(kind: PeriodKind.monthly, anchor: DateTime.now());

  @override
  Widget build(BuildContext context) {
    final c = context.watch<ClinicController>();
    const title = 'Daily summary';
    if (c.loading) return const ReportView(title: title, doc: null);
    final book = c.book;
    final days = book.daily(_period.bounds!.$1);
    double sum(double Function(ClinicDay) f) => days.fold(0.0, (s, d) => s + f(d));
    final patients = days.fold(0, (s, d) => s + d.patients);
    final charged = sum((d) => d.charged), off = sum((d) => d.discounts), collected = sum((d) => d.collected), owed = sum((d) => d.owed);
    return ReportView(
      title: title,
      period: ReportPeriodBar(period: _period, kinds: const [PeriodKind.monthly], onChanged: (p) => setState(() => _period = p)),
      doc: ReportDoc(
        title: title,
        account: _account(context),
        period: _period.label,
        totals: [
          ReportTotal('Patients', '$patients'),
          ReportTotal('Charged', Fmt.money(charged)),
          ReportTotal('Collected', Fmt.money(collected), ReportTone.good),
          ReportTotal('Still owed', Fmt.money(owed), _owedTone(owed)),
        ],
        tables: [
          ReportTable(
            columns: const [
              ReportColumn('Day'),
              ReportColumn('Patients', number: true),
              ReportColumn('Charged', number: true),
              ReportColumn('Discounts', number: true),
              ReportColumn('Collected', number: true),
              ReportColumn('Owed', number: true),
            ],
            rows: [
              for (final d in days.reversed)
                [
                  ReportCell(Fmt.dayShort(d.day)),
                  ReportCell(d.patients == 0 ? '' : '${d.patients}'),
                  ReportCell(_money(d.charged)),
                  ReportCell(_money(d.discounts)),
                  ReportCell(_money(d.collected), ReportTone.good),
                  ReportCell(_money(d.owed), _owedTone(d.owed)),
                ],
            ],
            total: [
              const ReportCell('Total'),
              ReportCell('$patients'),
              ReportCell(Fmt.money(charged)),
              ReportCell(_money(off)),
              ReportCell(Fmt.money(collected), ReportTone.good),
              ReportCell(Fmt.money(owed), _owedTone(owed)),
            ],
            empty: 'No visits in ${_period.label}.',
          ),
        ],
      ),
    );
  }
}

/// Each doctor: patients, charged, share, paid to them and still owed to them.
class _ByDoctor extends StatefulWidget {
  const _ByDoctor();

  @override
  State<_ByDoctor> createState() => _ByDoctorState();
}

class _ByDoctorState extends State<_ByDoctor> {
  Period _period = Period(kind: PeriodKind.monthly, anchor: DateTime.now());

  @override
  Widget build(BuildContext context) {
    final c = context.watch<ClinicController>();
    const title = 'By doctor';
    if (c.loading) return const ReportView(title: title, doc: null);
    final (from, to) = _period.bounds!;
    final rows = [
      for (final s in c.book.shares(from, to))
        if (s.patients > 0 || s.paidInPeriod >= 0.005 || s.owed.abs() >= 0.005 || s.doctor.active) s,
    ];
    double sum(double Function(DoctorShare) f) => rows.fold(0.0, (s, r) => s + f(r));
    final patients = rows.fold(0, (s, r) => s + r.patients);
    final charged = sum((r) => r.charged), share = sum((r) => r.share), paid = sum((r) => r.paidInPeriod), owed = sum((r) => r.owed);
    return ReportView(
      title: title,
      period: ReportPeriodBar(
        period: _period,
        kinds: const [PeriodKind.monthly, PeriodKind.yearly],
        onChanged: (p) => setState(() => _period = p),
      ),
      doc: ReportDoc(
        title: title,
        account: _account(context),
        period: _period.label,
        totals: [
          ReportTotal('Patients', '$patients'),
          ReportTotal('Charged', Fmt.money(charged)),
          ReportTotal('Doctors\' share', Fmt.money(share)),
          ReportTotal('Owed to doctors now', Fmt.money(owed), _owedTone(owed)),
        ],
        tables: [
          ReportTable(
            columns: const [
              ReportColumn('Doctor'),
              ReportColumn('Share rule'),
              ReportColumn('Patients', number: true),
              ReportColumn('Charged', number: true),
              ReportColumn('Share', number: true),
              ReportColumn('Paid to them', number: true),
              ReportColumn('Owed to them now', number: true),
            ],
            rows: [
              for (final r in rows)
                [
                  ReportCell(r.doctor.active ? r.doctor.name : '${r.doctor.name} (left)'),
                  ReportCell(shareText(r.doctor.rule)),
                  ReportCell(r.patients == 0 ? '' : '${r.patients}'),
                  ReportCell(_money(r.charged)),
                  ReportCell(_money(r.share)),
                  ReportCell(_money(r.paidInPeriod), ReportTone.good),
                  ReportCell(_money(r.owed), _owedTone(r.owed)),
                ],
            ],
            total: [
              const ReportCell('Total'),
              ReportCell.blank,
              ReportCell('$patients'),
              ReportCell(Fmt.money(charged)),
              ReportCell(Fmt.money(share)),
              ReportCell(Fmt.money(paid), ReportTone.good),
              ReportCell(Fmt.money(owed), _owedTone(owed)),
            ],
            empty: 'No doctors yet.',
          ),
        ],
      ),
    );
  }
}

/// Each service: how many times it was given and its fees.
class _ByService extends StatefulWidget {
  const _ByService();

  @override
  State<_ByService> createState() => _ByServiceState();
}

class _ByServiceState extends State<_ByService> {
  Period _period = Period(kind: PeriodKind.monthly, anchor: DateTime.now());

  @override
  Widget build(BuildContext context) {
    final c = context.watch<ClinicController>();
    const title = 'By service';
    if (c.loading) return const ReportView(title: title, doc: null);
    final (from, to) = _period.bounds!;
    final use = c.book.serviceUse(from, to);
    final times = use.fold(0, (s, u) => s + u.times);
    final amount = use.fold(0.0, (s, u) => s + u.amount);
    final top = [...use]..sort((a, b) => b.times.compareTo(a.times));
    return ReportView(
      title: title,
      period: ReportPeriodBar(
        period: _period,
        kinds: const [PeriodKind.monthly, PeriodKind.yearly],
        onChanged: (p) => setState(() => _period = p),
      ),
      doc: ReportDoc(
        title: title,
        account: _account(context),
        period: _period.label,
        totals: [
          ReportTotal('Services given', '$times'),
          ReportTotal('Fees', Fmt.money(amount)),
          ReportTotal('Most given', top.isEmpty ? 'None' : top.first.name),
        ],
        tables: [
          ReportTable(
            columns: const [ReportColumn('Service'), ReportColumn('Times', number: true), ReportColumn('Amount', number: true)],
            rows: [
              for (final u in use) [ReportCell(u.name), ReportCell('${u.times}'), ReportCell(Fmt.money(u.amount))],
            ],
            total: [const ReportCell('Total'), ReportCell('$times'), ReportCell(Fmt.money(amount))],
            empty: 'No services given in ${_period.label}.',
          ),
        ],
      ),
    );
  }
}

/// Patients who owe, how much and since when.
class _Dues extends StatelessWidget {
  const _Dues();

  @override
  Widget build(BuildContext context) {
    final c = context.watch<ClinicController>();
    const title = 'Patient dues';
    if (c.loading) return const ReportView(title: title, doc: null);
    final book = c.book;
    final dues = book.dues;
    final owed = dues.fold(0.0, (s, d) => s + d.owed);
    final visits = dues.fold(0, (s, d) => s + d.visits.length);
    final month = dayAfter(book.today, -30);
    final old = dues.where((d) => d.since.isBefore(month)).fold(0.0, (s, d) => s + d.owed);
    return ReportView(
      title: title,
      doc: ReportDoc(
        title: title,
        account: _account(context),
        period: 'As of ${Fmt.dayShort(book.today)}',
        totals: [
          ReportTotal('Owed', Fmt.money(owed), _owedTone(owed)),
          ReportTotal('Patients owing', '${dues.length}'),
          ReportTotal('Owing over 30 days', Fmt.money(old), _owedTone(old)),
        ],
        tables: [
          ReportTable(
            columns: const [
              ReportColumn('Patient'),
              ReportColumn('Phone'),
              ReportColumn('Visits', number: true),
              ReportColumn('Since'),
              ReportColumn('Owed', number: true),
            ],
            rows: [
              for (final d in dues)
                [
                  ReportCell(d.person.name),
                  ReportCell(d.person.phone),
                  ReportCell('${d.visits.length}'),
                  ReportCell(Fmt.dayShort(d.since)),
                  ReportCell(Fmt.money(d.owed), ReportTone.bad),
                ],
            ],
            total: dues.isEmpty
                ? null
                : [const ReportCell('Total'), ReportCell.blank, ReportCell('$visits'), ReportCell.blank, ReportCell(Fmt.money(owed), ReportTone.bad)],
            empty: 'Nobody owes anything.',
            onTap: (r) => openVisitPage(context, dues[r].visits.first.id),
          ),
        ],
      ),
    );
  }
}
