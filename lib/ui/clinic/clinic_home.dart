import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/responsive.dart';
import '../../services/ads/ads.dart';
import '../../services/cloud_sync.dart';
import '../../state/clinic_controller.dart';
import '../../state/ledger_controller.dart';
import '../../state/settings_controller.dart';
import '../dues/dues_bar.dart';
import '../home/widgets/account_switcher.dart';
import '../navigation/app_menu.dart';
import '../people/send_reminder.dart';
import '../sharing/invite_widgets.dart';
import '../sharing/notifications_page.dart';
import '../widgets/common.dart';
import '../widgets/lazy_rows.dart';
import 'clinic_widgets.dart';
import 'money_pages.dart';
import 'receive_form.dart';
import 'setup_forms.dart';
import 'visit_form.dart';
import 'visit_pane.dart';

// Its reports come in the same download as the type (lib/ui/parts.dart).
export 'clinic_reports.dart' show clinicReport;

class ClinicHome extends StatelessWidget {
  const ClinicHome({super.key});

  @override
  Widget build(BuildContext context) {
    final id = context.select<LedgerController, String?>((l) => l.current?.id);
    return ChangeNotifierProvider(
      key: ValueKey(id),
      create: (_) => ClinicController(context.read<LedgerController>())..load(),
      child: const _ClinicView(),
    );
  }
}

class _ClinicView extends StatefulWidget {
  const _ClinicView();

  @override
  State<_ClinicView> createState() => _ClinicViewState();
}

class _ClinicViewState extends State<_ClinicView> {
  static const _beside = 900.0;

  String? _selected;
  String? _doctor;
  bool _wide = false;
  DateTime _day = dayOf(DateTime.now());

  ClinicController get _c => context.read<ClinicController>();

  bool _writable() {
    if (_c.canEdit) return true;
    toast(context, 'You can only view this account.');
    return false;
  }

  void _open(VisitState v) {
    if (_wide) {
      setState(() {
        _selected = v.id;
        _day = v.day;
      });
      return;
    }
    openVisitPage(context, v.id);
  }

  Future<void> _new() async {
    if (!_writable()) return;
    if (!_c.book.setUp) {
      await openClinicSetup(context);
      return;
    }
    final saved = await openVisitForm(context, day: _day == _c.book.today ? null : _day, doctorId: _doctor);
    if (saved != null && mounted) {
      setState(() {
        _day = dayOf(saved.occurredAt);
        if (_wide) _selected = saved.id;
      });
    }
  }

  void _receive() {
    if (!_writable()) return;
    if (_c.book.dues.isEmpty) {
      toast(context, 'Nobody owes anything.');
      return;
    }
    final chosen = _wide && _selected != null ? _c.visit(_selected!) : null;
    openReceiveForm(context, personId: chosen != null && _c.book.dueOf(chosen.visit.personId) != null ? chosen.visit.personId : null);
  }

  void _seen(VisitState v) {
    if (_writable()) _c.setSeen(v, seen: !v.seen);
  }

  void _menu(String v) => switch (v) {
    'close' => showCloseDay(context, _day),
    'dues' => openDuesPage(context),
    'doctors' => openDoctorsPage(context),
    'costs' => openCostsPage(context),
    'services' => openServices(context),
    'details' => openDetailsForm(context),
    _ => null,
  };

