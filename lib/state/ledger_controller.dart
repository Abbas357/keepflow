import 'package:flutter/material.dart';

import '../data/models/models.dart';
import '../data/repositories/ledger_repository.dart';
import 'debts.dart';
import 'period.dart';
import 'settings_controller.dart';

enum SortField { date, notes }

class Totals {
  final double cashIn;
  final double cashOut;
  final int count;

  const Totals(this.cashIn, this.cashOut, this.count);

  double get balance => cashIn - cashOut;

  static Totals of(Iterable<Entry> entries) {
    var i = 0.0, o = 0.0, n = 0;
    for (final e in entries) {
      if (e.isIn) {
        i += e.amount;
      } else {
        o += e.amount;
      }
      n++;
    }
    return Totals(i, o, n);
  }
}

class LedgerController extends ChangeNotifier {
  final LedgerRepository repo;
  final SettingsController settings;

  LedgerController(this.repo, this.settings) {
    settings.addListener(_onSettings);
  }

  bool loading = true;
  List<Account> accounts = [];
  Account? current;

  List<Entry> _entries = [];

  Map<String, double> _running = {};

  List<Person> _people = const [];
  DebtBook _debts = DebtBook.empty;

  List<Person> get people => _people;
  DebtBook get debts => _debts;

  /// Bumped on every write so pages that load their own data know to reload.
  int revision = 0;

  PeriodKind _kind = PeriodKind.all;
  DateTime _anchor = DateTime.now();
  DateTimeRange? _range;
  String search = '';
  SortField sortField = SortField.date;
  bool ascending = false;

  Period get period => Period(
    kind: _kind,
    anchor: _anchor,
    range: _range,
    weekStart: settings.weekStart,
  );

  /// A cash book this person may write to. Other types open their own screens, or a notice to update.
  bool get canEdit => (current?.canEdit ?? false) && (current?.isCashBook ?? false);

  bool get canEditDebts => current?.type == AccountType.debt && (current?.canEdit ?? false);

  void _onSettings() {
    repo.actor = Actor(settings.userId, settings.displayName);
    notifyListeners();
  }

  @override
  void dispose() {
    settings.removeListener(_onSettings);
    super.dispose();
  }

  Future<void> load() async {
    accounts = await repo.accounts();
    if (accounts.isEmpty) {
      await repo.createAccount('Personal');
      accounts = await repo.accounts();
    }
    final last = settings.lastAccountId;
    current = accounts.firstWhere(
      (a) => a.id == last,
      orElse: () => accounts.first,
    );
    await _loadEntries();
    loading = false;
    notifyListeners();
  }

  Future<void> _loadEntries() async {
    final acc = current;
    if (acc != null) settings.saveLastType(acc.typeCode);
    _entries = acc == null ? [] : await repo.entries(accountId: acc.id);
    var bal = 0.0;
    _running = {
      for (final e in _entries) e.id: bal += e.signed,
    };
    if (acc?.type == AccountType.debt) {
      _people = await repo.people(accountId: acc!.id);
      _debts = DebtBook.of(_people, await repo.debtEntries(accountId: acc.id));
    } else {
      _people = const [];
      _debts = DebtBook.empty;
    }
  }

  Future<void> _refresh() async {
    revision++;
    accounts = await repo.accounts();
    if (current != null) {
      current = accounts.where((a) => a.id == current!.id).firstOrNull ??
          (accounts.isEmpty ? null : accounts.first);
    }
    await _loadEntries();
    notifyListeners();
  }

  Future<void> reload() async {
    loading = true;
    notifyListeners();
    await load();
    revision++;
    notifyListeners();
  }

  Future<void> syncArrived() async {
    accounts = await repo.accounts();
    if (accounts.isEmpty) {
      await repo.createAccount('Personal');
      accounts = await repo.accounts();
    }
    current = accounts.where((a) => a.id == current?.id).firstOrNull ??
        accounts.where((a) => a.id == settings.lastAccountId).firstOrNull ??
        accounts.first;
    await _loadEntries();
    revision++;
    notifyListeners();
  }

