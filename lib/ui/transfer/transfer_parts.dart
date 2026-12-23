import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../state/transfer/transfer_job.dart';

/// One fact of a preview or a result, with its sign.
class FactRow extends StatelessWidget {
  final IconData icon;
  final String text;
  final bool quiet;

  const FactRow(this.icon, this.text, {super.key, this.quiet = false});

  @override
  Widget build(BuildContext context) {
    final muted = context.tone.muted;
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: quiet ? muted : Theme.of(context).colorScheme.primary),
          const SizedBox(width: 12),
          Expanded(
            child: Text(text, style: quiet ? t.bodyMedium?.copyWith(color: muted) : t.bodyMedium),
          ),
        ],
      ),
    );
  }
}

/// How far the job is, with Stop.
class JobProgress extends StatelessWidget {
  final TransferJob job;

  const JobProgress(this.job, {super.key});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(value: job.part, minHeight: 8),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: Text(
                job.stopping ? 'Stopping' : (job.total > 1 ? '${job.done} of ${job.total} notes' : '${job.label}'),
                style: t.bodyMedium,
              ),
            ),
            if (job.total > 1) TextButton(onPressed: job.stopping ? null : job.stop, child: const Text('Stop')),
          ],
        ),
        Text('You can leave this page: it goes on while the app is open.', style: t.bodySmall),
      ],
    );
  }
}
