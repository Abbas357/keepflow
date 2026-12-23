import 'dart:async';

import 'package:flutter/widgets.dart';

import '../data/models/models.dart';
import '../data/repositories/activity_repository.dart';
import '../data/repositories/app_repository.dart';
import '../data/repositories/link_repository.dart';
import '../data/repositories/move_repository.dart';
import '../data/repositories/note_repository.dart';
import '../data/repositories/reminder_repository.dart';
import '../data/repositories/version_repository.dart';
import 'app_lock.dart';
import 'category_tree.dart';
import 'note_doc.dart';
import 'search.dart';
import 'note_order.dart';
import 'reminder_times.dart';
import 'settings_controller.dart';
import 'starter_templates.dart';
import 'transfer/transfer_job.dart';
import 'versions.dart';

/// Why a name was refused, in words for the person.
class NameProblem implements Exception {
  final String message;
  const NameProblem(this.message);

  @override
  String toString() => message;
}

/// Why a category cannot go where it was asked to, in words for the person.
class MoveProblem implements Exception {
  final String message;
  const MoveProblem(this.message);

  @override
  String toString() => message;
}

/// What a category holds, for its Details: in it directly, and in it with everything under it.
class CategoryDetails {
  final int subCategories;
  final int allSubCategories;
  final int notes;
  final int allNotes;
  final DateTime? createdAt;
  final List<AccountMember> members;

  const CategoryDetails({
    required this.subCategories,
    required this.allSubCategories,
    required this.notes,
    required this.allNotes,
    required this.createdAt,
    required this.members,
  });
}

/// Rows as they were before a change to many notes: one Undo puts all of them back.
typedef ManyUndo = List<Map<String, Object?>>;

/// Takes a move back; false when it has gone too far for that.
typedef UndoMove = Future<bool> Function();

/// A category in the trash as the Trash page lists it, with what would come back with it.
class TrashedCategory {
  final Place place;
  final String name;
  final String? icon;
  final String? color;
  final DateTime trashedAt;
  final int subCategories;
  final int notes;

  /// Where it sat, as a path; empty for a top category.
  final String from;

  /// Restore and Delete forever: the owner's for a top category, an editor's for a sub-category.
  final bool canChange;

  const TrashedCategory({
    required this.place,
    required this.name,
    required this.icon,
    required this.color,
    required this.trashedAt,
    required this.subCategories,
    required this.notes,
    required this.from,
    required this.canChange,
  });
}

/// A shortcut or a button asking whichever screen can answer.
class Ask extends ChangeNotifier {
  void call() => notifyListeners();
}

class AppController extends ChangeNotifier {
  final AppRepository repo;
  final SettingsController settings;
  late final ReminderRepository reminders = ReminderRepository(repo, ownSnooze: settings.snoozeOf);
  late final NoteRepository notes = NoteRepository(repo, reminders);

  final AppLock lock;

  final transfer = TransferJob();

  AppController(this.repo, this.settings, {AppLock? lock}) : lock = lock ?? AppLock(settings) {
    settings.addListener(_onSettings);
    this.lock.addListener(_onLock);
  }

  static const starterName = 'My notes';

  bool loading = true;
  List<Account> _accounts = const [];
  List<Category> _categories = const [];
  CategoryTree tree = CategoryTree.empty;

  /// Bumped on every write so pages that load their own data know to reload.
  int revision = 0;

  /// Bumped by a sync that brought something: what came may be another person's.
  int synced = 0;

  /// Bumped when rows are written outside the open note, by sync or by a tick on a card: it takes them in then.
  int arrivals = 0;

  /// For the search box of the place on screen, and for the find bar of the open note.
  final searchAsked = Ask();
  final findAsked = Ask();

  /// A note to open, and the line in it, asked for by a tap on a notice; null once it is open.
  final noticeOpened = ValueNotifier<(String, String?)?>(null);

  Map<(String, String?), int> _counts = const {};
  Map<(String, String?), int> _news = const {};
  Map<String, String> _names = const {};

  /// A move that could not be finished, in words for the person; null once it was said.
  final moveFailed = ValueNotifier<String?>(null);

  /// The top categories that show, in Home's order.
  List<Account> get accounts => tree.tops;

  void _onSettings() {
    repo.actor = Actor(settings.userId, settings.displayName);
    notifyListeners();
  }

  /// What a search finds and what a notice says depend on it.
  void _onLock() {
    revision++;
    notifyListeners();
  }

  @override
  void dispose() {
    settings.removeListener(_onSettings);
    lock.removeListener(_onLock);
    searchAsked.dispose();
    findAsked.dispose();
    noticeOpened.dispose();
    moveFailed.dispose();
    transfer.dispose();
    _finishing?.cancel();
    super.dispose();
  }

  /// A new person starts with one category. Not when they deleted every one: then Home says so.
  Future<void> _starter() async {
    if (await repo.accountCount() == 0) {
      await repo.createAccount(starterName, icon: 'notes', color: 'fern');
    }
  }

  Future<void> _read() async {
    _accounts = await repo.accounts();
    _categories = await repo.categories();
    await _breakLoops();
    tree = CategoryTree(_accounts, _categories);
    _names = {
      for (final m in await repo.allMembers())
        if (m.label.isNotEmpty) m.userId: m.label,
    };
    await _count();
  }

  Future<void> _count() async {
    _counts = await notes.counts();
    _news = _accounts.any((a) => a.sharedLook) ? await notes.news() : const {};
  }

