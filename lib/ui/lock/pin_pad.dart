import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme/app_theme.dart';
import '../../state/app_lock.dart';

/// Ten digits to press, and what was pressed as dots. The keyboard types into it too: digits, Backspace and Enter.
class PinPad extends StatefulWidget {
  /// Given a PIN of the right length; the pad is empty again at once.
  final ValueChanged<String> onDone;

  /// What the button under the digits does, for its tooltip.
  final String action;
  final bool enabled;

  const PinPad({super.key, required this.onDone, required this.action, this.enabled = true});

  @override
  State<PinPad> createState() => _PinPadState();
}

class _PinPadState extends State<PinPad> {
  final _focus = FocusNode(debugLabel: 'PIN pad');
  String _pin = '';

  @override
  void didUpdateWidget(PinPad old) {
    super.didUpdateWidget(old);
    if (widget.enabled && !old.enabled) _focus.requestFocus();
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  void _press(String digit) {
    if (!widget.enabled || _pin.length >= AppLock.pinMax) return;
    setState(() => _pin += digit);
  }

  void _back() {
    if (_pin.isNotEmpty) setState(() => _pin = _pin.substring(0, _pin.length - 1));
  }

  void _done() {
    final pin = _pin;
    if (!widget.enabled || !AppLock.fits(pin)) return;
    setState(() => _pin = '');
    widget.onDone(pin);
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent e) {
    if (e is KeyUpEvent) return KeyEventResult.ignored;
    final key = e.logicalKey;
    if (key == LogicalKeyboardKey.backspace) {
      _back();
    } else if (key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter) {
      if (e is KeyDownEvent) _done();
    } else if (e is KeyDownEvent && RegExp(r'^[0-9]$').hasMatch(e.character ?? '')) {
      _press(e.character!);
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final tone = context.tone;
    final text = Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w500);
    Widget key({required Widget child, required String tip, VoidCallback? onTap, Color? color}) => Expanded(
      child: Padding(
        padding: const EdgeInsets.all(5),
        child: Tooltip(
          message: tip,
          excludeFromSemantics: true,
          child: Material(
            color: color ?? scheme.surfaceContainerHigh,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: color == null ? BorderSide(color: tone.muted.withValues(alpha: 0.35)) : BorderSide.none,
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              canRequestFocus: false,
              onTap: onTap,
              child: Semantics(
                button: true,
                enabled: onTap != null,
                label: tip,
                excludeSemantics: true,
                child: SizedBox(height: 56, child: Center(child: child)),
              ),
            ),
          ),
        ),
      ),
    );
    Widget digit(String d) => key(
      child: Text(d, style: text?.copyWith(color: widget.enabled ? null : tone.muted)),
      tip: d,
      onTap: widget.enabled ? () => _press(d) : null,
    );
    final ready = widget.enabled && AppLock.fits(_pin);
    return Focus(
      focusNode: _focus,
      autofocus: true,
      onKeyEvent: _onKey,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 288),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Semantics(
              liveRegion: true,
              label: '${_pin.length} of ${AppLock.pinMin} to ${AppLock.pinMax} digits',
              child: SizedBox(
                height: 32,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    for (var i = 0; i < (_pin.length < AppLock.pinMin ? AppLock.pinMin : _pin.length); i++)
                      Container(
                        width: 13,
                        height: 13,
                        margin: const EdgeInsets.symmetric(horizontal: 6),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: i < _pin.length ? scheme.primary : null,
                          border: Border.all(color: i < _pin.length ? scheme.primary : tone.muted, width: 1.5),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            for (final row in const ['123', '456', '789']) Row(children: [for (final d in row.split('')) digit(d)]),
            Row(
              children: [
                key(
                  child: Icon(Icons.backspace_outlined, color: tone.muted),
                  tip: 'Delete the last digit',
                  color: Colors.transparent,
                  onTap: _pin.isEmpty ? null : _back,
                ),
                digit('0'),
                key(
                  child: Icon(Icons.check_rounded, color: ready ? scheme.onPrimary : tone.muted),
                  tip: widget.action,
                  color: ready ? scheme.primary : Colors.transparent,
                  onTap: ready ? _done : null,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
