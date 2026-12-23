import 'dart:async';

import 'package:flutter/foundation.dart';

/// The import or the export that is running, or that ended and was not looked at yet. There is one at a time, and it
/// goes on whatever page is open.
class TransferJob extends ChangeNotifier {
  /// "Import" or "Export", while it runs and after.
  String? label;
  int done = 0;
  int total = 0;
  bool running = false;
  bool _stop = false;

  /// What it ended with: the page that started it knows what this is.
  Object? result;

  /// Dropped by a sign-out: nothing of it is shown any more.
  int _run = 0;
  Future<void>? _working;

  bool get stopping => _stop;

  bool _watched = false;

  /// A window over the pages shows it, so the strip under them need not.
  bool get watched => _watched;
  set watched(bool on) {
    _watched = on;
    notifyListeners();
  }

  /// From 0 to 1; null while it is not known.
  double? get part => total == 0 ? null : done / total;

  /// Runs [work], which calls `step` as it goes and ends when `stopped` says so. Its answer is [result].
  Future<void> start(
    String label,
    int total,
    Future<Object> Function(void Function(int done) step, bool Function() stopped) work,
  ) async {
    if (running) return;
    final run = ++_run;
    this.label = label;
    this.total = total;
    done = 0;
    running = true;
    _stop = false;
    result = null;
    notifyListeners();
    Object? end;
    final ended = Completer<void>();
    _working = ended.future;
    try {
      end = await work((n) {
        if (run != _run) return;
        final was = this.total == 0 ? 0 : done * 200 ~/ this.total;
        done = n;
        // A run of small steps is drawn a few hundred times, not thousands.
        if (this.total == 0 || done * 200 ~/ this.total != was) notifyListeners();
      }, () => _stop || run != _run);
    } finally {
      ended.complete();
      if (run == _run) {
        running = false;
        result = end;
        notifyListeners();
      }
    }
  }

  void stop() {
    if (!running) return;
    _stop = true;
    notifyListeners();
  }

  /// It was seen.
  void close() {
    if (running) return;
    label = null;
    result = null;
    notifyListeners();
  }

  /// Before the notes on this device are emptied or replaced: what runs writes nothing after this.
  Future<void> end() async {
    final working = _working;
    forget();
    // An export may be waiting for a slow connection, and only reads.
    await working?.timeout(const Duration(seconds: 20), onTimeout: () {});
  }

  /// The device's copy of everything goes, so what was made of it goes too.
  void forget() {
    _run++;
    running = false;
    label = null;
    result = null;
    notifyListeners();
  }
}
