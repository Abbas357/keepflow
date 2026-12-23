import 'dart:convert';

import 'package:flutter/widgets.dart' show StringCharacters;

import '../../core/utils/fold.dart';
import '../file_rules.dart';

/// Names for the files and folders of an export: each opens on Windows, macOS, Linux and Android, and no two in one
/// folder are the same there, whatever the capitals or accents.
class FileNames {
  final _taken = <String, Set<String>>{};

  /// Windows keeps these for itself, with any ending.
  static final _kept = RegExp(r'^(con|prn|aux|nul|com[0-9¹²³]|lpt[0-9¹²³])$', caseSensitive: false);

  static const _letters = 60;

  /// Android and Linux count bytes: 255 a name, with room here for a number and an ending.
  static const _bytes = 150;

  /// [name] as one part of a path, short enough for every system.
  static String safe(String name, {String fallback = 'Untitled', int letters = _letters}) {
    final said = String.fromCharCodes([
      for (final c in name.runes)
        // Half a letter, left by a cut in the middle of one.
        if (c < 0xd800 || c > 0xdfff) c,
    ]);
    var n = FileRules.safeName(said, fallback: '');
    final out = StringBuffer();
    var bytes = 0;
    for (final (i, letter) in n.characters.indexed) {
      bytes += utf8.encode(letter).length;
      if (i >= letters || bytes > _bytes) break;
      out.write(letter);
    }
    n = FileRules.safeName('$out', fallback: '');
    if (n.isEmpty) return fallback;
    final stem = n.split('.').first.trim();
    return _kept.hasMatch(stem) ? '_$n' : n;
  }

  /// [name] cut as [safe] does, with its ending kept.
  static String safeFile(String name, {required String mime, int letters = _letters}) {
    final whole = FileRules.withEnding(FileRules.safeName(name, fallback: 'file'), mime);
    final ext = FileRules.extension(whole);
    final stem = ext.length > 10 ? whole : whole.substring(0, whole.length - ext.length - 1);
    return '${safe(stem, fallback: 'file', letters: letters)}.${ext.length > 10 ? 'bin' : ext}';
  }

  /// Windows takes 260 letters for a whole path: names get shorter the deeper they are.
  static int _room(String folder) => folder.length > 100 ? 20 : (folder.length > 50 ? 40 : _letters);

  static String _key(String name) => foldText(name).text.toLowerCase();

  /// Free in [folder] together with [also], names that go with it: the first of "Name", "Name (2)", and so on.
  String _free(String folder, String stem, List<String> Function(String stem) all) {
    final taken = _taken[folder] ??= {};
    for (var n = 1; ; n++) {
      final s = n == 1 ? stem : '$stem ($n)';
      final keys = [for (final x in all(s)) _key(x)];
      if (keys.any(taken.contains)) continue;
      taken.addAll(keys);
      return s;
    }
  }

  /// A folder in [parent] ("" for the top), as a path that ends in "/".
  String folder(String parent, String name) =>
      '$parent${_free(parent, safe(name, letters: _room(parent)), (s) => [s])}/';

  /// A note's name in [folder], without an ending: "Trip" for `Trip.md`, and for `Trip files/` beside it.
  String note(String folder, String title) =>
      _free(folder, safe(title, letters: _room(folder)), (s) => ['$s.md', filesOf(s)]);

  static String filesOf(String stem) => '$stem files';

  /// A picture or a file in [folder], as its whole path.
  String file(String folder, String name, {required String mime}) {
    final whole = safeFile(name, mime: mime, letters: _room(folder));
    final ext = whole.substring(whole.lastIndexOf('.'));
    return '$folder${_free(folder, whole.substring(0, whole.length - ext.length), (s) => ['$s$ext'])}$ext';
  }

  void keep(String folder, String name) => (_taken[folder] ??= {}).add(_key(name));
}