  Future<void> selectAccount(Account a) async {
    current = a;
    await settings.setLastAccount(a.id);
    await _loadEntries();
    notifyListeners();
  }

  Future<Account> createAccount(
    String name, {
    String description = '',
    AccountType type = AccountType.expense,
  }) async {
    final a = await repo.createAccount(name, description: description, type: type);
    await _refresh();
    return a;
  }

  Future<void> renameAccount(Account a, String name, {String? description}) async {
    await repo.updateAccount(a.copyWith(name: name, description: description));
    await _refresh();
  }

  Future<void> deleteAccount(Account a) async {
    await repo.deleteAccount(a.id);
    if (current?.id == a.id) current = null;
    accounts = await repo.accounts();
    if (accounts.isEmpty) {
      await repo.createAccount('Personal');
      accounts = await repo.accounts();
    }
    current ??= accounts.first;
    await settings.setLastAccount(current!.id);
    await _refresh();
  }

  Future<void> reorderAccounts(int oldIndex, int newIndex) async {
    // newIndex already accounts for the item being removed first.
    final list = [...accounts];
    list.insert(newIndex, list.removeAt(oldIndex));
    accounts = list;
    notifyListeners();
    for (var i = 0; i < list.length; i++) {
      if (list[i].sortOrder != i) {
        await repo.updateAccount(list[i].copyWith(sortOrder: i));
      }
    }
    await _refresh();
  }

  Future<Entry> addEntry({
    required EntryType type,
    required double amount,
    String note = '',
    required DateTime at,
    String? attachment,
  }) async {
    final e = await repo.addEntry(
      accountId: current!.id,
      type: type,
      amount: amount,
      note: note,
      occurredAt: at,
      attachment: attachment,
    );
    await _refresh();
    return e;
  }

  Future<void> updateEntry(Entry e) async {
    await repo.updateEntry(e);
    await _refresh();
  }

  Future<void> deleteEntry(Entry e) async {
    await repo.deleteEntry(e);
    await _refresh();
  }

  Future<void> transfer({
    required Account from,
    required Account to,
    required double amount,
    required DateTime at,
    String note = '',
  }) async {
    await repo.transfer(from: from, to: to, amount: amount, at: at, note: note);
    await _refresh();
  }

  Future<void> changed() => _refresh();

  Future<Person> addPerson({required String name, String phone = '', String email = ''}) async {
    final p = await repo.addPerson(accountId: current!.id, name: name, phone: phone, email: email);
    await _refresh();
    return p;
  }

  Future<void> updatePerson(Person p) async {
    await repo.updatePerson(p);
    await _refresh();
  }

  Future<void> deletePerson(Person p) async {
    await repo.deletePerson(p);
    await _refresh();
  }

  /// A settle comes in while they owe me and goes out while I owe them.
  Future<DebtEntry> addDebt({
    required Person person,
    required DebtKind kind,
    required double amount,
    required DateTime at,
    DateTime? dueOn,
    String note = '',
  }) async {
    final owed = _debts.person(person.id)?.balance ?? 0;
    final e = await repo.addDebtEntry(
      person: person,
      kind: kind,
      type: switch (kind) {
        DebtKind.give => EntryType.cashOut,
        DebtKind.take => EntryType.cashIn,
        DebtKind.settle => owed < 0 ? EntryType.cashOut : EntryType.cashIn,
      },
      amount: amount,
      note: note,
      occurredAt: at,
      dueOn: dueOn,
    );
    await _refresh();
    return e;
  }

  Future<void> updateDebt(DebtEntry e) async {
    await repo.updateDebtEntry(e);
    await _refresh();
  }

  Future<void> deleteDebt(DebtEntry e) async {
    await repo.deleteDebtEntry(e);
    await _refresh();
  }

  void setPeriodKind(PeriodKind k) {
    _kind = k;
    if (k != PeriodKind.custom) {
      _range = null;
      _anchor = DateTime.now();
    }
    notifyListeners();
  }

