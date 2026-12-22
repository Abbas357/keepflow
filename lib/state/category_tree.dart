import '../data/models/models.dart';
import 'positions.dart';
import 'search.dart';

/// One step of a path: a top category, or a sub-category inside it.
class Crumb {
  final Place place;
  final String name;
  final String? icon;
  final String? color;

  const Crumb(this.place, this.name, this.icon, this.color);
}

class SearchHit {
  final Place place;
  final String name;
  final String? icon;
  final String? color;

  /// From the top category down to the one found, itself included.
  final List<Crumb> path;

  const SearchHit(this.place, this.name, this.icon, this.color, this.path);

  String get pathText => path.map((c) => c.name).join(' > ');
}

/// The categories as a tree, built from rows read from the database. Only what shows is in it: a category in the trash hides everything under it.
class CategoryTree {
  static const maxName = 60;

  final List<Account> tops;
  final Map<String, Account> _accounts;
  final Map<String, Category> _live;
  final Map<(String, String?), List<Category>> _children;
  final Set<String> _breaks;

  CategoryTree._(this.tops, this._accounts, this._live, this._children, this._breaks);

  static final empty = CategoryTree(const [], const []);

  /// [accounts] in Home's order, trashed ones left out. [categories] may hold trashed rows and rows whose parent is not here: they are left out, with all under them.
  /// A loop of parents is broken as [loopBreaks] says.
  factory CategoryTree(List<Account> accounts, Iterable<Category> categories) {
    final tops = [for (final a in accounts) if (a.trashedAt == null) a];
    final byAccount = {for (final a in tops) a.id: a};
    final breaks = loopBreaks(categories);
    final rows = {for (final c in categories) if (byAccount.containsKey(c.accountId) && c.trashedAt == null) c.id: c};
    final children = <(String, String?), List<Category>>{};
    final live = <String, Category>{};
    // From each top category down, so a missing parent leaves its rows out until it arrives.
    final waiting = <String?, List<Category>>{};
    for (final c in rows.values) {
      (waiting[breaks.contains(c.id) ? null : c.parentId] ??= []).add(c);
    }
    void visit(String accountId, String? parentId) {
      final list = [
        for (final c in waiting[parentId] ?? const <Category>[])
          if (c.accountId == accountId && !live.containsKey(c.id)) c,
      ]..sort(compare);
      if (list.isEmpty) return;
      children[(accountId, parentId)] = list;
      for (final c in list) {
        live[c.id] = c;
      }
      for (final c in list) {
        visit(accountId, c.id);
      }
    }

    for (final a in tops) {
      visit(a.id, null);
    }
    return CategoryTree._(tops, byAccount, live, children, breaks);
  }

  /// The categories at which loops of parents are broken: each goes directly in its top category. Two devices
  /// offline can make a loop (A under B on one, B under A on the other); it is broken at the one changed last,
  /// ties by id. The rule reads the rows alone, so every device breaks it at the same place.
  static Set<String> loopBreaks(Iterable<Category> categories) {
    final rows = {for (final c in categories) c.id: c};
    final seen = <String, bool>{};
    final breaks = <String>{};
    bool later(Category a, Category b) {
      final c = a.updatedAt.compareTo(b.updatedAt);
      return c != 0 ? c > 0 : a.id.compareTo(b.id) > 0;
    }

    for (final start in rows.keys) {
      final path = <String>[];
      String? id = start;
      // false while on the path being walked, true once done.
      while (id != null && rows.containsKey(id) && !seen.containsKey(id)) {
        seen[id] = false;
        path.add(id);
        id = rows[id]!.parentId;
      }
      if (id != null && seen[id] == false) {
        final loop = path.sublist(path.indexOf(id));
        breaks.add(loop.reduce((a, b) => later(rows[a]!, rows[b]!) ? a : b));
      }
      for (final p in path) {
        seen[p] = true;
      }
    }
    return breaks;
  }