  /// A loop of parents made by two devices offline is broken in the database too, where this person may write,
  /// so the notes in it show everywhere and the change syncs. Every device that writes it writes the same.
  Future<void> _breakLoops() async {
    final writable = {
      for (final a in _accounts)
        if (a.canEdit) a.id,
    };
    final breaks = CategoryTree.loopBreaks(_categories);
    if (breaks.isEmpty) return;
    final mine = [
      for (final c in _categories)
        if (writable.contains(c.accountId) && breaks.contains(c.id)) c.id,
    ];
    if (mine.isEmpty) return;
    await repo.categoriesToTop(mine);
    _categories = await repo.categories();
  }

  Future<void> load() async {
    await _starter();
    await _replayDraft();
    await _read();
    await purgeExpired();
    loading = false;
    notifyListeners();
  }

  /// Versions and entries thin as they age (decision 16). After the first screen: nothing waits for it.
  Future<void> thinHistory() async {
    try {
      await notes.versions.thinAll(_writable);
      await notes.activity.sweep(_writable);
    } on Object catch (e) {
      debugPrint('KeepFlow: history was not thinned (${e.runtimeType})');
    }
  }

  /// Edits that were typed but not yet written when the app last stopped, a note at a time.
  Future<void> _replayDraft() async {
    for (final MapEntry(key: id, value: json) in settings.noteDrafts.entries) {
      try {
        final draft = DocSave.fromJson(json);
        final here = await repo.db.query('accounts', where: 'id = ?', whereArgs: [draft.accountId]);
        if (here.isNotEmpty) await notes.save(draft);
      } on Object catch (e) {
        // Not a draft this version can read, or not written now: kept as it is, it holds someone's words.
        debugPrint('KeepFlow: a draft was kept for later (${e.runtimeType})');
        continue;
      }
      await settings.setNoteDraft(id, null);
    }
  }

  Future<void> reload() async {
    loading = true;
    notifyListeners();
    await load();
    revision++;
    notifyListeners();
  }

  Future<void> syncArrived() async {
    await _starter();
    await _read();
    await purgeExpired();
    await _bringHome();
    revision++;
    arrivals++;
    synced++;
    notifyListeners();
  }

  /// A note or a sub-category written offline into a category that is gone for good since would show nowhere: it goes
  /// directly into its top category. Not at once, for its own end may still be on the way.
  Future<void> _bringHome() async {
    if (await repo.bringHome(_writable, DateTime.now().subtract(const Duration(hours: 1)))) await _read();
  }

  /// After a note changed: the counts are read again and lists reload.
  Future<void> notesChanged() async {
    await _count();
    revision++;
    notifyListeners();
  }

  Future<void> changed() => _refresh();

  Future<void> _refresh() async {
    revision++;
    await _read();
    notifyListeners();
  }

  /// [p] if it shows, else the nearest category above it that does, else Home.
  Place nearest(Place p) {
    if (tree.contains(p)) return p;
    if (p.isHome || tree.account(p.accountId) == null) return const Place.home();
    final rows = {for (final c in _categories) c.id: c};
    final seen = <String>{};
    for (var id = rows[p.categoryId]?.parentId; id != null && seen.add(id); id = rows[id]?.parentId) {
      final up = Place.sub(p.accountId!, id);
      if (tree.contains(up)) return up;
    }
    return Place.top(p.accountId!);
  }

  /// Whether this person may add, rename, reorder and delete sub-categories in [p]. Home is their own.
  bool canEdit(Place p) => p.isHome || (tree.account(p.accountId)?.canEdit ?? false);

  /// Renaming, sharing and deleting a top category is its owner's alone.
  bool canManage(String accountId) => tree.account(accountId)?.canManage ?? false;

  String _checked(Place parent, String name, {String? except}) {
    final n = name.trim();
    if (n.isEmpty) throw const NameProblem('Give it a name');
    if (n.characters.length > CategoryTree.maxName) {
      throw const NameProblem('Up to ${CategoryTree.maxName} characters');
    }
    if (tree.nameTaken(parent, n, except: except)) {
      throw NameProblem('There is already a category called "$n" here');
    }
    return n;
  }

  /// A top category on Home, a sub-category anywhere else. Throws [NameProblem].
  Future<Place> addCategory(Place parent, {required String name, String? icon, String? color}) async {
    final n = _checked(parent, name);
    if (parent.isHome) {
      final a = await repo.createAccount(n, icon: icon, color: color);
      await _refresh();
      return Place.top(a.id);
    }
    final last = tree.children(parent).lastOrNull?.position;
    final c = await repo.createCategory(
      parent,
      name: n,
      icon: icon,
      color: color,
      position: CategoryTree.between(last, null),
    );
    await _log(c.accountId, Verb.made, category: c.id);
    await _refresh();
    return Place.sub(c.accountId, c.id);
  }

  /// Throws [NameProblem].
  Future<void> editCategory(Place p, {required String name, String? icon, String? color}) async {
    final n = _checked(tree.parentOf(p), name, except: p.categoryId ?? p.accountId);
    if (p.isTop) {
      await repo.updateAccount(p.accountId!, name: n, icon: icon, color: color);
    } else {
      await repo.updateCategory(p.categoryId!, name: n, icon: icon, color: color);
      await _log(p.accountId!, Verb.changed, category: p.categoryId);
    }
    await _refresh();
  }

  /// Moves the tile at [p] to [index] among its siblings.
  Future<void> moveCategory(Place p, int index) async {
    if (p.isTop) {
      final ids = [for (final a in tree.tops) a.id]..remove(p.accountId);
      ids.insert(index.clamp(0, ids.length), p.accountId!);
      // Shown at once: the tiles must not jump back while the write is under way.
      _accounts = [for (final id in ids) _accounts.firstWhere((a) => a.id == id), ..._accounts.where((a) => a.trashedAt != null)];
      tree = CategoryTree(_accounts, _categories);
      notifyListeners();
      await repo.orderAccounts(ids);
    } else {
      final siblings = tree.children(tree.parentOf(p));
      final moves = CategoryTree.moveTo(siblings, p.categoryId!, index);
      await repo.placeCategories(moves);
    }
    await _refresh();
  }

