import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../core/routing/app_router.dart';
import '../../core/theme/app_theme.dart';
import '../../data/db/app_database.dart';
import '../../services/cloud_sync.dart';
import '../../state/app_controller.dart';
import '../lock/lock_actions.dart';
import '../navigation/profile_footer.dart';
import '../widgets/common.dart';
import '../widgets/google_button.dart';

class BackupPage extends StatefulWidget {
  const BackupPage({super.key});

  @override
  State<BackupPage> createState() => _BackupPageState();
}

class _BackupPageState extends State<BackupPage> {
  bool _busy = false;

  static const _format = 'keepflow_backup';

  Future<void> _export() async {
    final app = context.read<AppController>();
    if (await app.notes.anyPrivate()) {
      if (!mounted || !await openPrivate(context, reason: 'The file holds private notes too') || !mounted) return;
    }
    setState(() => _busy = true);
    try {
      final dump = await app.repo.dump();
      final json = const JsonEncoder.withIndent(' ').convert({
        'format': _format,
        'version': 1,
        'created_at': DateTime.now().toUtc().toIso8601String(),
        'data': dump,
      });
      final stamp = DateFormat('yyyy-MM-dd_HHmm').format(DateTime.now());
      final uri = await app.lock.errand(
        () => FilePicker.saveFile(
          fileName: 'keepflow_backup_$stamp.json',
          bytes: Uint8List.fromList(utf8.encode(json)),
          mimeType: 'application/json',
          type: FileType.custom,
          allowedExtensions: ['json'],
        ),
      );
      if (uri != null && mounted) toast(context, 'Backup saved');
    } catch (e) {
      if (mounted) toast(context, 'Backup failed: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _import() async {
    final app = context.read<AppController>();
    final file = await app.lock.errand(
      () => FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: ['json'],
      ),
    );
    if (file == null || !mounted) return;
    final ok = await confirm(
      context,
      title: 'Restore this backup?',
      message: 'Everything currently in the app is replaced by the backup. '
          'Export a backup first if you want to keep it.',
      confirmLabel: 'Restore',
    );
    if (!ok) return;
    setState(() => _busy = true);
    try {
      final text = await file.xFile.readAsString();
      final root = jsonDecode(text) as Map<String, dynamic>;
      if (root['format'] != _format) throw const FormatException('Not a KeepFlow backup');
      final data = (root['data'] as Map<String, dynamic>).map(
        (table, rows) => MapEntry(
          table,
          (rows as List).map((r) => (r as Map).cast<String, Object?>()).toList(),
        ),
      );
      await app.transfer.end();
      await app.repo.restore(data);
      await AppDatabase.kept();
      await app.reload();
      if (mounted) toast(context, 'Backup restored');
    } catch (e) {
      if (mounted) toast(context, 'Restore failed: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;

    return Scaffold(
      appBar: AppBar(title: const Text('Backup and restore')),
      body: PageBody(
        maxWidth: 640,
        children: [
          SectionCard(
            title: 'On this device',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Save every category, at every depth, and every note to a single file. '
                  'Keep it on a USB drive, email it to yourself, or move it to a new phone.',
                  style: t.bodySmall,
                ),
                const SizedBox(height: 10),
                Text(
                  'Pictures, videos and files are not in it. They stay on this device and, once you are signed in, in '
                  'the cloud.',
                  style: t.bodySmall,
                ),
                const SizedBox(height: 10),
                Text(
                  'A backup restores this app as it was, in place of what is in it.\n'
                  'An export is for reading your notes anywhere, with their pictures and files.',
                  style: t.bodyMedium,
                ),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton.icon(
                    onPressed: () => context.go(Routes.transfer),
                    icon: const Icon(Icons.import_export_rounded),
                    label: const Text('Import and export'),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.lock_open_rounded, size: 18, color: context.tone.muted),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Private notes are in the file as plain text. Whoever has the file can read them, with no PIN '
                        'and no check, so keep it where only you can reach it.',
                        style: t.bodySmall,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed: _busy ? null : _export,
                  icon: const Icon(Icons.download_rounded),
                  label: const Text('Export backup'),
                ),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  onPressed: _busy ? null : _import,
                  icon: const Icon(Icons.upload_rounded),
                  label: const Text('Restore from file'),
                ),
                if (_busy) ...[
                  const SizedBox(height: 16),
                  LinearProgressIndicator(color: AppTheme.brandColor),
                ],
              ],
            ),
          ),
          if (context.watch<CloudSync?>()?.available ?? false) ...[
            const SizedBox(height: 12),
            const _CloudCard(),
          ],
        ],
      ),
    );
  }
}

class _CloudCard extends StatelessWidget {
  const _CloudCard();

  @override
  Widget build(BuildContext context) {
    final cloud = context.watch<CloudSync?>();
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final on = cloud?.signedIn ?? false;

    final lines = on
        ? [
            (Icons.cloud_done_outlined, 'Your categories and notes are saved online, so they are not lost if this phone is lost, broken or replaced.'),
            (Icons.devices_outlined, 'Sign in with the same Google account on another phone or the web and the same categories and notes appear.'),
            (Icons.wifi_off_rounded, 'Keeps working offline. Changes are saved here first and go online when there is internet.'),
          ]
        : [
            (Icons.cloud_upload_outlined, 'Sign in with Google to save your categories and notes online, so they are not lost if this phone is lost, broken or replaced.'),
            (Icons.devices_outlined, 'Then sign in on another phone or the web and the same categories and notes appear.'),
            (Icons.wifi_off_rounded, 'Keeps working offline. Changes are saved here first and go online when there is internet.'),
          ];

    return SectionCard(
      title: 'Cloud sync',
      trailing: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: on ? scheme.primary.withValues(alpha: 0.12) : scheme.onSurface.withValues(alpha: 0.07),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Text(
          on ? 'On' : 'Off',
          style: t.labelSmall?.copyWith(color: on ? scheme.primary : scheme.onSurface.withValues(alpha: 0.7)),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final line in lines)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(line.$1, size: 20, color: scheme.primary),
                  const SizedBox(width: 12),
                  Expanded(child: Text(line.$2, style: t.bodyMedium)),
                ],
              ),
            ),
          if (cloud != null && on) ...[
            const SizedBox(height: 4),
            Text('Signed in as ${cloud.email ?? cloud.name}. ${_status(cloud)}', style: t.bodySmall),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: cloud.status == SyncState.syncing ? null : cloud.sync,
              icon: const Icon(Icons.sync_rounded),
              label: const Text('Sync now'),
            ),
          ] else if (cloud != null) ...[
            const SizedBox(height: 6),
            GoogleButton(onPressed: () => signInWithGoogle(context, cloud)),
          ],
        ],
      ),
    );
  }

  static String _status(CloudSync c) => switch (c.status) {
    SyncState.syncing => 'Syncing now.',
    SyncState.offline => c.pending > 0
        ? 'Offline: ${c.pending} ${c.pending == 1 ? 'change waits' : 'changes wait'} on this device.'
        : 'Offline right now.',
    SyncState.failed => 'Sync paused; it tries again on the next change.',
    _ => c.pending > 0
        ? '${c.pending} ${c.pending == 1 ? 'change' : 'changes'} to upload.'
        : 'Everything is saved online.',
  };
}
