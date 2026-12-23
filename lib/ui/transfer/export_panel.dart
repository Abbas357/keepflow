import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:printing/printing.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart' show ShareParams, SharePlus;

import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/responsive.dart';
import '../../data/models/models.dart';
import '../../services/exporter.dart';
import '../../services/files.dart';
import '../../services/made_file.dart';
import '../../services/note_pdf.dart';
import '../../state/app_controller.dart';
import '../../state/note_writers.dart';
import '../lock/lock_actions.dart';
import '../notes/file_actions.dart' show canSendFiles;
import '../notes/note_actions.dart';
import '../widgets/common.dart';
import 'transfer_parts.dart';

const _busy = 'Wait until the import or the export that is running has ended';

/// What an export of [place], of the notes [ids], or of everything would hold, then its progress, then the file.
class ExportPanel extends StatefulWidget {
  final Place? place;
  final List<String>? ids;

  /// What the file is called after.
  final String name;

  /// In a window of its own, not on the page.
  final bool window;

  const ExportPanel({super.key, this.place, this.ids, required this.name, this.window = false});

  @override
  State<ExportPanel> createState() => _ExportPanelState();
}

class _ExportPanelState extends State<ExportPanel> {
  late final AppController _app = context.read<AppController>();
  late final _exporter = Exporter(_app, context.read<Files>());
  ExportPlan? _plan;
  bool _failed = false;
  int _asked = 0;
  late bool _running = _app.transfer.running;

  @override
  void initState() {
    super.initState();
    _work();
    _app.transfer.addListener(_jobMoved);
  }

  @override
  void dispose() {
    _app.transfer.removeListener(_jobMoved);
    super.dispose();
  }

  /// An import that ended may have brought more to export.
  void _jobMoved() {
    final ran = _running;
    _running = _app.transfer.running;
    if (ran && !_running) _work();
  }

  @override
  void didUpdateWidget(ExportPanel old) {
    super.didUpdateWidget(old);
    if (old.place != widget.place || !listEquals(old.ids, widget.ids)) _work();
  }

  Future<void> _work() async {
    final asked = ++_asked;
    _plan = null;
    _failed = false;
    try {
      final plan = await _exporter.plan(place: widget.place, ids: widget.ids);
      if (mounted && asked == _asked) setState(() => _plan = plan);
    } on Object catch (e) {
      debugPrint('KeepFlow: an export was not worked out (${e.runtimeType})');
      if (mounted && asked == _asked) setState(() => _failed = true);
    }
  }

  Future<void> _start() async {
    final job = _app.transfer;
    if (job.running) return;
    // As it is now: notes may have changed since the page was opened.
    await _work();
    final plan = _plan;
    if (plan == null || plan.isEmpty || !mounted) return;
    if (plan.private > 0 && !await openPrivate(context, reason: 'The export holds private notes too')) return;
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      await job.start(
        'Export',
        plan.ids.length,
        (step, stopped) => _exporter.zip(plan, name: widget.name, onProgress: step, stopped: stopped),
      );
      if (job.result is ExportStopped) job.close();
    } on FileProblem catch (p) {
      job.close();
      messenger.showSnackBar(SnackBar(content: Text(p.message)));
    } on Object catch (e) {
      debugPrint('KeepFlow: an export was not made (${e.runtimeType})');
      job.close();
      messenger.showSnackBar(const SnackBar(content: Text('The zip could not be made. Is there room for it?')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final job = _app.transfer;
    return ListenableBuilder(
      listenable: job,
      builder: (context, _) {
        if (job.running && job.label == 'Export') return JobProgress(job);
        if (job.result case final ExportResult r) {
          return MadePanel(r, onDone: widget.window ? _closing(context) : () => _done(_app));
        }
        final plan = _plan;
        if (_failed) return const Text('Your notes could not be read. Try again in a moment.');
        if (plan == null) return const Padding(padding: EdgeInsets.all(16), child: LinearProgressIndicator());
        if (plan.isEmpty) return const Text('There are no notes to export here yet.');
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            FactRow(
              Icons.sticky_note_2_outlined,
              '${plural(plan.ids.length, 'note')} in '
              '${plural(plan.tops.length + plan.categories.length, 'category', 'categories')}, archived ones too',
            ),
            if (plan.files > 0)
              FactRow(Icons.attach_file_rounded, plural(plan.files, 'picture or file', 'pictures and files')),
            FactRow(Icons.folder_zip_outlined, 'The zip will be about ${Fmt.size(plan.bytes)}'),
            if (plan.away > 0)
              FactRow(
                Icons.cloud_download_outlined,
                '${plural(plan.away, 'file is', 'files are')} only in the cloud, ${Fmt.size(plan.awayBytes)}: '
                '${plan.away == 1 ? 'it is' : 'they are'} fetched on the way',
              ),
            if (plan.missing > 0)
              FactRow(
                Icons.image_not_supported_outlined,
                '${plural(plan.missing, 'file is', 'files are')} only on the device '
                '${plan.missing == 1 ? 'it was' : 'they were'} added on and cannot be in it yet',
              ),
            if (plan.private > 0)
              FactRow(
                Icons.lock_open_rounded,
                '${plural(plan.private, 'private note is', 'private notes are')} in it as plain words. Whoever has '
                'the file can read ${plan.private == 1 ? 'it' : 'them'}.',
              ),
            const FactRow(Icons.remove_circle_outline_rounded, 'The trash and the history are not in it', quiet: true),
            const SizedBox(height: 14),
            FilledButton.icon(
              onPressed: job.running || plan.isEmpty ? null : _start,
              icon: const Icon(Icons.archive_outlined),
              label: const Text('Make the zip'),
            ),
          ],
        );
      },
    );
  }
}