  /// Moves sub-category [p], with everything in it, into [to]: another category of the same top category, that
  /// category itself, or a place in another one, where it is written anew (`MoveRepository`). It goes last there.
  /// Throws [MoveProblem].
  Future<UndoMove> moveCategoryInto(Place p, Place to) async {
    if (p.isHome || p.isTop || to.isHome || !tree.contains(p) || !tree.contains(to)) {
      throw const MoveProblem('This category cannot go there');
    }
    if (!canWriteNotes(p) || !canWriteNotes(to)) throw const MoveProblem('You can only look at this category');
    if (to == p || tree.under(p).any((c) => c.id == to.categoryId)) {
      throw const MoveProblem('A category cannot go inside itself, or inside one of its own');
    }
    final before = tree.parentOf(p);
    if (before == to) return () async => true;
    final name = tree.name(p);
    if (tree.nameTaken(to, name)) {
      throw MoveProblem('There is already a category called "$name" in "${tree.name(to)}"');
    }
    if (to.accountId != p.accountId) {
      await writeOpenNotes();
      await _filesCanGo(await notes.moves.filesNotSent(categories: _withBelow([p.categoryId!])));
      return _movedAway(await notes.moves.moveCategory(p.categoryId!, p.accountId!, to, logs: _logs));
    }
    final at = tree.category(p.categoryId)!.position;
    final last = tree.children(to).lastOrNull?.position;
    await repo.moveCategory(p.categoryId!, to.categoryId, CategoryTree.between(last, null));
    await _log(p.accountId!, Verb.moved, category: p.categoryId);
    await _refresh();
    return () async {
      if (!tree.contains(p) || !tree.contains(before)) return false;
      await repo.moveCategory(p.categoryId!, before.categoryId, at);
      await _log(p.accountId!, Verb.moved, category: p.categoryId);
      await _refresh();
      return true;
    };
  }

  /// Every place this person may write in: each top category they may edit, with its tree. [first]: the top
  /// category that comes first.
  List<Place> writablePlaces({String? first}) => [
    for (final a in [
      ...tree.tops.where((a) => a.id == first),
      ...tree.tops.where((a) => a.id != first),
    ])
      if (a.canEdit) ...[
        Place.top(a.id),
        for (final c in tree.under(Place.top(a.id))) Place.sub(c.accountId, c.id),
      ],
  ];

  /// The places [p] may move into, its own top category's first: not itself or one of its own.
  List<Place> movesFor(Place p) {
    if (p.isHome || p.isTop || !canEdit(p)) return const [];
    final own = {p.categoryId, for (final c in tree.under(p)) c.id};
    return [
      for (final to in writablePlaces(first: p.accountId))
        if (!own.contains(to.categoryId)) to,
    ];
  }

  // ---------------------------------------------------------------- to another top category

  Timer? _finishing;
  final _writers = <Future<void> Function()>{};

  /// An open editor, or one still writing as it closes, writes what is typed in it before a note goes elsewhere.
  void openForMoves(Future<void> Function() write) => _writers.add(write);

  void closedForMoves(Future<void> Function() write) => _writers.remove(write);

  /// An export asks for it too, so that what is typed is in it.
  Future<void> writeOpenNotes() async {
    for (final write in [..._writers]) {
      await write();
    }
  }

  /// Whether the bytes of a file are on this device (`Files`).
  bool Function(String id)? fileIsHere;

  /// A file only on the device it was added on cannot be copied from here: the move would never be finished.
  Future<void> _filesCanGo(List<String> notSent) async {
    if (settings.cloudUserId == null || notSent.every((id) => fileIsHere?.call(id) ?? true)) return;
    throw const MoveProblem(
      'A picture or a file in it is still on its way from another device. Move it once that has arrived.',
    );
  }

  /// Notes that moved away since the app started, old id to new: an editor still open on one closes quietly.
  final movedTo = <String, String>{};

  Future<UndoMove> _movedAway(Moved m) async {
    movedTo.addAll(m.notes);
    await _carrySaid(m.reminders);
    // The cloud hears of it later (`CloudSync`); with none, it is done once there is no taking it back.
    _finishing?.cancel();
    if (settings.cloudUserId == null) _finishing = Timer(MoveRepository.undoFor * 1.2, () => unawaited(finishMoves()));
    arrivals++;
    await _refresh();
    return () async {
      await writeOpenNotes();
      if (!await notes.moves.undo(m.act)) return false;
      m.notes.forEach((old, now) {
        movedTo.remove(old);
        movedTo[now] = old;
      });
      await _carrySaid({for (final e in m.reminders.entries) e.value: e.key});
      arrivals++;
      await _refresh();
      return true;
    };
  }

  /// Moves that could not be finished: an editor open on one of the notes closes, and the one that is back opens.
  Future<void> movesTakenBack(TakenBack back) async {
    back.ids.forEach((now, old) {
      movedTo.remove(old);
      movedTo[now] = old;
    });
    // One moved twice went back all the way.
    back.ids.values.where((id) => !back.ids.containsKey(id)).forEach(movedTo.remove);
    await _carrySaid(back.reminders);
    String some(int n, String one, String many) => n == 1 ? one : '$n $many';
    final TakenBack(:notes, :categories, :copies) = back;
    moveFailed.value = categories > 0
        ? '${some(categories, 'A category', 'categories')} could not be moved: '
              '${categories == 1 ? 'it is back where it was' : 'they are back where they were'}.'
        : notes > 0
        ? '${some(notes, 'A note', 'notes')} could not be moved: '
              '${notes == 1 ? 'it is back where it was' : 'they are back where they were'}.'
        : 'What you moved is in both places: you can no longer take it out of the first.';
  }

