import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';

/// A piece of the app the web fetches when first used (`import ... deferred as`). Phones and desktops have it inside the app, so there it is ready at once.
class Part {
  final Future<void> Function() _fetch;

  Part(this._fetch);

  bool _ready = false;
  Future<void>? _loading;

  bool get ready => _ready;

  Future<void> load() => _loading ??= () async {
    try {
      await _fetch();
      _ready = true;
    } catch (_) {
      // So Try again asks the network again.
      _loading = null;
      rethrow;
    }
  }();
}

/// Shows [builder] once [part] has arrived: until then a loader in the centre, and Try again if it cannot arrive.
class PartView extends StatefulWidget {
  final Part part;
  final Widget Function() builder;

  /// What stands around the loader, for a part that is a whole page.
  final Widget Function(Widget body)? frame;

  const PartView(this.part, this.builder, {super.key, this.frame});

  @override
  State<PartView> createState() => _PartViewState();
}

class _PartViewState extends State<PartView> {
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    if (!widget.part.ready) _load();
  }

  @override
  void didUpdateWidget(PartView old) {
    super.didUpdateWidget(old);
    if (old.part != widget.part && !widget.part.ready) _load();
  }

  Future<void> _load() async {
    final part = widget.part;
    if (_failed) setState(() => _failed = false);
    try {
      await part.load();
    } catch (_) {
      if (mounted && part == widget.part) setState(() => _failed = true);
      return;
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    if (widget.part.ready) return widget.builder();
    final body = _failed ? PartFailed(onRetry: _load) : const Center(child: CircularProgressIndicator());
    return widget.frame?.call(body) ?? body;
  }
}

class PartFailed extends StatelessWidget {
  final VoidCallback onRetry;

  const PartFailed({super.key, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.cloud_off_outlined, size: 32, color: context.cash.muted),
              const SizedBox(height: 10),
              Text(_failedText, style: t.bodyMedium, textAlign: TextAlign.center),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: onRetry,
                icon: const Icon(Icons.refresh_rounded),
                label: const Text('Try again'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

const _failedText = 'This part of Cash Flow could not be loaded. Check the connection and try again.';

/// For a button: true once [part] is here. A loader covers the page only if it takes a moment.
Future<bool> loadPart(BuildContext context, Part part) async {
  if (part.ready) return true;
  final loading = part.load().then((_) => true, onError: (_) => false);
  final soon = await Future.any([loading, Future<bool?>.delayed(const Duration(milliseconds: 200))]);
  if (soon == true) return true;
  if (!context.mounted) return false;
  return await showDialog<bool>(context: context, barrierDismissible: false, builder: (_) => _PartDialog(part)) ?? false;
}

class _PartDialog extends StatefulWidget {
  final Part part;

  const _PartDialog(this.part);

  @override
  State<_PartDialog> createState() => _PartDialogState();
}

class _PartDialogState extends State<_PartDialog> {
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (_failed) setState(() => _failed = false);
    try {
      await widget.part.load();
    } catch (_) {
      if (mounted) setState(() => _failed = true);
      return;
    }
    if (mounted) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    if (!_failed) return const Center(child: CircularProgressIndicator());
    return AlertDialog(
      content: const Text(_failedText),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Close')),
        FilledButton(onPressed: _load, child: const Text('Try again')),
      ],
    );
  }
}
