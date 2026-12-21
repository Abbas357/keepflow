import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../parts.dart';
import '../widgets/common.dart';
import '../widgets/part.dart';

/// A scanner types the code and presses Enter. Keys in a fast burst are kept from the sell screen's shortcuts; off while a dialog is open.
class ScanCatcher extends StatefulWidget {
  final ValueChanged<String> onScan;
  final bool enabled;
  final Widget child;

  const ScanCatcher({super.key, required this.onScan, this.enabled = true, required this.child});

  @override
  State<ScanCatcher> createState() => _ScanCatcherState();
}

class _ScanCatcherState extends State<ScanCatcher> {
  /// A scanner types each key within a few milliseconds; a person is slower.
  static const _burstGap = Duration(milliseconds: 100);

  final _buffer = StringBuffer();
  Duration? _last;

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    super.dispose();
  }

  static bool get _typingInField =>
      FocusManager.instance.primaryFocus?.context?.findAncestorStateOfType<EditableTextState>() != null;

  /// Dialogs open on the root navigator, above the one this screen is in.
  bool get _onTop {
    if (!(ModalRoute.of(context)?.isCurrent ?? true)) return false;
    var dialog = false;
    Navigator.maybeOf(context, rootNavigator: true)?.popUntil((top) {
      dialog = top is PopupRoute;
      return true;
    });
    return !dialog;
  }

  bool _onKey(KeyEvent e) {
    if (!widget.enabled || !mounted || e is! KeyDownEvent) return false;
    if (_typingInField || !_onTop) {
      _buffer.clear();
      return false;
    }
    final inBurst = _last != null && e.timeStamp - _last! <= _burstGap;
    if (!inBurst) _buffer.clear();
    _last = e.timeStamp;
    if (e.logicalKey == LogicalKeyboardKey.enter || e.logicalKey == LogicalKeyboardKey.numpadEnter) {
      final code = _buffer.toString();
      _buffer.clear();
      if (code.length < 3) return false;
      widget.onScan(code);
      return true;
    }
    final ch = e.character;
    if (ch != null && ch.length == 1 && ch.codeUnitAt(0) > 0x20 && ch.codeUnitAt(0) < 0x7f) {
      final mid = _buffer.isNotEmpty;
      _buffer.write(ch);
      return mid;
    }
    if (e.character != null || !_modifier(e.logicalKey)) _buffer.clear();
    return false;
  }

  static bool _modifier(LogicalKeyboardKey k) =>
      k == LogicalKeyboardKey.shiftLeft || k == LogicalKeyboardKey.shiftRight || k == LogicalKeyboardKey.capsLock;

  @override
  Widget build(BuildContext context) => widget.child;
}

/// [onCode] returns the words to show, or null to close the camera.
Future<void> openCameraScanner(BuildContext context, {required Future<String?> Function(String code) onCode}) async {
  if (!await loadPart(context, cameraScanPart) || !context.mounted) return;
  await openAdaptive<void>(context, cameraScanner(onCode), width: 520, height: 600);
}