  /// A reminder that rang on this device does not ring again under its new id.
  Future<void> _carrySaid(Map<String, String> ids) async {
    if (ids.isEmpty) return;
    final said = settings.remindersSaid;
    final more = {
      for (final key in said)
        if (ids[key.split('|').first] case final id?) '$id${key.substring(key.indexOf('|'))}',
    };
    if (more.isNotEmpty) await settings.setRemindersSaid({...said, ...more});
  }

  /// On a device that never signed in, moves whose files are copied are done with.
  Future<void> finishMoves() async {
    if (settings.cloudUserId != null) return;
    try {
      if ((await notes.moves.ready()).isEmpty) return;
      await notes.moves.finishHere();
      await notesChanged();
    } on Object catch (e) {
      debugPrint('KeepFlow: a move is still to be finished (${e.runtimeType})');
    }
  }

  /// Reminders for everyone on these that would be left behind by a move to [to]'s top category.
  Future<int> remindersLeft(Place to, {List<String> notes = const [], Place? category}) async {
    if (category != null) {
      if (category.accountId == to.accountId) return 0;
      return this.notes.moves.remindersLeft(categories: _withBelow([category.categoryId!]));
    }
    final accounts = await this.notes.accountOf(notes);
    return this.notes.moves.remindersLeft(
      notes: [
        for (final id in notes)
          if (accounts[id] != to.accountId) id,
      ],
    );
  }

  /// This person's own copies of [ids], in [to]. Gives their ids.
  Future<List<String>> copyNotes(List<String> ids, Place to) async {
    if (!canWriteNotes(to) || !tree.contains(to)) return const [];
    await writeOpenNotes();
    final made = await notes.moves.copyNotes(ids, to, logs: _logs);
    await notesChanged();
    return made;
  }

  /// Another note of the same words, beside [n]: this person's own, with no reminder and no history.
  Future<String?> duplicateNote(Note n) async => (await copyNotes([n.id], n.place)).firstOrNull;

  /// Kept to make new notes from, or a note like the others again. An open editor takes it in.
  Future<void> setTemplate(Note n, bool template) async {
    await notes.setTemplate(n.id, template);
    await wroteOutside();
  }

  /// A new note with the words of template [id], every item unticked: in [to], else where the template is, else where
  /// a new note goes. Null when there is nowhere to write.
  Future<String?> fromTemplate(String id, {Place? to}) async {
    final own = (await notes.note(id))?.place;
    final at = [to, own, newNotePlace].nonNulls.where((p) => canWriteNotes(p) && tree.contains(p)).firstOrNull;
    if (at == null) return null;
    await writeOpenNotes();
    final made = await notes.moves.copyNotes([id], at, logs: _logs, asNew: true);
    await notesChanged();
    return made.firstOrNull;
  }

  /// The four of an empty Templates page, where a new note goes.
  Future<bool> addStarterTemplates() async {
    final at = newNotePlace;
    if (at == null) return false;
    for (final t in starterTemplates.reversed) {
      final id = AppRepository.newId();
      await notes.save(t.save(id, at, AppRepository.newId));
      await notes.setMany([id], {'template': 1, 'color': t.color});
    }
    await notesChanged();
    return true;
  }

  // ---------------------------------------------------------------- other people

  /// A person's name as [accountId]'s members know them: "You" for this one, null when it is not known.
  String? nameOf(String userId) => userId.isEmpty ? null : (userId == settings.userId ? 'You' : _names[userId]);

  /// Who edited [n] last, where more than one person can: their name, and the letter that stands for them.
  ({String name, String initial})? editorOf(Note n) {
    if (!_logs(n.accountId)) return null;
    final name = nameOf(n.editedBy);
    if (name == null) return null;
    final written = n.editedBy == settings.userId ? settings.displayName : name;
    return (name: name, initial: written.characters.first.toUpperCase());
  }

  /// Notes in [p] and everything under it that others changed since this person last had them open.
  int newsIn(Place p) {
    if (_news.isEmpty) return 0;
    if (p.isHome) return _news.values.fold(0, (n, x) => n + x);
    var n = _news[(p.accountId!, p.categoryId)] ?? 0;
    for (final c in tree.under(p)) {
      n += _news[(c.accountId, c.id)] ?? 0;
    }
    return n;
  }

  /// The note is open in front of this person: its dot goes.
  Future<void> sawNote(String id) async {
    if (await notes.see(id)) await notesChanged();
  }

  /// The tiles of [p] in the order chosen for it on this device.
  List<T> tilesInOrder<T>(Place p, List<T> tiles, String Function(T tile) name, String Function(T tile) id) {
    if (settings.tileSort(p) != TileSort.name) return tiles;
    return [...tiles]..sort((a, b) => compareNatural(name(a), name(b), id(a), id(b)));
  }

  Future<CategoryDetails> details(Place p) async {
    final under = tree.under(p);
    final account = tree.account(p.accountId);
    final created = p.isTop ? account?.createdAt : tree.category(p.categoryId)?.createdAt;
    return CategoryDetails(
      subCategories: tree.children(p).length,
      allSubCategories: under.length,
      notes: p.isHome ? 0 : _counts[(p.accountId!, p.categoryId)] ?? 0,
      allNotes: noteCount(p),
      createdAt: created,
      members: account == null ? const [] : await repo.members(account.id),
    );
  }

  /// How many sub-categories go with [p] if it is deleted.
  int countUnder(Place p) => tree.under(p).length;

