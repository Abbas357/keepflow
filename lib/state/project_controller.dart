import 'dart:async';

import 'package:flutter/foundation.dart';

import '../data/models/models.dart';
import '../data/repositories/project_repository.dart';
import 'ledger_controller.dart';
import 'project.dart';

export '../data/repositories/project_repository.dart' show HeadingDraft, ProjectFinished;
export 'project.dart';

class ProjectController extends ChangeNotifier {
  final LedgerController ledger;
  final ProjectRepository repo;
  final String accountId;

  ProjectController(this.ledger) : repo = ProjectRepository(ledger.repo), accountId = ledger.current!.id {
    ledger.addListener(_onLedger);
  }

  bool loading = true;
  bool _writing = false;
  int _seen = -1;

  ProjectBook book = ProjectBook.empty;

  List<Person> people = const [];

  String get name => ledger.accounts.where((a) => a.id == accountId).firstOrNull?.name ?? 'Project';

  bool get canEdit => ledger.current?.id == accountId && (ledger.current?.canEdit ?? false);

  /// Not view only, and not finished.
  bool get canWrite => canEdit && book.setUp && !book.finished;

  @override
  void dispose() {
    ledger.removeListener(_onLedger);
    super.dispose();
  }

  void _onLedger() {
    if (_writing || loading || ledger.revision == _seen || ledger.current?.id != accountId) return;
    unawaited(_reload());
  }

  Future<void> load() async {
    await _reload();
    loading = false;
    notifyListeners();
  }

  Future<void> _reload() async {
    _seen = ledger.revision;
    people = await ledger.repo.people(accountId: accountId);
    book = ProjectBook.of(
      project: await repo.project(accountId),
      people: people,
      headings: await repo.headings(accountId),
      changes: await repo.priceChanges(accountId),
      costs: await repo.costs(accountId),
      receipts: await repo.receipts(accountId),
    );
    notifyListeners();
  }

  /// After any write: the ledger tells sync, then this reloads.
  Future<T> _write<T>(Future<T> Function() work) async {
    _writing = true;
    try {
      final result = await work();
      await ledger.changed();
      await _reload();
      return result;
    } finally {
      _writing = false;
    }
  }

  List<HeadingDraft> get startingBudget => [
    for (final (code, name) in ProjectHeading.starting)
      (id: ProjectRepository.headingId(accountId, code), name: name, planned: 0.0),
  ];

  Future<Project> save({
    String? clientId,
    ({String name, String phone})? newClient,
    required double price,
    required DateTime startOn,
    DateTime? endOn,
    required List<HeadingDraft> budget,
    List<String> removed = const [],
  }) => _write(
    () => repo.save(
      accountId: accountId,
      clientId: clientId,
      newClient: newClient,
      price: price,
      startOn: startOn,
      endOn: endOn,
      budget: budget,
      removed: removed,
    ),
  );

  Future<void> updatePerson(Person p) => _write(() => ledger.repo.updatePerson(p));

  Future<ProjectHeading> addHeading(String name) => _write(() => repo.addHeading(accountId, name));

  Future<void> finish(DateTime on) => _write(() => repo.finish(accountId, on));

  Future<void> reopen() => _write(() => repo.reopen(accountId));

  Future<ProjectCost> addCost({String? headingId, required double amount, required DateTime at, String note = '', String? photo}) =>
      _write(() => repo.addCost(accountId: accountId, headingId: headingId, amount: amount, at: at, note: note, photo: photo));

  Future<void> updateCost(ProjectCost c) => _write(() => repo.updateCost(c));

  Future<void> deleteCost(ProjectCost c) => _write(() => repo.deleteCost(c));

  Future<ProjectReceipt> receive({required double amount, required DateTime at, String note = ''}) =>
      _write(() => repo.receive(accountId: accountId, amount: amount, at: at, note: note));

  Future<void> updateReceipt(ProjectReceipt r) => _write(() => repo.updateReceipt(r));

  Future<void> deleteReceipt(ProjectReceipt r) => _write(() => repo.deleteReceipt(r));

  Future<ProjectPriceChange> changePrice({required double amount, required String reason, required DateTime at}) =>
      _write(() => repo.changePrice(accountId: accountId, amount: amount, reason: reason, at: at));

  Future<void> updatePriceChange(ProjectPriceChange c) => _write(() => repo.updatePriceChange(c));

  Future<void> deletePriceChange(ProjectPriceChange c) => _write(() => repo.deletePriceChange(c));

  Future<List<String>> costNotes() => repo.costNotes(accountId);

  Future<List<String>> receiptNotes() => repo.receiptNotes(accountId);

  Future<List<String>> reasons() => repo.reasons(accountId);
}
