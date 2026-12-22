import '../data/models/models.dart';

/// What may go in a note as a file, where it is kept in the cloud, and what is fetched without being asked for.
abstract final class FileRules {
  /// The most one file may hold: the same number as the bucket's `file_size_limit` in 0005_files.sql.
  static const maxBytes = 50 * 1024 * 1024;

  /// Pictures, and files up to this, come down by themselves; a bigger one when it is opened.
  static const autoBytes = 5 * 1024 * 1024;

  /// The longest side of a stored picture, and of its small copy for cards.
  static const maxSide = 2048;
  static const smallSide = 512;

  static const bucket = 'notes';

  static const tooBig = 'A picture, a video or a file can be up to 50 MB.';

  /// The storage rules read the top category from the first part.
  static String path(String accountId, String noteId, String fileId) => '$accountId/$noteId/$fileId';

  static bool comesByItself(String kind, int bytes) => kind == BlockKind.image || bytes <= autoBytes;

  /// [mime] when it is known, else what the end of [name] says.
  static String mimeOf(String name, [String? mime]) {
    if (mime != null && mime.contains('/') && mime != 'application/octet-stream') {
      return mime.split(';').first.trim().toLowerCase();
    }
    return _mimes[extension(name)] ?? 'application/octet-stream';
  }

  /// The end of [name] after its last dot, in small letters; empty when it has none.
  static String extension(String name) {
    final dot = name.lastIndexOf('.');
    return dot <= 0 || dot == name.length - 1 ? '' : name.substring(dot + 1).toLowerCase();
  }

  /// How a file that is not said to be one or the other goes in.
  static String kindOf(String mime) => mime.startsWith('image/') && mime != 'image/svg+xml'
      ? BlockKind.image
      : mime.startsWith('video/')
      ? BlockKind.video
      : BlockKind.file;

  static FileLook lookOf(String name, String mime) {
    final ext = extension(name);
    if (mime.startsWith('audio/')) return FileLook.sound;
    if (mime == 'application/pdf' || ext == 'pdf') return FileLook.pdf;
    if (_sheets.contains(ext)) return FileLook.sheet;
    if (_slides.contains(ext)) return FileLook.slides;
    if (_archives.contains(ext)) return FileLook.archive;
    if (_documents.contains(ext) || mime.startsWith('text/')) return FileLook.document;
    return FileLook.other;
  }

  /// A file that can run on the computer or phone that opens it: opening one is asked about first.
  /// Judged by the name it is opened under: "a.exe." opens as a.exe.
  static bool canRun(String name) => _programs.contains(extension(safeName(name)));

  /// [name] with an ending, which browsers need to save it.
  static String withEnding(String name, String mime) => extension(name).isNotEmpty
      ? name
      : '$name.${_mimes.entries.where((e) => e.value == mime).firstOrNull?.key ?? 'bin'}';

  /// [name] as one plain part of a path, whatever another device wrote in it.
  static String safeName(String name, {String fallback = 'file'}) {
    var n = name
        .replaceAll(RegExp(r'[\x00-\x1f\x7f/\\:*?"<>|\u200b-\u200f\ufeff\u202a-\u202e\u2066-\u2069]'), '_')
        .trim();
    final end = RegExp(r'[.\s]+$');
    n = n.replaceFirst(RegExp(r'^\.+'), '').replaceFirst(end, '');
    if (n.length > 120) {
      final ext = extension(n);
      n = ext.isEmpty || ext.length > 10 ? n.substring(0, 120) : '${n.substring(0, 119 - ext.length)}.$ext';
      n = n.replaceFirst(end, '');
    }
    return n.isEmpty ? fallback : n;
  }

  static const _sheets = {'xls', 'xlsx', 'xlsm', 'ods', 'csv', 'tsv', 'numbers'};
  static const _slides = {'ppt', 'pptx', 'pps', 'ppsx', 'odp', 'key'};
  static const _archives = {'zip', 'rar', '7z', 'tar', 'gz', 'tgz', 'bz2', 'xz'};
  static const _documents = {'doc', 'docx', 'odt', 'rtf', 'txt', 'md', 'pages', 'epub', 'html', 'htm'};
  static const _programs = {
    'exe', 'msi', 'bat', 'cmd', 'com', 'scr', 'pif', 'ps1', 'vbs', 'vbe', 'js', 'jse', 'wsf', 'hta', 'lnk', 'reg', //
    'jar', 'apk', 'app', 'dmg', 'pkg', 'command', 'sh', 'run', 'desktop', 'appimage', 'deb', 'rpm', //
    'msc', 'cpl', 'url', 'msix', 'msixbundle', 'appx', 'appxbundle', 'msp', 'inf', 'scf', 'ws', 'wsh', 'psm1', //
    'gadget', 'application', 'appref-ms', 'settingcontent-ms', 'webloc', 'workflow', 'terminal', 'bash', 'zsh', //
    'csh', 'py', 'pyw', 'rb', 'pl', 'chm', 'iso', 'img', 'vhd', 'vhdx', 'mpkg', 'xapk', 'apks', 'aab',
  };

  static const _mimes = {
    'jpg': 'image/jpeg',
    'jpeg': 'image/jpeg',
    'png': 'image/png',
    'gif': 'image/gif',
    'webp': 'image/webp',
    'bmp': 'image/bmp',
    'heic': 'image/heic',
    'heif': 'image/heif',
    'avif': 'image/avif',
    'svg': 'image/svg+xml',
    'mp4': 'video/mp4',
    'm4v': 'video/x-m4v',
    'mov': 'video/quicktime',
    'webm': 'video/webm',
    'mkv': 'video/x-matroska',
    'avi': 'video/x-msvideo',
    '3gp': 'video/3gpp',
    'mp3': 'audio/mpeg',
    'm4a': 'audio/mp4',
    'aac': 'audio/aac',
    'wav': 'audio/wav',
    'ogg': 'audio/ogg',
    'opus': 'audio/ogg',
    'flac': 'audio/flac',
    'pdf': 'application/pdf',
    'doc': 'application/msword',
    'docx': 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
    'odt': 'application/vnd.oasis.opendocument.text',
    'rtf': 'application/rtf',
    'xls': 'application/vnd.ms-excel',
    'xlsx': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    'ods': 'application/vnd.oasis.opendocument.spreadsheet',
    'csv': 'text/csv',
    'ppt': 'application/vnd.ms-powerpoint',
    'pptx': 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
    'odp': 'application/vnd.oasis.opendocument.presentation',
    'txt': 'text/plain',
    'md': 'text/markdown',
    'html': 'text/html',
    'json': 'application/json',
    'zip': 'application/zip',
    'rar': 'application/vnd.rar',
    '7z': 'application/x-7z-compressed',
    'tar': 'application/x-tar',
    'gz': 'application/gzip',
    'epub': 'application/epub+zip',
    'apk': 'application/vnd.android.package-archive',
  };
}

enum FileLook { document, sheet, slides, pdf, archive, sound, other }
