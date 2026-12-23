import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../state/app_lock.dart';
import 'pin_pad.dart';

/// Asks for the PIN: on the lock screen, and in a dialog before a private note.
class PinCheck extends StatefulWidget {
  final AppLock lock;
  final String action;
  final VoidCallback onPassed;

  const PinCheck({super.key, required this.lock, required this.onPassed, this.action = 'Unlock'});

  @override
  State<PinCheck> createState() => _PinCheckState();
}

class _PinCheckState extends State<PinCheck> {
  Timer? _tick;
  bool _wrong = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _count();
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  void _count() {
    _tick?.cancel();
    if (widget.lock.wait == Duration.zero) return;
    _tick = Timer.periodic(const Duration(seconds: 1), (t) {
      if (widget.lock.wait == Duration.zero) t.cancel();
      setState(() => _wrong = false);
    });
  }

  Future<void> _try(String pin) async {
    setState(() => _busy = true);
    // The pad shows that it was heard before the PIN is worked through.
    await WidgetsBinding.instance.endOfFrame;
    final right = await widget.lock.tryPin(pin);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _wrong = !right;
    });
    if (right) return widget.onPassed();
    _count();
  }

  static String _in(Duration d) {
    final s = (d.inMilliseconds / 1000).ceil();
    return s < 60 ? '$s ${s == 1 ? 'second' : 'seconds'}' : '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')} minutes';
  }

  @override
  Widget build(BuildContext context) {
    final wait = widget.lock.wait;
    final waiting = wait > Duration.zero;
    final t = Theme.of(context).textTheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        PinPad(action: widget.action, enabled: !waiting && !_busy, onDone: _try),
        const SizedBox(height: 8),
        ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 40, maxWidth: 288),
          child: Semantics(
            liveRegion: !waiting,
            child: Text(
              waiting
                  ? 'Too many wrong tries. Try again in ${_in(wait)}.'
                  : _wrong
                  ? 'That is not the PIN. Try again.'
                  : '',
              textAlign: TextAlign.center,
              style: t.bodyMedium?.copyWith(color: context.tone.late),
            ),
          ),
        ),
      ],
    );
  }
}
