import 'dart:ui' show Offset;

import 'package:image_picker/image_picker.dart' show XFile;

/// Files pasted or dropped on the page come from the browser; elsewhere there are none.
class WebFiles {
  WebFiles({
    required void Function(List<XFile> files) onPaste,
    required void Function(List<XFile> files, Offset at) onDrop,
    required void Function(Offset? at) onOver,
  });

  void close() {}
}

/// The whole screen for a video, and back.
void fullScreenPage(bool on) {}
