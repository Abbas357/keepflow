import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../data/models/models.dart';
import '../../services/files.dart';
import 'file_actions.dart';

/// A picture, a video or a file in a note, with its caption under it.
class FileBlock extends StatefulWidget {
  /// Null while its row has not come from the cloud yet.
  final NoteFile? file;
  final String kind;

  /// Null in a part of the app that has no files, as a test.
  final Files? files;

  /// Its caption, a field of the note.
  final Widget caption;
  final String id;
  final bool readOnly;
  final bool touch;
  final FocusNode focus;
  final Color ink;
  final Color muted;

  /// Opens it in the viewer: pictures and videos.
  final VoidCallback onView;
  final VoidCallback onRemove;
  final ValueChanged<Offset> onDragUpdate;
  final VoidCallback onDragEnd;

  const FileBlock({
    super.key,
    required this.file,
    required this.kind,
    required this.files,
    required this.caption,
    required this.id,
    required this.readOnly,
    required this.touch,
    required this.focus,
    required this.ink,
    required this.muted,
    required this.onView,
    required this.onRemove,
    required this.onDragUpdate,
    required this.onDragEnd,
  });

  /// As wide as a picture gets where there is more room than that.
  static const maxWidth = 560.0;

  @override
  State<FileBlock> createState() => _FileBlockState();
}

class _FileBlockState extends State<FileBlock> {
  bool _hovering = false;
  bool _dragging = false;

  void _ended() {
    if (mounted) setState(() => _dragging = false);
    widget.onDragEnd();
  }

