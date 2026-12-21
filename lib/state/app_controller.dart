import 'package:flutter/widgets.dart';

import '../data/models/models.dart';
import '../data/repositories/app_repository.dart';
import 'category_tree.dart';
import 'settings_controller.dart';

/// Why a name was refused, in words for the person.
class NameProblem implements Exception {
  final String message;
  const NameProblem(this.message);

  @override
  String toString() => message;
}

class AppController extends ChangeNotifier {
  final AppRepository repo;
  final SettingsController settings;

  AppController(this.repo, this.settings) {
    settings.addListener(_onSettings);
  }

  static const starterName = 'My notes';

  bool loading = true;
  List<Account> _accounts = const [];
  List<Category> _categories = const [];
  CategoryTree tree = CategoryTree.empty;

  /// Bumped on every write so pages that load their own data know to reload.
  int revision = 0;

  /// The top categories that show, in Home's order.
  List<Account> get accounts => tree.tops;

  void _onSettings() {
    repo.actor = Actor(settings.userId, settings.displayName);
    notifyListeners();
  }

  @override
  void dispose() {
    settings.removeListener(_onSettings);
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
    tree = CategoryTree(_accounts, _categories);
  }

  Future<void> load() async {
    await _starter();
    await _read();
    loading = false;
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
    await _starter();
    await _read();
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

  /// How many sub-categories go with [p] if it is deleted.
  int countUnder(Place p) => tree.under(p).length;

  /// Into the trash with everything under it; [restore] brings it all back.
  Future<void> trash(Place p) async {
    final now = DateTime.now();
    if (p.isTop) {
      await repo.trashAccount(p.accountId!, now);
    } else {
      await repo.trashCategory(p.categoryId!, now);
    }
    await _refresh();
  }

  Future<void> restore(Place p) async {
    if (p.isTop) {
      await repo.trashAccount(p.accountId!, null);
    } else {
      await repo.trashCategory(p.categoryId!, null);
    }
    await _refresh();
  }
}
