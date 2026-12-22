import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/routing/app_router.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../data/models/models.dart';
import '../../data/repositories/activity_repository.dart';
import '../../state/app_controller.dart';
import '../widgets/common.dart';

/// Who did what in a shared category: notes and sub-categories made, changed, moved, archived, deleted and
/// restored. Names and titles only, never a note's words.
class ActivityPage extends StatefulWidget {
  final String accountId;

  const ActivityPage({super.key, required this.accountId});

  @override
  State<ActivityPage> createState() => _ActivityPageState();
}

class _ActivityPageState extends State<ActivityPage> {
  late final AppController _app = context.read<AppController>();

  List<ActivityEntry>? _entries;
  Map<String, String> _names = const {};
  int _total = 0;
  int _page = 1;
  int _revision = -1;

  @override
  void initState() {
    super.initState();
    _app.addListener(_onApp);
    unawaited(_load());
  }

  @override
  void dispose() {
    _app.removeListener(_onApp);
    super.dispose();
  }

  void _onApp() {
    if (_app.revision != _revision) unawaited(_load());
  }

  Future<void> _load() async {
    final asked = _revision = _app.revision;
    final total = await _app.activityCount(widget.accountId);
    final pages = total == 0 ? 1 : (total + ActivityRepository.pageSize - 1) ~/ ActivityRepository.pageSize;
    final page = _page.clamp(1, pages);
    final entries = await _app.activity(widget.accountId, page: page);
    final names = await _app.namesIn(widget.accountId);
    if (!mounted || asked != _revision) return;
    setState(() {
      _entries = entries;
      _names = names;
      _total = total;
      _page = page;
    });
  }

  void _go(int page) {
    setState(() => _page = page);
    unawaited(_load());
  }

  /// What was done, as the words before the note's name and those after it.
  static (String, String) _did(ActivityEntry e) => switch (e.verb) {
    Verb.made => ('made', ''),
    Verb.moved => ('moved', ''),
    Verb.archived => ('archived', ''),
    Verb.unarchived => ('took', ' out of the archive'),
    Verb.deleted => ('deleted', ''),
    Verb.restored => ('restored', ''),
    Verb.purged => ('deleted', ' forever'),
    Verb.movedOut => ('moved', ' to another top category'),
    Verb.movedIn => ('brought', ' in from another top category'),
    Verb.putBack => ('put back an earlier version of', ''),
    _ => ('changed', ''),
  };

  Future<void> _open(ActivityEntry e) async {
    if (e.isNote) {
      final n = await _app.notes.note(e.noteId!);
      if (!mounted) return;
      if (n == null || n.deletedAt != null) return toast(context, 'This note is gone for good.');
      final at = n.trashedAt != null
          ? Routes.withNotes(Routes.trash, note: n.id)
          : n.archivedAt != null
          ? Routes.withNotes(Routes.archive, note: n.id)
          : Routes.place(_app.nearest(n.place), note: n.id);
      return context.go(at);
    }
    final place = Place.sub(widget.accountId, e.categoryId!);
    _app.tree.contains(place) ? context.go(Routes.place(place)) : toast(context, 'This category is in the trash, or gone.');
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final tone = context.tone;
    final scheme = Theme.of(context).colorScheme;
    context.select<AppController, int>((a) => a.revision);
    final account = _app.tree.account(widget.accountId);
    final entries = _entries;
    final pages = _total == 0 ? 1 : (_total + ActivityRepository.pageSize - 1) ~/ ActivityRepository.pageSize;

    final rows = <Widget>[];
    String? day;
    for (final e in entries ?? const <ActivityEntry>[]) {
      final d = Fmt.relativeDay(e.madeAt);
      if (d != day) {
        day = d;
        rows.add(
          Padding(
            padding: EdgeInsets.fromLTRB(4, rows.isEmpty ? 0 : 20, 4, 6),
            child: Text(d, style: t.labelLarge?.copyWith(color: tone.muted)),
          ),
        );
      }
      final who = _names[e.madeBy] ?? 'Someone';
      final kind = e.isNote ? 'note' : 'category';
      final bold = t.bodyLarge?.copyWith(fontWeight: FontWeight.w600);
      final name = e.gone ? null : (e.name.isEmpty ? (e.isNote ? 'an untitled note' : 'a category') : e.name);
      final to = e.verb == Verb.moved && e.isNote && !e.gone ? (e.to.isEmpty ? account?.name ?? '' : e.to) : '';
      rows.add(
        Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: e.gone ? null : () => unawaited(_open(e)),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  CircleAvatar(
                    radius: 16,
                    backgroundColor: scheme.primary.withValues(alpha: 0.12),
                    foregroundColor: scheme.primary,
                    child: Text(
                      who.characters.first.toUpperCase(),
                      style: t.labelLarge?.copyWith(color: scheme.primary, fontWeight: FontWeight.w700),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text.rich(
                          TextSpan(
                            style: t.bodyLarge,
                            children: [
                              TextSpan(text: who, style: bold),
                              TextSpan(text: ' ${_did(e).$1} '),
                              if (name == null)
                                TextSpan(text: 'a $kind that is gone', style: TextStyle(color: tone.muted))
                              else ...[
                                if (e.name.isNotEmpty) TextSpan(text: 'the $kind '),
                                TextSpan(text: name, style: e.name.isEmpty ? null : bold),
                              ],
                              TextSpan(text: _did(e).$2),
                              if (to.isNotEmpty) ...[const TextSpan(text: ' to '), TextSpan(text: to, style: bold)],
                            ],
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(Fmt.time(e.madeAt), style: t.bodySmall?.copyWith(color: tone.muted)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Activity'),
            if (account != null)
              Text(account.name, style: t.bodySmall?.copyWith(color: tone.muted), overflow: TextOverflow.ellipsis),
          ],
        ),
      ),
      body: entries == null
          ? const Center(child: CircularProgressIndicator())
          : entries.isEmpty
          ? const EmptyState(
              icon: Icons.timeline_rounded,
              title: 'Nothing yet',
              message:
                  'What people do in this category shows here: notes and categories made, changed, moved, '
                  'archived, deleted and restored. Never what a note says.',
            )
          : PageBody(
              maxWidth: 720,
              children: [
                ...rows,
                if (pages > 1)
                  Padding(
                    padding: const EdgeInsets.only(top: 20),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        IconButton(
                          tooltip: 'Later',
                          onPressed: _page > 1 ? () => _go(_page - 1) : null,
                          icon: const Icon(Icons.chevron_left_rounded),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          child: Text(
                            '${(_page - 1) * ActivityRepository.pageSize + 1} to '
                            '${(_page - 1) * ActivityRepository.pageSize + entries.length} of $_total',
                            style: t.bodyMedium?.copyWith(color: tone.muted),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Earlier',
                          onPressed: _page < pages ? () => _go(_page + 1) : null,
                          icon: const Icon(Icons.chevron_right_rounded),
                        ),
                      ],
                    ),
                  ),
                const SizedBox(height: 16),
                Text(
                  'Kept for a year. Only names and titles are kept here, never what a note says.',
                  style: t.bodySmall?.copyWith(color: tone.muted),
                ),
              ],
            ),
    );
  }
}