  /// The notes that show in [p] and everything under it; on Home, in every category.
  int noteCount(Place p) {
    if (p.isHome) return tree.tops.fold(0, (n, a) => n + noteCount(Place.top(a.id)));
    var n = _counts[(p.accountId!, p.categoryId)] ?? 0;
    for (final c in tree.under(p)) {
      n += _counts[(c.accountId, c.id)] ?? 0;
    }
    return n;
  }

  /// The notes, archived ones too, that go to the trash with [p].
  Future<int> notesGoingWith(Place p) async {
    final kept = await notes.keptCounts();
    var n = 0;
    for (final MapEntry(key: (account, category), value: count) in kept.entries) {
      if (account != p.accountId) continue;
      if (p.isTop || category == p.categoryId || tree.under(p).any((c) => c.id == category)) n += count;
    }
    return n;
  }

  // ---------------------------------------------------------------- notes

  /// Where a note begun on Home goes: the category last written in, else the first one this person may write in.
  Place? get newNotePlace {
    final last = settings.lastPlace;
    if (last != null && tree.contains(last) && canWriteNotes(last)) return last;
    for (final a in tree.tops) {
      if (a.canEdit) return Place.top(a.id);
    }
    return null;
  }

  /// New notes begun on this device, and whether each began as a list.
  final _fresh = <String, bool>{};

  /// A new note's id. The editor opens it empty, and it is written once it holds a word. [list]: its first line
  /// is an item.
  String startNote({bool list = false}) {
    final id = AppRepository.newId();
    _fresh[id] = list;
    return id;
  }

  /// Whether [id] is a new note begun on this device: any other id that is not in the database is closed.
  bool isFresh(String id) => _fresh.containsKey(id);

  bool startsAsList(String id) => _fresh[id] ?? false;

  /// Notes are written by owners and editors; Home holds none.
  bool canWriteNotes(Place p) => !p.isHome && (tree.account(p.accountId)?.canEdit ?? false);

  /// Whether what is done in [accountId] goes to its Activity page: only a category more than one person sees.
  bool _logs(String? accountId) => tree.account(accountId)?.sharedLook ?? false;

  Future<void> _log(String accountId, String verb, {String? note, String? category}) async {
    if (_logs(accountId)) await notes.activity.log(repo.db, accountId, verb, noteId: note, categoryId: category);
  }

  /// [sitting]: the first change since the note was opened, which keeps what it said before (see `notes.save`).
  Future<(Map<String, String>, String)> saveDoc(DocSave s, {bool sitting = false}) async {
    final stamps = await notes.save(s, sitting: sitting, log: _logs(s.accountId));
    if (s.words) {
      await settings.setLastPlace(s.categoryId == null ? Place.top(s.accountId) : Place.sub(s.accountId, s.categoryId!));
    }
    await notesChanged();
    return stamps;
  }

  (String, void Function(String blockId))? _openTicks;

  /// The open editor of a note takes the ticks made on its card, so what is typed in it and not written yet stays.
  void openForTicks(String noteId, void Function(String blockId) tick) => _openTicks = (noteId, tick);

  void closedForTicks(void Function(String blockId) tick) {
    if (_openTicks?.$2 == tick) _openTicks = null;
  }

  /// Ticks or unticks an item from its card, with the same rules as in the note. Only the items' rows change.
  Future<void> tickItem(String noteId, String blockId) async {
    if (_openTicks case (final id, final tick) when id == noteId) {
      tick(blockId);
      return;
    }
    await changeNote(noteId, (doc) {
      final i = doc.indexOf(blockId);
      if (i >= 0) doc.tick(i);
    });
  }

  /// A change to a note that is not open, made on it as it is now in the database.
  Future<void> changeNote(String noteId, void Function(NoteDoc doc) change) async {
    final note = await notes.note(noteId);
    if (note == null || note.deletedAt != null || note.trashedAt != null) return;
    if (!(tree.account(note.accountId)?.canEdit ?? false)) return;
    final doc = NoteDoc.load(note, await notes.blocks(noteId), newId: AppRepository.newId);
    change(doc);
    final save = doc.takeSave();
    if (save == null) return;
    await notes.save(save, log: _logs(note.accountId));
    await wroteOutside();
  }

  // ---------------------------------------------------------------- history

  /// Who a version or an entry of [accountId] names: "You", a member's name, or nothing when it is not known.
  Future<Map<String, String>> namesIn(String accountId) async => {
    for (final m in await repo.members(accountId))
      if (m.label.isNotEmpty) m.userId: m.label,
    settings.userId: 'You',
  };

  /// A version's file that is still kept, by its id; one swept since is not in the map.
  Future<Map<String, NoteFile>> filesOf(NoteVersion v) async {
    final out = <String, NoteFile>{};
    for (final l in v.lines) {
      final f = l.file == null ? null : await notes.files.find(l.file!);
      if (f != null) out[f.id] = f;
    }
    return out;
  }

  /// The note as it is now, as a version's lines: what History compares with.
  Future<(String, List<VersionLine>)> noteNow(String noteId) async {
    final (title, lines) = await VersionRepository.read(repo.db, noteId);
    return (title, await LinkRepository.inVersion(repo.db, lines));
  }

  /// The note becomes what version [id] says. What it says now is kept first, so this can be taken back from
  /// History too. A picture or a file that is gone for good does not come back. False when nothing changed.
  Future<bool> putVersionBack(String id) async {
    final v = await notes.versions.find(id);
    if (v == null) return false;
    final note = await notes.note(v.noteId);
    if (note == null || note.deletedAt != null || note.trashedAt != null) return false;
    if (!(tree.account(note.accountId)?.canEdit ?? false)) return false;
    final kept = await filesOf(v);
    final doc = NoteDoc.load(note, await notes.blocks(note.id), newId: AppRepository.newId);
    doc.putBack(v.title, [
      for (final l in v.lines)
        if (!l.isAttached || kept.containsKey(l.file)) l,
    ]);
    final save = doc.takeSave();
    if (save == null) return false;
    await notes.save(save, reason: VersionReason.restore, log: _logs(note.accountId));
    await wroteOutside();
    return true;
  }

