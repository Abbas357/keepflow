import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/category_icons.dart';
import '../../core/routing/app_router.dart';
import '../../core/theme/app_theme.dart';
import '../../data/models/models.dart';
import '../../services/files.dart';
import '../../services/importer.dart';
import '../../services/picked_files.dart';
import '../../state/app_controller.dart';
import '../../state/transfer/keepflow_file.dart';
import '../../state/transfer/takeout.dart';
import '../../state/transfer/zip.dart';
import '../help/keep_steps.dart';
import '../lock/lock_actions.dart';
import '../notes/note_actions.dart';
import '../widgets/common.dart';
import 'transfer_parts.dart';

/// Brings notes in: picks the files, says what is in them, and then writes them.
class ImportCard extends StatefulWidget {
  /// For the pictures of the screens, which cannot pick a file.
  @visibleForTesting
  final PickedFiles? start;

  const ImportCard({super.key, this.start});

  @override
  State<ImportCard> createState() => _ImportCardState();
}

class _ImportCardState extends State<ImportCard> {
  late final AppController _app = context.read<AppController>();
  late final Files _files = context.read<Files>();
  late final _importer = Importer(_app, _files);

  PickedFiles? _picked;
  Found? _found;
  ImportPlan? _plan;
  String? _problem;
  bool _reading = false;
  double? _part;

  Place? _into;
  bool _subs = true;
  bool _trash = false;
  bool _again = false;
  int _asked = 0;

  @override
  void initState() {
    super.initState();
    if (widget.start case final p?) WidgetsBinding.instance.addPostFrameCallback((_) => _look(p));
  }

  Future<void> _pick() async {
    final got = await _app.lock.errand(() => FilePicker.pickFiles());
    if (got.isEmpty || !mounted) return;
    setState(() {
      _reading = true;
      _problem = null;
    });
    await _guard(() async => _look(await PickedFiles.open([for (final f in got) f.xFile])));
  }

  Future<void> _look(PickedFiles picked) async {
    setState(() {
      _reading = true;
      _part = null;
    });
    await _guard(() async {
      final found = await picked.look(
        onProgress: (p) {
          if (mounted) setState(() => _part = p);
        },
      );
      _picked = picked;
      _found = found;
      _again = false;
      _into ??= _app.writablePlaces().firstOrNull;
      await _work();
    });
  }

  Future<void> _guard(Future<void> Function() work) async {
    try {
      await work();
    } on ZipProblem catch (p) {
      _clear();
      _problem = p.message;
    } on Object catch (e) {
      debugPrint('KeepFlow: a file was not read (${e.runtimeType})');
      _clear();
      _problem = 'This file could not be read.';
    } finally {
      _reading = false;
      if (mounted) setState(() {});
    }
  }

  void _clear() {
    _picked = null;
    _found = null;
    _plan = null;
  }

  /// What would come in, as the choices are now.
  Future<void> _work() async {
    final found = _found;
    if (found == null) return;
    final what = switch (found) {
      FoundTakeout(:final notes) => takeoutIn(notes, subs: _subs, trash: _trash),
      FoundTexts(:final notes) => notes,
      FoundExport(:final notes) => notes,
    };
    final into = _into;
    final asked = ++_asked;
    if (what.tops.isEmpty && into == null) {
      _clear();
      _problem = 'There is no category you may write in. Make one first.';
      return;
    }
    final plan = await _importer.plan(what, into: into, again: _again);
    // The choices were changed again meanwhile, or the file was let go.
    if (!mounted || asked != _asked || found != _found) return;
    setState(() => _plan = plan);
  }

  Future<void> _change(VoidCallback set) async {
    setState(set);
    await _guard(_work);
  }

  Future<void> _start() async {
    final plan = _plan;
    final picked = _picked;
    if (plan == null || picked == null || _app.transfer.running) return;
    // Nobody hides notes behind a check they cannot pass.
    if (plan.private > 0 && !await openPrivate(context, reason: 'Some of these notes are private')) return;
    if (!mounted) return;
    final folder = _found is FoundExport ? (_found! as FoundExport).folder : '';
    setState(_clear);
    await _app.transfer.start(
      'Import',
      plan.count,
      (step, stopped) =>
          _importer.run(plan, read: (at) => picked.read('$folder$at'), onProgress: step, stopped: stopped),
    );
  }

