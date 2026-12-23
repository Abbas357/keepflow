import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:video_player/video_player.dart';

import '../../core/utils/formatters.dart';
import '../../data/models/models.dart';
import '../../services/files.dart';
import '../../services/web_files_io.dart' if (dart.library.js_interop) '../../services/web_files_web.dart';
import '../../state/app_controller.dart';
import 'file_actions.dart';

/// A note's pictures and videos over the whole screen, one at a time, from [start].
class FileViewer extends StatefulWidget {
  final Files files;
  final List<(NoteFile, String)> shown;
  final int start;

  const FileViewer({super.key, required this.files, required this.shown, required this.start});

  @override
  State<FileViewer> createState() => _FileViewerState();
}

class _FileViewerState extends State<FileViewer> {
  late int _at = widget.start;
  late final _pages = PageController(initialPage: widget.start);

  /// Holds the keys all the while, whatever page shows.
  final _keys = FocusNode();

  /// Play or pause, of each video that is open.
  final _plays = <String, VoidCallback>{};
  bool _zoomed = false;
  bool _full = false;

  NoteFile get _file => widget.shown[_at].$1;

  @override
  void dispose() {
    if (_full) _setFull(false);
    _pages.dispose();
    _keys.dispose();
    super.dispose();
  }

  void _go(int by) {
    final to = _at + by;
    if (to < 0 || to >= widget.shown.length) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _pages.jumpToPage(to);
    } else {
      _pages.animateToPage(to, duration: const Duration(milliseconds: 220), curve: Curves.easeOut);
    }
  }

  void _toggleFull() {
    setState(() => _full = !_full);
    _setFull(_full);
  }

  static void _setFull(bool on) {
    if (kIsWeb) return fullScreenPage(on);
    unawaited(SystemChrome.setEnabledSystemUIMode(on ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge));
    unawaited(
      SystemChrome.setPreferredOrientations(
        on ? const [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight] : const [],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final many = widget.shown.length > 1;
    final caption = widget.shown[_at].$2.trim();
    const white = Colors.white;
    final bar = SafeArea(
      bottom: false,
      child: Row(
        children: [
          IconButton(
            tooltip: 'Close (Esc)',
            onPressed: () => Navigator.of(context).pop(),
            icon: const Icon(Icons.close_rounded),
          ),
          if (many) Text('${_at + 1} of ${widget.shown.length}'),
          const Spacer(),
          Builder(
            builder: (context) => IconButton(
              tooltip: 'Save',
              onPressed: () => saveCopy(context, widget.files, _file),
              icon: const Icon(Icons.save_alt_rounded),
            ),
          ),
          if (canSendFiles)
            Builder(
              builder: (context) => IconButton(
                tooltip: 'Send',
                onPressed: () => sendFile(context, widget.files, _file),
                icon: const Icon(Icons.send_outlined),
              ),
            ),
        ],
      ),
    );
    Widget side(bool back) => Align(
      alignment: back ? Alignment.centerLeft : Alignment.centerRight,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: IconButton.filled(
          tooltip: back ? 'Previous (Left)' : 'Next (Right)',
          style: IconButton.styleFrom(backgroundColor: Colors.black54, foregroundColor: white),
          onPressed: () => _go(back ? -1 : 1),
          icon: Icon(back ? Icons.chevron_left_rounded : Icons.chevron_right_rounded),
        ),
      ),
    );
    final mouse = MediaQuery.sizeOf(context).width >= 700;

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            _full ? _toggleFull() : unawaited(Navigator.of(context).maybePop()),
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () => _go(-1),
        const SingleActivator(LogicalKeyboardKey.arrowRight): () => _go(1),
        const SingleActivator(LogicalKeyboardKey.space): () => _plays[_file.id]?.call(),
      },
      child: Focus(
        focusNode: _keys,
        autofocus: true,
        child: Theme(
          data: ThemeData(
            brightness: Brightness.dark,
            colorScheme: Theme.of(context).colorScheme
                .copyWith(brightness: Brightness.dark, primary: white, onPrimary: Colors.black, onSurface: white),
            fontFamily: Theme.of(context).textTheme.bodyMedium?.fontFamily,
            iconButtonTheme: IconButtonThemeData(style: IconButton.styleFrom(foregroundColor: white)),
          ),
          child: Scaffold(
            backgroundColor: Colors.black,
            body: DefaultTextStyle.merge(
              style: const TextStyle(color: white),
              child: Column(
                children: [
                  if (!_full) bar,
                  Expanded(
                    child: Stack(
                      children: [
                        PageView.builder(
                          controller: _pages,
                          physics: _zoomed ? const NeverScrollableScrollPhysics() : null,
                          onPageChanged: (k) {
                            _keys.requestFocus();
                            setState(() {
                              _at = k;
                              _zoomed = false;
                            });
                          },
                          itemCount: widget.shown.length,
                          itemBuilder: (context, k) {
                            final f = widget.shown[k].$1;
                            return _Here(
                              key: ValueKey(f.id),
                              files: widget.files,
                              file: f,
                              builder: (_) => f.isPicture
                                  ? _Zoom(
                                      onZoom: (on) {
                                        if (on != _zoomed) setState(() => _zoomed = on);
                                      },
                                      child: Image(
                                        image: StoredPicture(widget.files, f.id),
                                        semanticLabel: widget.shown[k].$2.trim().isEmpty
                                            ? 'Picture'
                                            : widget.shown[k].$2,
                                        errorBuilder: (_, _, _) => const _Says('This picture could not be shown.'),
                                      ),
                                    )
                                  : _Player(
                                      files: widget.files,
                                      file: f,
                                      on: k == _at,
                                      full: _full,
                                      onFull: _toggleFull,
                                      onOpen: (toggle) {
                                        _plays[f.id] = toggle;
                                        _keys.requestFocus();
                                      },
                                      onGone: () => _plays.remove(f.id),
                                    ),
                            );
                          },
                        ),
                        if (mouse && _at > 0) side(true),
                        if (mouse && _at < widget.shown.length - 1) side(false),
                      ],
                    ),
                  ),
                  if (caption.isNotEmpty && !_full)
                    SafeArea(
                      top: false,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(20, 10, 20, 14),
                        child: Text(caption, maxLines: 4, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Says extends StatelessWidget {
  final String text;
  final Widget? action;

  const _Says(this.text, {this.action});

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(text, textAlign: TextAlign.center),
          if (action != null) Padding(padding: const EdgeInsets.only(top: 16), child: action),
        ],
      ),
    ),
  );
}

/// Shows [builder] once the file is on this device, and fetches it when it is not.
class _Here extends StatefulWidget {
  final Files files;
  final NoteFile file;
  final WidgetBuilder builder;

  const _Here({super.key, required this.files, required this.file, required this.builder});

  @override
  State<_Here> createState() => _HereState();
}

class _HereState extends State<_Here> {
  String? _problem;

  @override
  void initState() {
    super.initState();
    unawaited(_fetch());
  }

  Future<void> _fetch() async {
    try {
      await widget.files.fetch(widget.file);
    } on FileProblem catch (p) {
      if (mounted) setState(() => _problem = p.message);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.files,
    builder: (context, _) {
      if (widget.files.isHere(widget.file.id)) return widget.builder(context);
      if (_problem case final p?) {
        return _Says(
          p,
          action: OutlinedButton(
            style: OutlinedButton.styleFrom(foregroundColor: Colors.white),
            onPressed: () {
              setState(() => _problem = null);
              unawaited(_fetch());
            },
            child: const Text('Try again'),
          ),
        );
      }
      final part = widget.files.arriving(widget.file.id) ?? 0;
      return Center(
        child: CircularProgressIndicator(
          color: Colors.white,
          value: part > 0 ? part : null,
          semanticsLabel: 'Fetching',
        ),
      );
    },
  );
}

/// Pinch, and double tap, to zoom.
class _Zoom extends StatefulWidget {
  final Widget child;
  final ValueChanged<bool> onZoom;

  const _Zoom({required this.child, required this.onZoom});

  @override
  State<_Zoom> createState() => _ZoomState();
}

class _ZoomState extends State<_Zoom> {
  final _view = TransformationController();
  Offset _tap = Offset.zero;

  @override
  void initState() {
    super.initState();
    _view.addListener(() => widget.onZoom(_view.value.getMaxScaleOnAxis() > 1.01));
  }

  @override
  void dispose() {
    _view.dispose();
    super.dispose();
  }

  void _toggle() {
    if (_view.value.getMaxScaleOnAxis() > 1.01) {
      _view.value = Matrix4.identity();
      return;
    }
    const by = 2.5;
    _view.value = Matrix4.identity()
      ..translateByDouble(-_tap.dx * (by - 1), -_tap.dy * (by - 1), 0, 1)
      ..scaleByDouble(by, by, 1, 1);
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
    onDoubleTapDown: (d) => _tap = d.localPosition,
    onDoubleTap: _toggle,
    child: InteractiveViewer(
      transformationController: _view,
      maxScale: 6,
      child: SizedBox.expand(child: FittedBox(child: widget.child)),
    ),
  );
}

class _Player extends StatefulWidget {
  final Files files;
  final NoteFile file;

  /// On the page that shows; it stops when it is swiped away.
  final bool on;
  final bool full;
  final VoidCallback onFull;
  final ValueChanged<VoidCallback> onOpen;
  final VoidCallback onGone;

  const _Player({
    required this.files,
    required this.file,
    required this.on,
    required this.full,
    required this.onFull,
    required this.onOpen,
    required this.onGone,
  });

  @override
  State<_Player> createState() => _PlayerState();
}

class _PlayerState extends State<_Player> {
  VideoPlayerController? _video;
  Uri? _address;
  bool _failed = false;
  late final _lock = context.read<AppController>().lock;

  @override
  void initState() {
    super.initState();
    _lock.addListener(_hush);
    unawaited(_open());
  }

  /// Nothing plays behind the lock: the player itself starts again when the app comes back.
  void _hush() {
    if (_lock.locked && (_video?.value.isPlaying ?? false)) unawaited(_video!.pause());
  }

  Future<void> _open() async {
    VideoPlayerController? made;
    try {
      final at = _address = await widget.files.address(widget.file);
      if (at == null || !mounted) return;
      made = Files.playerOf(at);
      await made.initialize();
      if (!mounted) return unawaited(made.dispose());
      setState(() => _video = made);
      made.addListener(_hush);
      widget.onOpen(_toggle);
      if (widget.on) await made.play();
    } on Object catch (e) {
      debugPrint('KeepFlow: a video did not open (${e.runtimeType})');
      unawaited(made?.dispose().catchError((_) {}));
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  void didUpdateWidget(_Player old) {
    super.didUpdateWidget(old);
    if (!widget.on && old.on) unawaited(_video?.pause());
  }

  @override
  void dispose() {
    widget.onGone();
    _lock.removeListener(_hush);
    unawaited(_video?.dispose());
    if (_address case final at?) widget.files.release(at);
    super.dispose();
  }

  void _toggle() {
    final v = _video!;
    if (v.value.isPlaying) {
      unawaited(v.pause());
      return;
    }
    if (v.value.position >= v.value.duration) unawaited(v.seekTo(Duration.zero));
    unawaited(v.play());
  }

  @override
  Widget build(BuildContext context) {
    // Windows and Linux have no player here, and no device plays every kind of video.
    if (_failed) {
      return _Says(
        'This video does not play in KeepFlow on this device.',
        action: FilledButton(
          onPressed: () => openFile(context, widget.files, widget.file),
          child: const Text(kIsWeb ? 'Download it' : 'Open in another app'),
        ),
      );
    }
    final video = _video;
    if (video == null) return const Center(child: CircularProgressIndicator(color: Colors.white));
    return Column(
      children: [
        Expanded(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _toggle,
            child: Center(
              child: AspectRatio(aspectRatio: video.value.aspectRatio, child: VideoPlayer(video)),
            ),
          ),
        ),
        SafeArea(
          top: false,
          child: ValueListenableBuilder(
            valueListenable: video,
            builder: (context, v, _) {
              final length = v.duration.inMilliseconds;
              final at = v.position.inMilliseconds.clamp(0, length);
              return Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Row(
                  children: [
                    IconButton(
                      tooltip: v.isPlaying ? 'Pause (Space)' : 'Play (Space)',
                      onPressed: _toggle,
                      icon: Icon(v.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded, size: 30),
                    ),
                    Text(Fmt.length(at)),
                    Expanded(
                      child: Slider(
                        value: at.toDouble(),
                        max: length <= 0 ? 1 : length.toDouble(),
                        semanticFormatterCallback: (x) => Fmt.length(x.round()),
                        onChanged: (x) => unawaited(video.seekTo(Duration(milliseconds: x.round()))),
                      ),
                    ),
                    Text(Fmt.length(length)),
                    IconButton(
                      tooltip: v.volume > 0 ? 'Sound off' : 'Sound on',
                      onPressed: () => unawaited(video.setVolume(v.volume > 0 ? 0 : 1)),
                      icon: Icon(v.volume > 0 ? Icons.volume_up_rounded : Icons.volume_off_rounded),
                    ),
                    IconButton(
                      tooltip: widget.full ? 'Leave full screen' : 'Full screen',
                      onPressed: widget.onFull,
                      icon: Icon(widget.full ? Icons.fullscreen_exit_rounded : Icons.fullscreen_rounded),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}
