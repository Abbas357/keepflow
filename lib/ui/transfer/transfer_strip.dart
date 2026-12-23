import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/routing/app_router.dart';
import '../../core/theme/app_theme.dart';
import '../../state/app_controller.dart';

/// Under every other page while an import or an export runs, and until its end was looked at.
class TransferStrip extends StatelessWidget {
  final String location;
  final Widget child;

  const TransferStrip({super.key, required this.location, required this.child});

  @override
  Widget build(BuildContext context) {
    final job = context.read<AppController>().transfer;
    return ListenableBuilder(
      listenable: job,
      child: child,
      builder: (context, child) {
        final shown = job.label != null && !job.watched && location != Routes.transfer;
        // The page keeps its place in the tree, so what is open in it stays as it is.
        return Column(
          children: [
            Expanded(
              child: MediaQuery.removePadding(context: context, removeBottom: shown, child: child!),
            ),
            if (shown) _strip(context),
          ],
        );
      },
    );
  }

  Widget _strip(BuildContext context) {
    final job = context.read<AppController>().transfer;
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final says = job.running
        ? '${job.label}${job.total > 1 ? ', ${job.done} of ${job.total}' : ''}'
        : '${job.label} has ended';
    return Semantics(
      container: true,
      liveRegion: !job.running,
      child: Material(
        color: scheme.surface,
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (job.running)
                LinearProgressIndicator(value: job.part, minHeight: 3)
              else
                Divider(height: 1, color: context.tone.hairline),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 2, 8, 2),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(says, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.bodyMedium),
                    ),
                    TextButton(
                      onPressed: () => context.go(Routes.transfer),
                      child: Text(job.running ? 'Show' : 'See the result'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