/// A finished file: to be saved, or sent to another app.
class MadePanel extends StatefulWidget {
  final ExportResult made;

  /// Null in a window that has a button of its own to close it.
  final VoidCallback? onDone;

  const MadePanel(this.made, {super.key, this.onDone});

  @override
  State<MadePanel> createState() => _MadePanelState();
}

class _MadePanelState extends State<MadePanel> {
  bool _working = false;
  bool _saved = false;

  Future<void> _do(String failed, Future<void> Function() work) async {
    setState(() => _working = true);
    try {
      await context.read<AppController>().lock.errand(work);
    } on Object catch (e) {
      debugPrint('KeepFlow: an export was not saved or sent (${e.runtimeType})');
      if (mounted) toast(context, failed);
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _save() => _do('It could not be saved. Is there room for it?', () async {
    if (!await widget.made.file.save()) return;
    widget.made.file.taken = true;
    if (mounted) setState(() => _saved = true);
  });

  Future<void> _send(BuildContext button) {
    final box = button.findRenderObject();
    final from = box is RenderBox && box.hasSize ? box.localToGlobal(Offset.zero) & box.size : null;
    final file = widget.made.file;
    return _do('It could not be sent.', () async {
      await SharePlus.instance.share(
        ShareParams(files: [await file.toSend()], fileNameOverrides: [file.name], sharePositionOrigin: from),
      );
      file.taken = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    final made = widget.made;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FactRow(Icons.check_circle_outline_rounded, '${made.file.name}, ${Fmt.size(made.file.length)}'),
        if (made.missing > 0)
          FactRow(
            Icons.image_not_supported_outlined,
            '${plural(made.missing, 'file')} could not be fetched and ${made.missing == 1 ? 'is' : 'are'} not in it',
          ),
        if (_saved) FactRow(Icons.save_alt_rounded, kIsWeb ? 'Your browser is saving it' : 'Saved', quiet: true),
        if (!made.file.canSave)
          const FactRow(
            Icons.info_outline_rounded,
            'It is too big to save from here. Send it to your files app or your drive.',
            quiet: true,
          ),
        const SizedBox(height: 14),
        if (made.file.canSave)
          FilledButton.icon(
            onPressed: _working ? null : _save,
            icon: const Icon(Icons.save_alt_rounded),
            label: const Text('Save'),
          ),
        if (canSendFiles) ...[
          const SizedBox(height: 10),
          Builder(
            builder: (button) => OutlinedButton.icon(
              onPressed: _working ? null : () => _send(button),
              icon: const Icon(Icons.send_outlined),
              label: const Text('Send'),
            ),
          ),
        ],
        if (widget.onDone != null) ...[
          const SizedBox(height: 6),
          TextButton(onPressed: _working ? null : widget.onDone, child: const Text('Done')),
        ],
      ],
    );
  }
}

/// The window of an export. Closed before its file was saved or sent, the strip under the pages still leads to it.
Future<void> _show(BuildContext context, String title, Widget body) async {
  final app = context.read<AppController>();
  app.transfer.watched = true;
  try {
    await _open(context, title, body);
  } finally {
    app.transfer.watched = false;
  }
  if (app.transfer.result case final ExportResult r when r.file.taken) _done(app);
}

Future<void> _open(BuildContext context, String title, Widget body) {
  if (context.isPhone) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(title, style: Theme.of(ctx).textTheme.titleLarge),
              const SizedBox(height: 12),
              body,
            ],
          ),
        ),
      ),
    );
  }
  return showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: SizedBox(width: 420, child: SingleChildScrollView(child: body)),
      actions: [TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Close'))],
    ),
  );
}

/// The file made for it goes too: it holds notes.
void _done(AppController app) {
  app.transfer.close();
  unawaited(MadeFile.clear());
}

/// What Done does in a window: on a wide screen it has Close already.
VoidCallback? _closing(BuildContext context) {
  if (!context.isPhone) return null;
  return () {
    final app = context.read<AppController>();
    Navigator.of(context).pop();
    _done(app);
  };
}