  @override
  Widget build(BuildContext context) => MouseRegion(
    onEnter: (_) => setState(() => _hovering = true),
    onExit: (_) => setState(() => _hovering = false),
    child: Opacity(
      opacity: _dragging ? 0.4 : 1,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: FileBlock.maxWidth),
            child: ListenableBuilder(
              listenable: Listenable.merge([widget.files, widget.focus]),
              builder: (context, caption) => Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  widget.kind == BlockKind.image ? _picture(context) : _row(context),
                  ?_progress(context),
                  caption!,
                ],
              ),
              child: widget.caption,
            ),
          ),
        ),
      ),
    ),
  );

  bool get _near => widget.touch || _hovering || widget.focus.hasFocus;
  bool get _here => widget.file != null && (widget.files?.isHere(widget.file!.id) ?? false);

  Widget _picture(BuildContext context) {
    final f = widget.file;
    final files = widget.files;
    final view = f != null && files != null && _here
        ? Semantics(
            button: true,
            image: true,
            label: 'Picture, open',
            child: InkWell(
              onTap: widget.onView,
              child: Image(
                image: StoredPicture(files, f.id),
                fit: BoxFit.cover,
                gaplessPlayback: true,
                excludeFromSemantics: true,
                errorBuilder: (context, _, _) => _away(context),
              ),
            ),
          )
        : _away(context);
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: AspectRatio(
        aspectRatio: (f?.shape ?? 4 / 3).clamp(0.2, 8),
        child: Material(
          color: widget.ink.withValues(alpha: 0.07),
          child: Stack(
            fit: StackFit.expand,
            children: [
              view,
              if (!widget.readOnly && _near)
                PositionedDirectional(top: 6, start: 6, child: _over(_handle(context, onPicture: true))),
              if (f != null && _near) PositionedDirectional(top: 6, end: 6, child: _over(_menu(f, onPicture: true))),
            ],
          ),
        ),
      ),
    );
  }

  /// A dark disc, so what is on a picture shows on any picture.
  Widget _over(Widget child) => Material(
    color: Colors.black.withValues(alpha: 0.55),
    shape: const CircleBorder(),
    clipBehavior: Clip.antiAlias,
    child: SizedBox.square(dimension: 36, child: child),
  );

  /// In its place until it is on this device.
  Widget _away(BuildContext context) {
    final f = widget.file;
    final arriving = f == null ? null : widget.files?.arriving(f.id);
    final t = Theme.of(context).textTheme;
    final can = f != null && f.inCloud && arriving == null && widget.files != null;
    return InkWell(
      onTap: can ? () => keepHere(context, widget.files!, f) : null,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (arriving != null)
                  SizedBox.square(
                    dimension: 28,
                    child: CircularProgressIndicator(
                      strokeWidth: 3,
                      color: widget.ink,
                      value: arriving > 0 ? arriving : null,
                      semanticsLabel: 'Fetching',
                    ),
                  )
                else
                  Icon(Icons.image_outlined, size: 32, color: widget.muted),
                const SizedBox(height: 6),
                Text(
                  arriving != null
                      ? 'Fetching'
                      : can
                      ? 'Tap to fetch this picture'
                      : _notYet,
                  style: t.labelMedium?.copyWith(color: widget.muted),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  static const _notYet = 'Not here yet from the device it was added on';

  /// A video's tile, or a file's row.
  Widget _row(BuildContext context) {
    final f = widget.file;
    final t = Theme.of(context).textTheme;
    final video = widget.kind == BlockKind.video;
    final arriving = f == null ? null : widget.files?.arriving(f.id);
    final facts = [
      if (f == null || !_here && !f.inCloud && widget.files != null) _notYet,
      if (f?.durationMs case final ms? when ms > 0) Fmt.length(ms),
      if (f != null) Fmt.size(f.bytes),
      if (f != null && f.inCloud && !_here && arriving == null && widget.files != null) 'Not on this device',
    ].join('  ·  ');
    final icon = Container(
      width: video ? 52 : 44,
      height: video ? 52 : 44,
      decoration: BoxDecoration(
        color: widget.ink.withValues(alpha: video ? 1 : 0.12),
        shape: video ? BoxShape.circle : BoxShape.rectangle,
        borderRadius: video ? null : BorderRadius.circular(10),
      ),
      child: Icon(
        video ? Icons.play_arrow_rounded : (f == null ? Icons.insert_drive_file_outlined : fileIcon(f)),
        size: video ? 32 : 24,
        color: video ? _onInk(context) : widget.ink,
      ),
    );
    return Material(
      color: widget.ink.withValues(alpha: 0.07),
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: f == null || widget.files == null
            ? null
            : video
            ? widget.onView
            : () => openFile(context, widget.files!, f),
        child: Padding(
          padding: EdgeInsets.fromLTRB(4, video ? 18 : 8, 4, video ? 18 : 8),
          child: Row(
            children: [
              if (!widget.readOnly)
                Opacity(opacity: _near ? 1 : 0, child: _handle(context))
              else
                const SizedBox(width: 6),
              icon,
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      f == null ? (video ? 'Video' : 'File') : nameOf(f),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: t.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                    ),
                    if (facts.isNotEmpty) Text(facts, style: t.labelMedium?.copyWith(color: widget.muted)),
                  ],
                ),
              ),
              if (f != null) _menu(f) else if (!widget.readOnly) _removeButton(),
            ],
          ),
        ),
      ),
    );
  }

  Color _onInk(BuildContext context) =>
      widget.ink.computeLuminance() > 0.4 ? Colors.black.withValues(alpha: 0.85) : Colors.white;

  /// How far it is on its way to the cloud, or here.
  Widget? _progress(BuildContext context) {
    final f = widget.file;
    final files = widget.files;
    if (f == null || files == null) return null;
    final arriving = widget.kind == BlockKind.image ? null : files.arriving(f.id);
    final sending = files.isSending(f.id);
    if (arriving == null && !sending && !files.isWaiting(f.id)) return null;
    final part = arriving ?? (sending ? files.sent : 0.0);
    final percent = part > 0 ? ' ${(part * 100).round()}%' : '';
    final says = arriving != null
        ? 'Fetching$percent'
        : sending
        ? 'Uploading$percent'
        : 'Waiting to upload';
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 6, 4, 2),
      child: Row(
        children: [
          Icon(
            arriving != null
                ? Icons.cloud_download_outlined
                : sending
                ? Icons.cloud_upload_outlined
                : Icons.schedule_rounded,
            size: 16,
            color: widget.muted,
          ),
          const SizedBox(width: 6),
          Text(says, style: t.labelMedium?.copyWith(color: widget.muted)),
          if (arriving != null || sending) ...[
            const SizedBox(width: 10),
            Expanded(
              child: ExcludeSemantics(
                child: LinearProgressIndicator(
                  value: part > 0 ? math.min(part, 1) : null,
                  color: widget.ink,
                  backgroundColor: widget.ink.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _removeButton() => IconButton(
    tooltip: 'Remove from the note',
    icon: Icon(Icons.close_rounded, size: 20, color: widget.muted),
    onPressed: widget.onRemove,
  );

  Widget _handle(BuildContext context, {bool onPicture = false}) {
    final color = onPicture ? Colors.white : widget.muted;
    return Draggable<String>(
      data: widget.id,
      dragAnchorStrategy: pointerDragAnchorStrategy,
      onDragStarted: () => setState(() => _dragging = true),
      onDragUpdate: (d) => widget.onDragUpdate(d.globalPosition),
      onDragEnd: (_) => _ended(),
      onDraggableCanceled: (_, _) => _ended(),
      feedback: Material(
        elevation: 6,
        color: Theme.of(context).colorScheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(10),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Icon(widget.file == null ? Icons.attach_file_rounded : fileIcon(widget.file!), color: widget.muted),
        ),
      ),
      child: MouseRegion(
        cursor: SystemMouseCursors.grab,
        child: Tooltip(
          message: 'Drag to move',
          child: SizedBox(width: 28, height: 36, child: Icon(Icons.drag_indicator_rounded, size: 20, color: color)),
        ),
      ),
    );
  }

  Widget _menu(NoteFile f, {bool onPicture = false}) {
    final files = widget.files;
    final here = _here;
    return PopupMenuButton<VoidCallback>(
      tooltip: 'Options',
      padding: EdgeInsets.zero,
      icon: Icon(Icons.more_vert_rounded, size: 20, color: onPicture ? Colors.white : context.tone.muted),
      onSelected: (act) => act(),
      itemBuilder: (_) => [
        for (final (act, icon, label) in <(VoidCallback, IconData, String)>[
          if (files != null && (here || f.inCloud)) ...[
            if (f.kind == BlockKind.file)
              (() => openFile(context, files, f), Icons.open_in_new_rounded, 'Open')
            else
              (widget.onView, Icons.open_in_full_rounded, 'Open'),
            (() => saveCopy(context, files, f), Icons.save_alt_rounded, 'Save a copy'),
            if (canSendFiles) (() => sendFile(context, files, f), Icons.send_outlined, 'Send'),
            if (!here)
              (() => keepHere(context, files, f), Icons.download_for_offline_outlined, 'Keep on this device')
            else if (files.canLetGo(f))
              (() => files.letGo(f), Icons.cloud_outlined, 'Remove from this device'),
          ],
          if (!widget.readOnly) (widget.onRemove, Icons.delete_outline_rounded, 'Remove from the note'),
        ])
          PopupMenuItem(
            value: act,
            child: ListTile(leading: Icon(icon), title: Text(label)),
          ),
      ],
    );
  }
}