  /// Siblings by position, ties broken by id, so every device shows the same order.
  static int compare(Category a, Category b) {
    final c = a.position.compareTo(b.position);
    return c != 0 ? c : a.id.compareTo(b.id);
  }

  /// The parent [c] shows under: none where a loop is broken.
  String? _up(Category c) => _breaks.contains(c.id) ? null : c.parentId;

  Account? account(String? id) => _accounts[id];
  Category? category(String? id) => _live[id];

  bool contains(Place p) {
    if (p.isHome) return true;
    if (!_accounts.containsKey(p.accountId)) return false;
    if (p.categoryId == null) return true;
    return _live[p.categoryId]?.accountId == p.accountId;
  }

  /// The sub-categories directly in [p], in order. Home holds the top categories, which are [tops].
  List<Category> children(Place p) =>
      p.isHome ? const [] : _children[(p.accountId!, p.categoryId)] ?? const [];

  Place parentOf(Place p) {
    if (p.isHome || p.isTop) return const Place.home();
    final c = _live[p.categoryId];
    final parent = c == null ? null : _up(c);
    return parent == null ? Place.top(p.accountId!) : Place.sub(p.accountId!, parent);
  }

  /// From the top category down to [p], [p] included. Empty for Home or a place that is not here.
  List<Crumb> path(Place p) {
    if (!contains(p) || p.isHome) return const [];
    final a = _accounts[p.accountId]!;
    final out = <Crumb>[];
    for (var c = _live[p.categoryId]; c != null; c = _live[_up(c)]) {
      out.add(Crumb(Place.sub(c.accountId, c.id), c.name, c.icon, c.color));
    }
    out.add(Crumb(Place.top(a.id), a.name, a.icon, a.color));
    return out.reversed.toList();
  }

  String name(Place p) => p.isHome ? 'Home' : path(p).lastOrNull?.name ?? '';

  /// Every category under [p], [p] itself left out, each before what is inside it.
  List<Category> under(Place p) {
    if (!contains(p)) return const [];
    final out = <Category>[];
    void walk(String accountId, String? parentId) {
      for (final c in _children[(accountId, parentId)] ?? const <Category>[]) {
        out.add(c);
        walk(accountId, c.id);
      }
    }

    if (p.isHome) {
      for (final a in tops) {
        walk(a.id, null);
      }
    } else {
      walk(p.accountId!, p.categoryId);
    }
    return out;
  }

  /// Categories whose name has what [query] asks for, in [p] and everything under it. On Home that is every category, the top ones too. Names that start with it come first.
  List<SearchHit> search(Place p, String query) {
    final q = SearchQuery.parse(query);
    if (q.want.isEmpty) return const [];
    final hits = <SearchHit>[];
    final later = <SearchHit>[];
    void consider(Place place, String name, String? icon, String? color) {
      if (!q.matches(name)) return;
      final hit = SearchHit(place, name, icon, color, path(place));
      (q.ranges(name).first.$1 == 0 ? hits : later).add(hit);
    }

    if (p.isHome) {
      for (final a in tops) {
        consider(Place.top(a.id), a.name, a.icon, a.color);
      }
    }
    for (final c in under(p)) {
      consider(Place.sub(c.accountId, c.id), c.name, c.icon, c.color);
    }
    return [...hits, ...later];
  }

  /// Whether a category directly in [parent] already has this name, whatever the capitals. [except] is the one being renamed.
  bool nameTaken(Place parent, String name, {String? except}) {
    final n = fold(name);
    if (parent.isHome) return tops.any((a) => a.id != except && fold(a.name) == n);
    return children(parent).any((c) => c.id != except && fold(c.name) == n);
  }

  static String fold(String s) => s.trim().toLowerCase();

  static double between(double? before, double? after) => Positions.between(before, after);

  /// New positions for moving [id] to [index] among [siblings] (in order). Only the moved one changes, unless its neighbours leave no room between them: then the run after it is moved on, and nothing more.
  static Map<String, double> moveTo(List<Category> siblings, String id, int index) =>
      Positions.moveTo([for (final c in siblings) (c.id, c.position)], id, index);
}