  /// Lines of an open note whose words lost to a change from elsewhere while they were being typed: kept as a
  /// version marked as a conflict, each with whether the words were this person's own.
  Future<void> keepLost(String noteId, String accountId, List<(Block, bool)> lost) async {
    if (lost.isEmpty || !(tree.account(accountId)?.canEdit ?? false)) return;
    await repo.db.transaction((txn) async {
      final rows = await LinkRepository.toStore(txn, [for (final (b, _) in lost) b.toRow()], accountId);
      await VersionRepository.keep(
        txn,
        accountId: accountId,
        noteId: noteId,
        by: lost.every((l) => l.$2) ? settings.userId : '',
        reason: VersionReason.conflict,
        swap: {for (final r in rows) r['id']! as String: VersionLine.of(Block.fromRow(r))},
      );
    });
  }

  Future<int> activityCount(String accountId) => notes.activity.count(accountId);

  Future<List<ActivityEntry>> activity(String accountId, {int page = 1}) => notes.activity.page(accountId, page: page);

  /// Rows of a note were written outside its open editor: it takes them in, as it does what sync brings.
  Future<void> wroteOutside() async {
    arrivals++;
    await notesChanged();
  }

  Future<void> setCheckedMode(Note n, String mode) => _then(notes.setCheckedMode(n.id, mode));

  Future<void> pinNote(Note n, bool pinned) => _then(notes.setPinned(n.id, pinned));

  /// For everyone who has the note. An open editor takes it in, as it does a change from elsewhere.
  Future<void> setPrivate(Note n, bool private) async {
    await notes.setPrivate(n.id, private);
    await wroteOutside();
  }

  Future<void> colorNote(Note n, String? color) => _then(notes.setColor(n.id, color));
  Future<void> _did(Note n, String verb, Future<void> write, {String? to}) async {
    await write;
    await _log(n.accountId, verb, note: n.id, category: to);
    await notesChanged();
  }

  Future<void> archiveNote(Note n, bool archived) =>
      _did(n, archived ? Verb.archived : Verb.unarchived, notes.setArchived(n.id, archived ? DateTime.now() : null));
  Future<void> trashNote(Note n) => _did(n, Verb.deleted, notes.setTrashed(n.id, DateTime.now()));

  /// Undo of a delete: back where it was, as if it had never gone.
  Future<void> untrashNote(Note n) => _did(n, Verb.restored, notes.setTrashed(n.id, null));

  /// Back to its category if that still shows, else to the nearest one above it that does.
  Future<void> restoreNote(Note n) => _did(n, Verb.restored, notes.restore(n.id, nearest(n.place).categoryId));

  Future<void> deleteNoteForever(Note n) => _did(n, Verb.purged, notes.purge(notes: [n.id]));

  // ---------------------------------------------------------------- order and many at once

  /// Just before or after [target], among the notes of its place pinned as it is.
  Future<void> placeNote(Note n, Note target, {required bool after}) =>
      _then(notes.placeNote(n.id, target.id, after: after));

  /// First or last in its place, across every page.
  Future<void> noteToEdge(Note n, {required bool top}) => _then(notes.moveToEdge(n.id, top: top));

  /// The top categories this person may write in: a change to many notes touches only notes in them.
  List<String> get _writable => [
    for (final a in tree.tops)
      if (a.canEdit) a.id,
  ];

  Future<ManyUndo> _many(List<String> ids, Map<String, Object?> values, {String? account}) async {
    final writable = _writable;
    final allowed = account == null ? writable : [if (writable.contains(account)) account];
    final mine = await notes.within(ids, allowed);
    final before = await notes.snapshot(mine, values.keys.toList());
    await notes.setMany(mine, values);
    await _logMany(mine, values);
    // An open note among them takes the change in, as it does a sync.
    await wroteOutside();
    return before;
  }

  /// What a change to many notes was, for the Activity page; a pin or a colour is not told.
  static String? _verbOf(Map<String, Object?> values) => values.containsKey('trashed_at')
      ? (values['trashed_at'] == null ? Verb.restored : Verb.deleted)
      : values.containsKey('archived_at')
      ? (values['archived_at'] == null ? Verb.unarchived : Verb.archived)
      : values.containsKey('category_id')
      ? Verb.moved
      : null;

  Future<void> _logMany(List<String> ids, Map<String, Object?> values) async {
    final verb = _verbOf(values);
    if (verb == null || ids.isEmpty) return;
    final accounts = await notes.accountOf(ids);
    await repo.db.transaction((txn) async {
      for (final MapEntry(key: id, value: account) in accounts.entries) {
        if (!_logs(account)) continue;
        await notes.activity.log(
          txn,
          account,
          verb,
          noteId: id,
          categoryId: verb == Verb.moved ? values['category_id'] as String? : null,
        );
      }
    });
  }

  /// One Undo for a change to many notes.
  Future<void> undoMany(ManyUndo rows) async {
    await notes.putBack(rows);
    for (final r in rows) {
      await _logMany([r['id'] as String], {...r}..remove('id'));
    }
    await wroteOutside();
  }

  Future<ManyUndo> pinNotes(List<String> ids, bool pinned) => _many(ids, {'pinned': pinned ? 1 : 0});
  Future<ManyUndo> colorNotes(List<String> ids, String? color) => _many(ids, {'color': color});