  @override
  Widget build(BuildContext context) {
    final c = context.watch<ClinicController>();
    final settings = context.watch<SettingsController>();
    final dark = settings.isDark(context);
    final menuButton = MediaQuery.sizeOf(context).width < Breakpoints.desktop;
    final book = c.book;
    final day = book.day(_day);
    final doctors = day.byDoctor;
    final doctor = doctors.any((d) => d.doctor?.id == _doctor) ? _doctor : null;
    final tokens = doctor == null ? day.visits : book.onDay(_day, doctorId: doctor);
    final back = book.dueBack(_day);

    PopupMenuItem<String> item(String value, IconData icon, String text) =>
        PopupMenuItem(value: value, height: menuRowHeight, child: MoreRow(leading: Icon(icon), title: Text(text)));

    final appBar = AppBar(
      automaticallyImplyLeading: false,
      leading: menuButton ? const MenuButton() : null,
      titleSpacing: menuButton ? 0 : 20,
      title: const AccountTitle(),
      actions: [
        if (context.watch<CloudSync?>()?.signedIn ?? false) const NotificationBell(),
        IconButton(
          tooltip: dark ? 'Light mode' : 'Dark mode',
          icon: Icon(dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined),
          onPressed: () => settings.toggleDark(context),
        ),
        if (book.setUp)
          PopupMenuButton<String>(
            tooltip: 'More',
            onSelected: _menu,
            itemBuilder: (_) => [
              item('close', Icons.point_of_sale_outlined, 'Close the day'),
              item('dues', Icons.pending_actions_outlined, 'Patients who owe'),
              item('doctors', Icons.medical_services_outlined, 'Doctors and shares'),
              item('costs', Icons.receipt_outlined, 'Costs'),
              item('services', Icons.list_alt_rounded, 'Services and fees'),
              item('details', Icons.storefront_outlined, 'Clinic details'),
            ],
          ),
        const SizedBox(width: 4),
      ],
    );

    Widget tokenList() => _Tokens(
      visits: tokens,
      selected: _wide ? _selected : null,
      showDoctor: doctor == null && doctors.length > 1,
      onOpen: _open,
      onSeen: c.canEdit ? _seen : null,
    );

    Widget top() => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DayBar(
          day: _day,
          today: book.today,
          onDay: (d) => setState(() {
            _day = d;
            _selected = null;
          }),
        ),
        const SizedBox(height: 6),
        _DayCard(day: day, onClose: () => showCloseDay(context, _day)),
        if (doctors.length > 1) ...[
          const SizedBox(height: 10),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                ChoiceChip(
                  label: Text('All  ${day.patients}'),
                  selected: doctor == null,
                  showCheckmark: false,
                  onSelected: (_) => setState(() => _doctor = null),
                ),
                for (final d in doctors) ...[
                  const SizedBox(width: 8),
                  ChoiceChip(
                    label: Text('${d.name}  ${d.patients}'),
                    selected: doctor != null && d.doctor?.id == doctor,
                    showCheckmark: false,
                    onSelected: (_) => setState(() => _doctor = d.doctor?.id),
                  ),
                ],
              ],
            ),
          ),
        ],
        if (back.isNotEmpty) ...[
          const SizedBox(height: 10),
          _DueBack(visits: back, today: _day == book.today),
        ],
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 16, 4, 8),
          child: Text(
            tokens.isEmpty ? 'No patients' : 'Tokens  ${tokens.length}${day.waiting > 0 && doctor == null ? ', ${day.waiting} waiting' : ''}',
            style: Theme.of(context).textTheme.titleSmall?.copyWith(color: context.cash.muted),
          ),
        ),
      ],
    );

    Widget empty() => Padding(
      padding: const EdgeInsets.symmetric(vertical: 28),
      child: Column(
        children: [
          Text(
            _day == book.today ? 'No patient yet today.' : 'No patient on this day.',
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: context.cash.muted),
            textAlign: TextAlign.center,
          ),
          if (c.canEdit) ...[
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: _new,
              style: FilledButton.styleFrom(backgroundColor: clinicColors(context).add),
              icon: const Icon(newVisitIcon),
              label: const Text('New visit'),
            ),
          ],
        ],
      ),
    );

    final body = c.loading
        ? const Center(child: CircularProgressIndicator())
        : Column(
            children: [
              const InvitationBanner(),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, box) {
                    final wide = box.maxWidth >= _beside;
                    if (wide != _wide) {
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        if (mounted) setState(() => _wide = wide);
                      });
                    }
                    if (!book.setUp) {
                      return EmptyState(
                        icon: Icons.local_hospital_outlined,
                        title: 'Run your clinic',
                        message:
                            'Add your doctors and their share, and your services with their fees. '
                            'Then take each patient with a token, collect fees, and see what each doctor is owed.',
                        action: c.canEdit
                            ? FilledButton.icon(
                                onPressed: () => openClinicSetup(context),
                                icon: const Icon(Icons.add_rounded),
                                label: const Text('Set up the clinic'),
                              )
                            : null,
                      );
                    }
                    final side = context.isPhone ? 12.0 : 16.0;
                    if (!wide) {
                      return ListView(
                        padding: EdgeInsets.fromLTRB(side, 8, side, 16).clearOfSystemBars(context),
                        children: [top(), if (tokens.isEmpty) empty() else tokenList()],
                      );
                    }
                    final selected = _selected != null && book.visit(_selected!) != null ? _selected : tokens.firstOrNull?.id;
                    final left = box.maxWidth >= 1340 ? 460.0 : 400.0;
                    return Row(
                      children: [
                        SizedBox(
                          width: left,
                          child: ListView(
                            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                            children: [top(), if (tokens.isEmpty) empty() else tokenList()],
                          ),
                        ),
                        VerticalDivider(width: 1, color: Theme.of(context).dividerTheme.color),
                        Expanded(
                          child: Align(
                            alignment: Alignment.topLeft,
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 780),
                              child: selected == null
                                  ? const EmptyState(
                                      icon: Icons.person_search_outlined,
                                      title: 'No visit chosen',
                                      message: 'Choose a token to see the visit and the patient\'s earlier visits.',
                                    )
                                  : VisitPane(
                                      key: ValueKey(selected),
                                      visitId: selected,
                                      onGone: () => setState(() => _selected = null),
                                      onOpen: (id) => setState(() {
                                        _selected = id;
                                        _day = book.visit(id)?.day ?? _day;
                                      }),
                                    ),
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
              if (book.setUp)
                DuesBar(
                  canEdit: c.canEdit,
                  collect: (
                    label: 'Receive payment',
                    tip: 'Record money received (Ctrl+I)',
                    icon: collectIcon,
                    color: clinicColors(context).collect,
                    onTap: _receive,
                  ),
                  add: (
                    label: 'New visit',
                    tip: 'Take a patient (Ctrl+N)',
                    icon: newVisitIcon,
                    color: clinicColors(context).add,
                    onTap: _new,
                  ),
                  labels: (_day == book.today ? 'Charged today' : 'Charged', 'Collected', 'Owed', 'All dues'),
                  expected: day.charged,
                  collected: day.collected,
                  outstanding: day.owed,
                  arrears: book.owedTotal,
                  footer: const AdBanner(),
                ),
            ],
          );

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyI, control: true): _receive,
        const SingleActivator(LogicalKeyboardKey.keyN, control: true): _new,
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(appBar: appBar, drawer: menuButton ? const AppMenu() : null, body: body),
      ),
    );
  }
}

