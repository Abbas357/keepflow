import 'package:flutter/foundation.dart';

/// The notes chosen in one list, across its pages, each with whether it is pinned. Ids only: the cards come and go
/// with the pages, the choice stays.
class NoteSelection extends ChangeNotifier {
  final _chosen = <String, bool>{};

  /// Where a Shift+click range starts: the last card chosen or let go by a click.
  String? _anchor;

  bool get isEmpty => _chosen.isEmpty;
  bool get isNotEmpty => _chosen.isNotEmpty;
  int get count => _chosen.length;
  List<String> get ids => _chosen.keys.toList();
  bool contains(String id) => _chosen.containsKey(id);

  /// Every chosen note is pinned: Pin offers to unpin them.
  bool get allPinned => _chosen.isNotEmpty && _chosen.values.every((p) => p);

  /// In or out, one note.
  void toggle(String id, {required bool pinned}) {
    if (_chosen.remove(id) == null) _chosen[id] = pinned;
    _anchor = id;
    notifyListeners();
  }

  /// Every note from the last one clicked to [id], in the order of [page] (ids and whether each is pinned), as
  /// Shift+click chooses. With no start on this page it chooses [id] alone.
  void range(List<(String, bool)> page, String id) {
    final order = [for (final (i, _) in page) i];
    final from = _anchor == null ? -1 : order.indexOf(_anchor!);
    final to = order.indexOf(id);
    if (to < 0) return;
    if (from < 0) {
      final pinned = page[to].$2;
      _chosen[id] = pinned;
      _anchor = id;
      notifyListeners();
      return;
    }
    final (a, b) = from <= to ? (from, to) : (to, from);
    for (final (i, pinned) in page.sublist(a, b + 1)) {
      _chosen[i] = pinned;
    }
    notifyListeners();
  }

  /// Adds every note of [notes]: the page on screen, or every one in the list, read from the database.
  void add(Iterable<(String, bool)> notes) {
    for (final (id, pinned) in notes) {
      _chosen[id] = pinned;
    }
    notifyListeners();
  }

  /// Notes gone from the list, by sync or by a change here, leave the choice.
  void keepOnly(Set<String> ids) {
    final before = _chosen.length;
    _chosen.removeWhere((id, _) => !ids.contains(id));
    if (_chosen.length != before) notifyListeners();
  }

  void clear() {
    if (_chosen.isEmpty && _anchor == null) return;
    _chosen.clear();
    _anchor = null;
    notifyListeners();
  }
}