  Future<UndoMove> moveNote(Note n, Place to) => moveNotes([n.id], to);

  /// Into [to], wherever it is: a note of another top category is written anew there (`MoveRepository`). Only notes
  /// this person may change move.
  /// Throws [MoveProblem].
  Future<UndoMove> moveNotes(List<String> ids, Place to) async {
    if (!canWriteNotes(to) || !tree.contains(to)) return () async => false;
    await writeOpenNotes();
    final mine = await notes.within(ids, _writable);
    final accounts = await notes.accountOf(mine);
    final near = [
      for (final id in mine)
        if (accounts[id] == to.accountId) id,
    ];
    final far = [
      for (final id in mine)
        if (accounts[id] != to.accountId) id,
    ];
    await _filesCanGo(await notes.moves.filesNotSent(notes: far));
    final before = near.isEmpty ? null : await _many(near, {'category_id': to.categoryId}, account: to.accountId);
    final back = far.isEmpty ? null : await _movedAway(await notes.moves.moveNotes(far, to, logs: _logs));
    return () async {
      final done = await back?.call() ?? true;
      if (before != null) await undoMany(before);
      return done;
    };
  }
  Future<ManyUndo> archiveNotes(List<String> ids, bool archived) =>
      _many(ids, {'archived_at': archived ? isoNow() : null});
  Future<ManyUndo> trashNotes(List<String> ids) => _many(ids, {'trashed_at': isoNow()});

  Future<void> _then(Future<void> write) async {
    await write;
    await notesChanged();
  }

  // ---------------------------------------------------------------- reminders

  /// A person's own reminder is theirs, whatever their role; one for everyone is its editors' to change.
  bool canChangeReminder(Reminder r) => !r.forEveryone || (tree.account(r.accountId)?.canEdit ?? false);

  /// Whether a reminder on a note of [accountId] can be for everyone: others share it, and this person may edit.
  Future<bool> canRemindAll(String accountId) async {
    final a = tree.account(accountId);
    if (a == null || !a.canEdit || !a.sharedLook) return false;
    return (await repo.members(accountId)).where((m) => m.status == MemberStatus.active).length > 1;
  }

  Future<void> addReminder({
    required String accountId,
    required String noteId,
    String? blockId,
    required ReminderTime time,
    bool everyone = false,
  }) => _then(reminders.add(accountId: accountId, noteId: noteId, blockId: blockId, time: time, everyone: everyone));

  Future<void> changeReminder(Reminder r, ReminderTime time, {required bool everyone}) =>
      _then(reminders.change(r, time, everyone: everyone));

  Future<void> removeReminder(Reminder r) => _then(reminders.remove(r.id));

  /// A repeating one moves to its next time, a single one ends. Gives the row as it was, for an Undo; null when it
  /// has moved on already: [rang] is the time it was shown for, [when] is when it was pressed.
  Future<Map<String, Object?>?> doneReminder(String id, {DateTime? rang, DateTime? when}) async {
    final r = await reminders.find(id);
    if (r == null || r.doneAt != null || !canChangeReminder(r) || rang != null && r.at.isAfter(rang)) return null;
    final before = await reminders.done(r, when ?? DateTime.now());
    await notesChanged();
    return before;
  }

  Future<void> undoDone(Map<String, Object?> row) => _then(reminders.putBack(row));

  /// Rings once more at [until]; the repeat stays as it was. On one for everyone it is this person's own.
  Future<void> snoozeReminder(String id, DateTime until, {DateTime? rang}) async {
    final r = await reminders.find(id);
    if (r == null || r.doneAt != null || rang != null && r.at.isAfter(rang)) return;
    if (r.forEveryone) {
      await settings.setSnooze(r.id, r.at, until);
    } else {
      await reminders.snooze(r.id, until);
    }
    await notesChanged();
  }

  // ---------------------------------------------------------------- search

  Future<NotePage> search(Place scope, String query, {SearchFilter filter = SearchFilter.none, int page = 1}) =>
      notes.search(
        scope,
        query,
        filter: filter,
        edited: filter.bounds(DateTime.now(), settings.weekStart),
        page: page,
        open: lock.open,
      );

  /// So the first search has nothing to wait for.
  Future<void> prepareSearch() async {
    try {
      await notes.fillSearch();
    } on Object catch (e) {
      debugPrint('KeepFlow: search was not made ready (${e.runtimeType})');
    }
  }

  /// Whether [scope] holds a category that more than one person writes in.
  bool sharedIn(Place scope) => tree.tops.any((a) => a.sharedLook && (scope.isHome || a.id == scope.accountId));

  /// Who may have written a note in [scope]: (id, name), this person first.
  Future<List<(String, String)>> writersIn(Place scope) async {
    final others = <String, String>{};
    for (final a in tree.tops) {
      if (!a.sharedLook || !(scope.isHome || a.id == scope.accountId)) continue;
      for (final m in await repo.members(a.id)) {
        if (m.status == MemberStatus.active && m.userId != settings.userId && m.label.isNotEmpty) {
          others[m.userId] = m.label;
        }
      }
    }
    final names = [for (final e in others.entries) (e.key, e.value)]
      ..sort((a, b) => a.$2.toLowerCase().compareTo(b.$2.toLowerCase()));
    return [(settings.userId, 'You'), ...names];
  }

  // ---------------------------------------------------------------- the trash