  @override
  Widget build(BuildContext context) {
    final job = _app.transfer;
    return SectionCard(
      title: 'Import',
      child: ListenableBuilder(
        listenable: job,
        builder: (context, _) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (job.running && job.label == 'Import')
              JobProgress(job)
            else if (job.result case final ImportResult r)
              ..._ended(r)
            else if (_reading && _plan == null)
              ..._readingNow()
            else if (_plan case final plan?)
              ..._preview(plan, busy: job.running)
            else
              ..._offer(busy: job.running),
          ],
        ),
      ),
    );
  }

  List<Widget> _offer({required bool busy}) {
    final t = Theme.of(context).textTheme;
    return [
      Text(
        'Notes from Google Keep, from a KeepFlow export, or from Markdown and text files. You see what is in the file '
        'before anything is added.',
        style: t.bodyMedium,
      ),
      const SizedBox(height: 8),
      Text('The file is read on this device. It is not uploaded.', style: t.bodySmall),
      const SizedBox(height: 14),
      if (_problem != null) ...[
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Icon(Icons.error_outline_rounded, size: 20, color: AppTheme.errorColor),
            const SizedBox(width: 10),
            Expanded(child: Text(_problem!, style: t.bodyMedium)),
          ],
        ),
        const SizedBox(height: 14),
      ],
      FilledButton.icon(
        onPressed: busy ? null : _pick,
        icon: const Icon(Icons.upload_file_rounded),
        label: const Text('Choose files'),
      ),
      const SizedBox(height: 6),
      Theme(
        // Without the lines an open one draws above and under itself.
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          tilePadding: EdgeInsets.zero,
          childrenPadding: const EdgeInsets.only(bottom: 8),
          title: Text('How to get your notes out of Google Keep', style: t.titleSmall),
          children: [
            for (final (i, step) in keepSteps.indexed)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(width: 24, child: Text('${i + 1}.', style: t.bodyMedium)),
                    Expanded(child: Text(step, style: t.bodyMedium)),
                  ],
                ),
              ),
          ],
        ),
      ),
    ];
  }

  List<Widget> _readingNow() => [
    LinearProgressIndicator(value: _part),
    const SizedBox(height: 10),
    Text('Reading the file', style: Theme.of(context).textTheme.bodyMedium),
  ];

  List<Widget> _preview(ImportPlan plan, {required bool busy}) {
    final t = Theme.of(context).textTheme;
    final found = _found!;
    final names = plan.categoryNames;
    final made = plan.newTops + plan.newCategories;
    final attached = [
      if (plan.pictures > 0) plural(plan.pictures, 'picture'),
      if (plan.files > 0) plural(plan.files, 'file'),
    ].join(' and ');
    final marked = [
      if (plan.archived > 0) '${plan.archived} archived',
      if (plan.trashed > 0) '${plan.trashed} in the trash',
      if (plan.private > 0) '${plan.private} private',
    ].join(', ');
    final (missing, tooBig) = found is FoundTakeout ? (found.notes.missing, found.notes.tooBig) : (0, 0);
    final several = plan.incoming.severalLabels;
    return [
      Text(switch (found) {
        FoundTakeout() => 'From Google Keep',
        FoundTexts() => 'From Markdown and text files',
        FoundExport() => 'From a KeepFlow export',
      }, style: t.titleSmall),
      const SizedBox(height: 8),
      if (found is! FoundExport) _place(),
      if (found is FoundTakeout) ...[
        _switch(
          'Make sub-categories of the labels',
          'Without them every note goes into the one category, with its labels on its last line.',
          _subs,
          (v) => _change(() => _subs = v),
        ),
        _switch(
          'Also bring the trash',
          'Those notes go into the trash here.',
          _trash,
          (v) => _change(() => _trash = v),
        ),
      ],
      const SizedBox(height: 6),
      FactRow(
        Icons.sticky_note_2_outlined,
        plan.count == 0
            ? 'No new notes'
            : '${plural(plan.count, 'note')}${plan.lists > 0 ? ', ${plan.lists} of them with a list' : ''}',
      ),
      if (made > 0)
        FactRow(
          Icons.create_new_folder_outlined,
          '${plural(made, 'new category', 'new categories')}: '
          '${names.take(6).join(', ')}${names.length > 6 ? ' and ${names.length - 6} more' : ''}',
        ),
      if (attached.isNotEmpty) FactRow(Icons.attach_file_rounded, attached),
      if (marked.isNotEmpty) FactRow(Icons.inventory_2_outlined, 'Of these, $marked'),
      if (several > 0 && plan.count > 0)
        FactRow(
          Icons.label_outline_rounded,
          '${plural(several, 'note has', 'notes have')} several labels'
          '${!_subs ? '' : ': ${several == 1 ? 'it' : 'each'} goes into the first by name, and its last line names the others'}',
        ),
      if (plan.sharedNames.isNotEmpty)
        FactRow(
          Icons.group_outlined,
          '"${plan.sharedNames.join('", "')}" ${plan.sharedNames.length == 1 ? 'is' : 'are'} shared: '
          'the others there will see these notes too',
        ),
      if (plan.here > 0)
        FactRow(
          Icons.check_circle_outline_rounded,
          '${plural(plan.here, 'note is', 'notes are')} here already, perhaps in the Archive or the Trash, and '
          '${plan.here == 1 ? 'is' : 'are'} not added again',
          quiet: true,
        ),
      for (final MapEntry(key: why, value: n) in plan.incoming.skipped.entries)
        FactRow(
          Icons.remove_circle_outline_rounded,
          why == KeepFlowFile.lostFiles ? '$n $why' : 'Left out: ${plural(n, 'note')} $why',
          quiet: true,
        ),
      if (missing > 0)
        FactRow(
          Icons.image_not_supported_outlined,
          '${plural(missing, 'picture or file is', 'pictures and files are')} not in this file. If Google made '
          'several, choose all of them together.',
          quiet: true,
        ),
      if (tooBig > 0)
        FactRow(Icons.image_not_supported_outlined, '${plural(tooBig, 'file')} over 50 MB left out', quiet: true),
      if (plan.gone > 0 || _again)
        _switch(
          'Bring back what was deleted here',
          _again
              ? 'Notes of this file that were deleted for good here come in again.'
              : '${plural(plan.gone, 'note')} of this file ${plan.gone == 1 ? 'was' : 'were'} deleted for good here.',
          _again,
          (v) => _change(() => _again = v),
        ),
      const SizedBox(height: 14),
      FilledButton.icon(
        onPressed: busy || _reading || plan.isEmpty ? null : _start,
        icon: const Icon(Icons.download_done_rounded),
        label: Text(
          plan.count == 0 ? (plan.isEmpty ? 'Nothing to import' : 'Import') : 'Import ${plural(plan.count, 'note')}',
        ),
      ),
      const SizedBox(height: 6),
      TextButton(onPressed: () => setState(_clear), child: const Text('Cancel')),
    ];
  }

  Widget _place() {
    final into = _into!;
    final path = _app.tree.path(into);
    final last = path.lastOrNull;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(categoryIcon(last?.icon), color: context.tone.swatch(last?.color).ink),
      title: const Text('Into'),
      subtitle: Text(path.map((c) => c.name).join(' > ')),
      trailing: TextButton(
        onPressed: () async {
          final to = await pickPlace(context, title: 'Import into', places: _app.writablePlaces(), current: into);
          if (to != null && mounted) await _change(() => _into = to);
        },
        child: const Text('Change'),
      ),
    );
  }

  Widget _switch(String title, String says, bool on, ValueChanged<bool> set) => SwitchListTile(
    contentPadding: EdgeInsets.zero,
    title: Text(title),
    subtitle: Text(says),
    value: on,
    onChanged: set,
  );

  List<Widget> _ended(ImportResult r) {
    final into = _into;
    return [
      FactRow(
        Icons.check_circle_outline_rounded,
        '${plural(r.notes, 'note')} came in${r.categories > 0 ? ', with ${plural(r.categories, 'new category', 'new categories')}' : ''}',
      ),
      if (r.lostFiles > 0)
        FactRow(
          Icons.image_not_supported_outlined,
          '${plural(r.lostFiles, 'picture or file', 'pictures and files')} could not be read',
          quiet: true,
        ),
      if (r.stoppedBy != null)
        FactRow(
          Icons.info_outline_rounded,
          '${r.stoppedBy} What came in stays. Choose the same file again to go on from there.',
        ),
      const SizedBox(height: 14),
      FilledButton(
        onPressed: () {
          _app.transfer.close();
          context.go(into != null && _app.tree.contains(into) ? Routes.place(into) : Routes.home);
        },
        child: const Text('Open my notes'),
      ),
      const SizedBox(height: 6),
      TextButton(onPressed: _app.transfer.close, child: const Text('Done')),
    ];
  }
}