/// The day's numbers: patients, collected, discounts and owed.
class _DayCard extends StatelessWidget {
  final ClinicDay day;
  final VoidCallback onClose;

  const _DayCard({required this.day, required this.onClose});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = context.cash;

    Widget figure(String value, String label, Color? color) => Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(value, style: moneyStyle(t.titleLarge, weight: FontWeight.w800, color: color)),
          Text(label, style: t.labelSmall?.copyWith(color: c.muted)),
        ],
      ),
    );

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                figure('${day.patients}', day.patients == 1 ? 'patient' : 'patients', null),
                figure(Fmt.compact(day.collected), 'collected', day.collected >= 0.005 ? c.inText : null),
                figure(Fmt.compact(day.discounts), 'discounts', null),
                figure(Fmt.compact(day.owed), 'owed', day.owed >= 0.005 ? c.outText : null),
              ],
            ),
            if (day.byDoctor.length > 1) ...[
              const SizedBox(height: 8),
              Text(
                [for (final d in day.byDoctor) '${d.name} ${d.patients}'].join('  ·  '),
                style: t.bodySmall?.copyWith(color: c.muted),
              ),
            ],
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: onClose,
                icon: const Icon(Icons.point_of_sale_outlined, size: 18),
                label: Text('Close the day: ${Fmt.money(day.drawer)} in cash'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Patients told to come back on this day who have not come yet.
class _DueBack extends StatelessWidget {
  final List<VisitState> visits;
  final bool today;

  const _DueBack({required this.visits, required this.today});

  @override
  Widget build(BuildContext context) {
    final c = context.read<ClinicController>();
    final country = context.read<SettingsController>().country;
    final t = Theme.of(context).textTheme;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 4, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.event_repeat_rounded, size: 18, color: Theme.of(context).colorScheme.primary),
                const SizedBox(width: 8),
                Text(today ? 'Due back today  ${visits.length}' : 'Due back this day  ${visits.length}', style: t.labelLarge),
              ],
            ),
            for (final v in visits)
              Row(
                children: [
                  Expanded(
                    child: InkWell(
                      onTap: () => openVisitPage(context, v.id),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Text('${v.name}, to see ${v.doctorName}', style: t.bodyMedium),
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Send a reminder',
                    icon: const Icon(Icons.notifications_active_outlined, size: 20),
                    onPressed: () => showSendReminder(
                      context,
                      person: v.person,
                      title: 'Remind about the next visit',
                      subject: 'Your next visit',
                      message: nextVisitText(v, c.issuer),
                      country: country,
                    ),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

class _Tokens extends StatelessWidget {
  final List<VisitState> visits;
  final String? selected;
  final bool showDoctor;
  final ValueChanged<VisitState> onOpen;
  final ValueChanged<VisitState>? onSeen;

  const _Tokens({
    required this.visits,
    required this.selected,
    required this.showDoctor,
    required this.onOpen,
    required this.onSeen,
  });

  @override
  Widget build(BuildContext context) => Column(
    children: [
      for (final (i, v) in visits.indexed)
        CardRow(
          index: i,
          count: visits.length,
          divider: Divider(height: 1, indent: 70, color: context.cash.hairline),
          child: VisitTile(
            visit: v,
            selected: v.id == selected,
            showDoctor: showDoctor,
            onTap: () => onOpen(v),
            onSeen: onSeen == null ? null : () => onSeen!(v),
          ),
        ),
    ],
  );
}
