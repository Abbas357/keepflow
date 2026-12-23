import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/category_icons.dart';
import '../../core/routing/app_router.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../data/models/models.dart';
import '../../data/repositories/file_repository.dart';
import '../../services/files.dart';
import '../../state/app_controller.dart';
import '../notes/file_actions.dart';
import '../widgets/common.dart';

/// How much room pictures, videos and files take, by top category, and the biggest of them.
class RoomPage extends StatefulWidget {
  const RoomPage({super.key});

  @override
  State<RoomPage> createState() => _RoomPageState();
}

class _RoomPageState extends State<RoomPage> {
  static const _listed = 20;

  (List<AccountRoom>, List<RoomFile>)? _room;
  bool _failed = false;
  Object? _readFor;

  void _read(Files files, int revision) {
    if (_readFor == revision) return;
    _readFor = revision;
    files.room().then(
      (r) {
        if (mounted) setState(() => _room = r);
      },
      onError: (Object _) {
        if (mounted) setState(() => _failed = true);
      },
    );
  }

  Future<void> _letGo(Files files, NoteFile f) async {
    await files.letGo(f);
    if (!mounted) return;
    setState(() => _readFor = null);
    toast(context, 'Removed from this device. It is fetched again when you open it.');
  }

  Future<void> _keep(Files files, NoteFile f) async {
    if (await keepHere(context, files, f) && mounted) setState(() => _readFor = null);
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppController>();
    final files = context.watch<Files?>();
    final t = Theme.of(context).textTheme;
    final muted = context.tone.muted;
    if (files != null) _read(files, app.revision);
    final room = _room;
    final signedIn = app.settings.cloudUserId != null;

    final List<Widget> children;
    if (files == null || _failed) {
      children = [
        const EmptyState(
          icon: Icons.sd_storage_outlined,
          title: 'Files could not be read',
          message: 'Try again in a moment.',
        ),
      ];
    } else if (room == null) {
      children = [const SizedBox(height: 120)];
    } else if (room.$2.isEmpty) {
      children = [
        const EmptyState(
          icon: Icons.attach_file_rounded,
          title: 'No pictures, videos or files yet',
          message: 'Those you add to notes are listed here with the room they take.',
        ),
      ];
    } else {
      final accounts = [
        for (final a in app.accounts)
          for (final r in room.$1)
            if (r.accountId == a.id) (a, r),
      ]..sort((x, y) => y.$2.here.compareTo(x.$2.here));
      final known = {for (final a in app.accounts) a.id};
      final biggest = room.$2.where((f) => known.contains(f.file.accountId)).take(_listed);
      children = [
        SectionCard(
          title: 'By category',
          child: Column(
            children: [
              for (final (a, r) in accounts)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Row(
                    children: [
                      Icon(categoryIcon(a.icon), size: 20, color: context.tone.swatch(a.color).ink),
                      const SizedBox(width: 12),
                      Expanded(child: Text(a.name, maxLines: 1, overflow: TextOverflow.ellipsis)),
                      const SizedBox(width: 8),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text('${Fmt.size(r.here)} here', style: t.labelLarge),
                          if (signedIn)
                            Text('${Fmt.size(r.cloud)} in the cloud', style: t.labelMedium?.copyWith(color: muted)),
                        ],
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        SectionCard(
          title: 'Biggest files',
          child: Column(
            children: [
              for (final (:file, :noteTitle, :private) in biggest)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(private ? Icons.lock_outline_rounded : fileIcon(file)),
                  title: Text(private ? 'A file in a private note' : nameOf(file), maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text(
                    [
                      Fmt.size(file.bytes),
                      if (noteTitle.isNotEmpty) noteTitle,
                      if (!files.isHere(file.id)) 'Not on this device',
                      if (files.isWaiting(file.id)) 'Waiting to upload',
                    ].join('  ·  '),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: files.canLetGo(file)
                      ? IconButton(
                          tooltip: 'Remove from this device',
                          onPressed: () => _letGo(files, file),
                          icon: const Icon(Icons.cloud_outlined),
                        )
                      : !files.isHere(file.id) && file.inCloud
                      ? IconButton(
                          tooltip: 'Keep on this device',
                          onPressed: () => _keep(files, file),
                          icon: const Icon(Icons.download_for_offline_outlined),
                        )
                      : null,
                  onTap: () => context.go(Routes.place(Place.top(file.accountId), note: file.noteId)),
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Text(
          signedIn
              ? 'Removing a file from this device frees its room here. It stays in the note and in the cloud, and is '
                    'fetched again when you open it. A file not in the cloud yet cannot be removed.'
              : 'Files are only on this device until you sign in. To free room, remove them from their notes.',
          style: t.bodySmall,
        ),
      ];
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Room for files')),
      body: PageBody(maxWidth: 680, children: children),
    );
  }
}
