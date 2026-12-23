import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../data/models/models.dart';
import '../../state/app_controller.dart';
import 'lock_actions.dart';

/// In the place of what a private note says, until the check is passed: its title, and a button that asks.
class PrivateGate extends StatefulWidget {
  final Note note;

  /// Asks at once, for a note the person has just opened; not for one that closed by itself.
  final bool ask;

  const PrivateGate({super.key, required this.note, this.ask = false});

  @override
  State<PrivateGate> createState() => _PrivateGateState();
}

class _PrivateGateState extends State<PrivateGate> {
  @override
  void initState() {
    super.initState();
    if (!widget.ask) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final lock = context.read<AppController>().lock;
      if (lock.ready && !lock.locked && !lock.open && !lock.checking) unawaited(openPrivate(context));
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final lock = context.read<AppController>().lock;
    final title = widget.note.title.trim();
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 340),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.lock_outline_rounded, size: 40, color: context.tone.muted),
              const SizedBox(height: 12),
              Text(
                title.isEmpty ? 'Private note' : title,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: t.titleLarge,
              ),
              const SizedBox(height: 6),
              Text(
                lock.ready
                    ? 'This note is private.'
                    : 'This note is private. Set a PIN on this device to open private notes here.',
                textAlign: TextAlign.center,
                style: t.bodyMedium?.copyWith(color: context.tone.muted),
              ),
              const SizedBox(height: 20),
              FilledButton.icon(
                autofocus: true,
                onPressed: () => openPrivate(context),
                icon: const Icon(Icons.lock_open_rounded),
                label: Text(lock.ready ? 'Open' : 'Set a PIN'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