/// One export at a time; the last one, looked at or not, gives way to a new one.
Future<bool> _free(BuildContext context) async {
  final job = context.read<AppController>().transfer;
  if (job.running) {
    toast(context, _busy);
    return false;
  }
  _done(context.read<AppController>());
  return true;
}

/// A category with everything under it, or the notes chosen, as one zip.
Future<void> exportMany(BuildContext context, {Place? place, List<String>? ids, required String name}) async {
  if (!await _free(context) || !context.mounted) return;
  final title = ids != null ? 'Export ${plural(ids.length, 'note')}' : 'Export "$name"';
  await _show(context, title, ExportPanel(place: place, ids: ids, name: name, window: true));
}

enum _As { markdown, text, pdf, print }

/// One note as a file of the kind chosen, or on paper.
Future<void> exportNote(BuildContext context, Note n) async {
  if (!await mayRead(context, n) || !context.mounted || !await _free(context) || !context.mounted) return;
  final app = context.read<AppController>();
  final files = context.read<Files>();
  await _show(context, 'Export this note', _NoteExport(app: app, files: files, id: n.id));
}

class _NoteExport extends StatefulWidget {
  final AppController app;
  final Files files;
  final String id;

  const _NoteExport({required this.app, required this.files, required this.id});

  @override
  State<_NoteExport> createState() => _NoteExportState();
}

class _NoteExportState extends State<_NoteExport> {
  String? _failed;

  Future<void> _make(_As how) async {
    final app = widget.app;
    final job = app.transfer;
    if (job.running) return;
    setState(() => _failed = null);
    try {
      await app.writeOpenNotes();
      final n = await app.notes.note(widget.id);
      if (n == null || n.deletedAt != null) return;
      final blocks = await app.notes.blocks(n.id);
      final its = await app.notes.files.ofNote(n.id);
      if (how == _As.print) {
        await app.lock.errand(
          () => Printing.layoutPdf(
            name: n.title.trim().isEmpty ? 'Note' : n.title.trim(),
            onLayout: (format) => notePdf(n, blocks, its, widget.files, format: format),
          ),
        );
        return;
      }
      final attached = blocks.any((b) => BlockKind.attached(b.kind) && its.containsKey(b.id));
      await job.start('Export', 1, (step, stopped) async {
        switch (how) {
          case _As.markdown when attached:
            final exporter = Exporter(app, widget.files);
            final plan = await exporter.plan(ids: [n.id]);
            // One in the trash is not in a zip: its words are still there to take along.
            if (plan.ids.isNotEmpty) {
              return exporter.zip(
                plan,
                name: n.title.trim().isEmpty ? 'Note' : n.title,
                onProgress: step,
                stopped: stopped,
              );
            }
            return Exporter.single(n, blocks, 'md', 'text/markdown', utf8.encode(noteToMarkdown(n.title, blocks, its)));
          case _As.markdown:
            final text = noteFacts(n) + noteToMarkdown(n.title, blocks, its, const {});
            return Exporter.single(n, blocks, 'md', 'text/markdown', utf8.encode(text));
          case _As.text:
            return Exporter.single(n, blocks, 'txt', 'text/plain', utf8.encode(noteToPlainText(n.title, blocks, its)));
          case _As.pdf || _As.print:
            return Exporter.single(n, blocks, 'pdf', 'application/pdf', await notePdf(n, blocks, its, widget.files));
        }
      });
    } on Object catch (e) {
      debugPrint('KeepFlow: a note was not exported (${e.runtimeType})');
      if (job.result == null) job.close();
      if (mounted) {
        setState(() => _failed = how == _As.print ? 'It could not be printed.' : 'The file could not be made.');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final job = widget.app.transfer;
    return ListenableBuilder(
      listenable: job,
      builder: (context, _) {
        if (job.running) return const Padding(padding: EdgeInsets.all(24), child: LinearProgressIndicator());
        if (job.result case final ExportResult r) {
          return MadePanel(r, onDone: _closing(context));
        }
        final muted = context.tone.muted;
        ListTile way(_As how, IconData icon, String name, String says) => ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Icon(icon, color: muted),
          title: Text(name),
          subtitle: Text(says),
          onTap: () => _make(how),
        );
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_failed != null) FactRow(Icons.error_outline_rounded, _failed!),
            way(
              _As.markdown,
              Icons.code_rounded,
              'Markdown',
              'Keeps the formatting. With pictures or files it is a zip.',
            ),
            way(_As.text, Icons.short_text_rounded, 'Plain text', 'The words alone, for any program.'),
            way(_As.pdf, Icons.picture_as_pdf_outlined, 'PDF', 'As it looks, with its ticks and pictures.'),
            way(_As.print, Icons.print_outlined, 'Print', 'The same pages, on paper.'),
          ],
        );
      },
    );
  }
}