  /// Top-level entries only: a category in the trash inside another one goes with it.
  Future<List<TrashedCategory>> trashedCategories() async {
    final kept = await notes.keptCounts();
    final rows = {for (final c in _categories) c.id: c};
    final breaks = CategoryTree.loopBreaks(_categories);
    String? parentOf(Category c) => breaks.contains(c.id) ? null : c.parentId;
    final children = <String?, List<Category>>{};
    for (final c in _categories) {
      (children[parentOf(c)] ??= []).add(c);
    }
    List<Category> below(String id) => [
      for (final c in children[id] ?? const <Category>[]) ...[c, ...below(c.id)],
    ];
    int notesIn(String account, Iterable<String?> categories) => categories.fold(0, (n, c) => n + (kept[(account, c)] ?? 0));

    final out = <TrashedCategory>[];
    for (final a in _accounts) {
      final at = a.trashedAt;
      if (at == null) continue;
      final inside = [for (final c in _categories) if (c.accountId == a.id) c];
      out.add(TrashedCategory(
        place: Place.top(a.id),
        name: a.name,
        icon: a.icon,
        color: a.color,
        trashedAt: at,
        subCategories: inside.length,
        notes: notesIn(a.id, [null, ...inside.map((c) => c.id)]),
        from: '',
        canChange: a.canManage,
      ));
    }
    for (final c in _categories) {
      final at = c.trashedAt;
      final account = tree.account(c.accountId);
      if (at == null || account == null) continue;
      // Under another category in the trash: it is part of that entry.
      var hidden = false;
      for (var up = rows[parentOf(c)]; up != null && !hidden; up = rows[parentOf(up)]) {
        hidden = up.trashedAt != null;
      }
      if (hidden) continue;
      final inside = below(c.id);
      final over = parentOf(c);
      final parent = over != null && rows.containsKey(over) ? Place.sub(c.accountId, over) : Place.top(c.accountId);
      out.add(TrashedCategory(
        place: Place.sub(c.accountId, c.id),
        name: c.name,
        icon: c.icon,
        color: c.color,
        trashedAt: at,
        subCategories: inside.length,
        notes: notesIn(c.accountId, [c.id, ...inside.map((x) => x.id)]),
        from: tree.path(parent).map((x) => x.name).join(' > '),
        canChange: account.canEdit,
      ));
    }
    out.sort((a, b) => b.trashedAt.compareTo(a.trashedAt));
    return out;
  }

  /// Out of the trash with everything in it; into the top category when the one it sat in is gone.
  Future<void> restoreCategory(Place p) async {
    if (p.isTop) {
      await repo.trashAccount(p.accountId!, null);
    } else {
      final c = _categories.where((x) => x.id == p.categoryId).firstOrNull;
      if (c == null) return;
      final parentGone = c.parentId != null && !_categories.any((x) => x.id == c.parentId);
      await repo.untrashCategory(c.id, toTop: parentGone);
      await _log(c.accountId, Verb.restored, category: c.id);
    }
    await _refresh();
  }

  /// Gone for good, with every sub-category and note in it.
  Future<void> deleteCategoryForever(Place p) async {
    if (p.isTop) {
      await notes.purge(account: p.accountId);
    } else {
      await notes.purge(categories: _withBelow([p.categoryId!]));
      await _log(p.accountId!, Verb.purged, category: p.categoryId);
    }
    await _refresh();
  }

  /// [ids] and every sub-category under them, those in the trash too.
  List<String> _withBelow(List<String> ids) {
    final out = [...ids];
    final seen = {...ids};
    for (var i = 0; i < out.length; i++) {
      for (final c in _categories) {
        if (c.parentId == out[i] && seen.add(c.id)) out.add(c.id);
      }
    }
    return out;
  }

  /// Everything in the trash that this person may delete.
  Future<void> emptyTrash() async {
    final categories = await trashedCategories();
    final loose = [
      for (final n in await notes.trashedNotes())
        if (tree.account(n.accountId)?.canEdit ?? false) n.id,
    ];
    await notes.purge(notes: loose);
    for (final c in categories) {
      if (c.canChange) await deleteCategoryForever(c.place);
    }
    await _refresh();
  }

  /// What has been in the trash for its 30 days goes for good, on this device first and then on every other.
  /// Only where this person may write: a viewer's device waits for the others.
  Future<void> purgeExpired() async {
    final now = DateTime.now();
    bool expired(DateTime at) => NoteRepository.daysLeft(at, now) == 0;
    bool writes(String accountId) => _accounts.where((a) => a.id == accountId).firstOrNull?.canEdit ?? false;
    final old = [
      for (final n in await notes.trashedNotes())
        if (expired(n.trashedAt!) && writes(n.accountId)) n.id,
    ];
    final categories = [
      for (final c in _categories)
        if (c.trashedAt case final at? when expired(at) && writes(c.accountId)) c.id,
    ];
    final accounts = [
      for (final a in _accounts)
        if (a.trashedAt case final at? when expired(at) && a.canManage) a.id,
    ];
    if (old.isEmpty && categories.isEmpty && accounts.isEmpty) return;
    await notes.purge(notes: old, categories: _withBelow(categories));
    for (final id in accounts) {
      await notes.purge(account: id);
    }
    await _read();
  }

  /// Into the trash with everything under it; [restore] brings it all back.
  Future<void> trash(Place p) async {
    final now = DateTime.now();
    if (p.isTop) {
      await repo.trashAccount(p.accountId!, now);
    } else {
      await repo.trashCategory(p.categoryId!, now);
      await _log(p.accountId!, Verb.deleted, category: p.categoryId);
    }
    await _refresh();
  }

  /// Undo of [trash].
  Future<void> restore(Place p) async {
    if (p.isTop) {
      await repo.trashAccount(p.accountId!, null);
    } else {
      await repo.trashCategory(p.categoryId!, null);
      await _log(p.accountId!, Verb.restored, category: p.categoryId);
    }
    await _refresh();
  }
}