  void setRange(DateTimeRange r) {
    _range = r;
    _kind = PeriodKind.custom;
    notifyListeners();
  }

  void stepPeriod(int by) {
    final p = period.step(by);
    _anchor = p.anchor;
    notifyListeners();
  }

  void jumpTo(DateTime d) {
    _anchor = d;
    notifyListeners();
  }

  void setSearch(String q) {
    search = q;
    notifyListeners();
  }

  void setSort(SortField f, {bool? ascending}) {
    sortField = f;
    if (ascending != null) this.ascending = ascending;
    notifyListeners();
  }

  void setAscending(bool asc) {
    ascending = asc;
    notifyListeners();
  }

  static String _ymd(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  static const viewKeys = {'period', 'date', 'from', 'to', 'q', 'sort', 'order'};

  /// Defaults are left out, so a plain view keeps a short address.
  Map<String, String> get viewQuery {
    final r = _range;
    return {
      if (_kind != PeriodKind.all) 'period': _kind.name,
      if (_kind != PeriodKind.all && _kind != PeriodKind.custom) 'date': _ymd(_anchor),
      if (_kind == PeriodKind.custom && r != null) ...{
        'from': _ymd(r.start),
        'to': _ymd(r.end),
      },
      if (search.trim().isNotEmpty) 'q': search.trim(),
      if (sortField == SortField.notes) 'sort': 'notes',
      // Dates default to newest first, notes to A to Z.
      if (ascending != (sortField == SortField.notes)) 'order': ascending ? 'asc' : 'desc',
    };
  }

  /// Anything unknown or malformed is ignored.
  Future<void> applyQuery(Map<String, String> q) async {
    final account = accounts.where((a) => a.id == q['account']).firstOrNull;
    if (account != null && account.id != current?.id) await selectAccount(account);

    final kind = PeriodKind.values.where((k) => k.name == q['period']).firstOrNull;
    final date = DateTime.tryParse(q['date'] ?? '');
    final from = DateTime.tryParse(q['from'] ?? '');
    final to = DateTime.tryParse(q['to'] ?? '');
    if (kind == PeriodKind.custom && from != null && to != null && !to.isBefore(from)) {
      _kind = PeriodKind.custom;
      _range = DateTimeRange(start: from, end: to);
    } else if (kind != null && kind != PeriodKind.custom) {
      _kind = kind;
      _range = null;
      _anchor = date ?? DateTime.now();
    }

    search = q['q'] ?? '';
    sortField = q['sort'] == 'notes' ? SortField.notes : SortField.date;
    ascending = switch (q['order']) {
      'asc' => true,
      'desc' => false,
      _ => sortField == SortField.notes,
    };
    notifyListeners();
  }

  List<Entry> get allEntries => _entries;

  List<Entry> get visible {
    final p = period;
    final q = search.trim().toLowerCase();
    final list = _entries.where((e) {
      if (!p.contains(e.occurredAt)) return false;
      if (q.isEmpty) return true;
      return e.note.toLowerCase().contains(q) ||
          e.amount.toString().contains(q);
    }).toList();
    if (sortField == SortField.notes) {
      list.sort((a, b) {
        final c = a.title.toLowerCase().compareTo(b.title.toLowerCase());
        return c != 0 ? c : a.occurredAt.compareTo(b.occurredAt);
      });
      return ascending ? list : list.reversed.toList();
    }
    // _entries is already oldest first.
    return ascending ? list : list.reversed.toList();
  }

  Totals get visibleTotals => Totals.of(visible);
  Totals get accountTotals => Totals.of(_entries);

  double? runningBalance(String entryId) => _running[entryId];

  double get openingBalance {
    final b = period.bounds;
    if (b == null) return 0;
    return _entries
        .where((e) => e.occurredAt.isBefore(b.$1))
        .fold(0.0, (s, e) => s + e.signed);
  }
}
