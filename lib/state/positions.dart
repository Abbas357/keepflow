/// Order by real numbers: something put between two others takes a number between theirs, and ties are broken by id.
abstract final class Positions {
  /// A position between two others; either may be missing, at either end.
  static double between(double? before, double? after) => switch ((before, after)) {
    (null, null) => 1,
    (final b?, null) => b + 1,
    (null, final a?) => a - 1,
    (final b?, final a?) => b + (a - b) / 2,
  };

  /// Positions for [count] new items put after [before] and ahead of [after] (the run that follows, in order).
  /// Only the new ones get numbers, unless there is no room between the neighbours: then the run after them is
  /// moved on, as far as it must be and no further, and [moved] says which.
  static ({List<double> fresh, Map<String, double> moved}) insert(
    double? before,
    List<(String, double)> after,
    int count,
  ) {
    if (count <= 0) return (fresh: const [], moved: const {});
    final next = after.firstOrNull?.$2;
    if (next == null) {
      final start = before ?? 0;
      return (fresh: [for (var i = 1; i <= count; i++) start + i], moved: const {});
    }
    if (before == null) {
      return (fresh: [for (var i = count; i >= 1; i--) next - i], moved: const {});
    }
    final step = (next - before) / (count + 1);
    final fresh = [for (var i = 1; i <= count; i++) before + step * i];
    var roomy = fresh.first > before && fresh.last < next;
    for (var i = 1; roomy && i < count; i++) {
      roomy = fresh[i] > fresh[i - 1];
    }
    if (roomy) return (fresh: fresh, moved: const {});
    final spread = [for (var i = 1; i <= count; i++) before + i];
    final moved = <String, double>{};
    var last = spread.last;
    for (final (id, position) in after) {
      if (position > last) break;
      last += 1;
      moved[id] = last;
    }
    return (fresh: spread, moved: moved);
  }

  /// New positions for moving [id] to [index] among [siblings] (in order). Only the moved one changes, unless its
  /// new neighbours leave no room between them.
  static Map<String, double> moveTo(List<(String, double)> siblings, String id, int index) {
    final rest = [
      for (final s in siblings)
        if (s.$1 != id) s,
    ];
    final to = index.clamp(0, rest.length);
    final r = insert(to > 0 ? rest[to - 1].$2 : null, rest.sublist(to), 1);
    return {id: r.fresh.single, ...r.moved};
  }
}
