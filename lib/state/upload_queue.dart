/// One file on its way to the cloud.
class Upload {
  final String id;

  /// How often it was tried and failed.
  final int tries;

  /// Not before this; null for at once.
  final DateTime? notBefore;

  /// Where a big upload begun earlier goes on.
  final String? session;

  const Upload(this.id, {this.tries = 0, this.notBefore, this.session});
}

/// What waits to go to the cloud and in which order, one at a time: a plain state machine that never touches the
/// network, the disk or a timer. Whoever runs it keeps [waiting] in the database, so it is there after a restart.
class UploadQueue {
  final _items = <Upload>[];

  /// The one being sent, and how much of it is there, from 0 to 1.
  String? sending;
  double progress = 0;

  UploadQueue([Iterable<Upload> kept = const []]) {
    _items.addAll(kept);
  }

  static const _first = Duration(seconds: 5);
  static const _longest = Duration(minutes: 30);

  /// 5 s, 20 s, 80 s and so on, up to half an hour.
  static Duration waitAfter(int tries) {
    var wait = _first;
    for (var i = 1; i < tries && wait < _longest; i++) {
      wait *= 4;
    }
    return wait < _longest ? wait : _longest;
  }

  List<Upload> get waiting => List.unmodifiable(_items);
  bool get isEmpty => _items.isEmpty;
  bool holds(String id) => _items.any((u) => u.id == id);
  Upload? find(String id) => _items.where((u) => u.id == id).firstOrNull;

  /// At the end of the queue; one already in it stays where it is.
  void add(String id) {
    if (!holds(id)) _items.add(Upload(id));
  }

  /// The next one to send now, marked as being sent; null when one is on its way already or none may go yet. One
  /// that has to wait does not hold up those behind it.
  Upload? start(DateTime now) {
    if (sending != null) return null;
    final next = _items.where((u) => u.notBefore == null || !u.notBefore!.isAfter(now)).firstOrNull;
    if (next == null) return null;
    sending = next.id;
    progress = 0;
    return next;
  }

  /// When the next one may go, for a timer; null when one is on its way or none waits.
  DateTime? wakeAt(DateTime now) {
    if (sending != null || _items.isEmpty) return null;
    return _items.map((u) => u.notBefore ?? now).reduce((a, b) => a.isBefore(b) ? a : b);
  }

  void moved(String id, double part) {
    if (sending == id) progress = part.clamp(0, 1).toDouble();
  }

  void session(String id, String? where) =>
      _replace(id, (u) => Upload(id, tries: u.tries, notBefore: u.notBefore, session: where));

  void done(String id) => remove(id);

  /// Waits longer each time, then is tried again.
  Upload? failed(String id, DateTime now) {
    if (sending == id) sending = null;
    return _replace(
      id,
      (u) => Upload(id, tries: u.tries + 1, notBefore: now.add(waitAfter(u.tries + 1)), session: u.session),
    );
  }

  /// Taken out of its note, or gone: it is not sent, and one being sent is let go.
  void remove(String id) {
    if (sending == id) sending = null;
    _items.removeWhere((u) => u.id == id);
  }

  /// The connection is back: nothing waits any longer.
  void wake() {
    for (final u in [..._items]) {
      if (u.notBefore != null) _replace(u.id, (u) => Upload(u.id, tries: u.tries, session: u.session));
    }
  }

  void clear() {
    _items.clear();
    sending = null;
  }

  Upload? _replace(String id, Upload Function(Upload u) make) {
    final i = _items.indexWhere((u) => u.id == id);
    return i < 0 ? null : _items[i] = make(_items[i]);
  }
}
