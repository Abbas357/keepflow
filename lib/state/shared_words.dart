import 'transfer/incoming.dart';

/// What words shared from another app become: a note's title and its lines, each no longer than a line may be.
typedef SharedWords = ({String title, List<String> lines});

/// A line no longer than this can be a title.
const _short = 100;

final _address = RegExp(r'^(https?://|www\.)\S+$', caseSensitive: false);

/// [subject] is what the other app calls it, such as a page's title beside its address. It is the title when it is
/// short, and otherwise the first line of the text is, when that is short and not an address.
SharedWords sharedWords(String text, {String subject = '', String address = ''}) {
  List<String> read(String s) => s.replaceAll('\r\n', '\n').replaceAll('\r', '\n').replaceAll('\u0000', '').split('\n');
  final lines = read(text).map((l) => l.trimRight()).toList();
  if (address.trim().isNotEmpty && !text.contains(address.trim())) lines.add(address.trim());
  void trim() {
    while (lines.isNotEmpty && lines.first.trim().isEmpty) {
      lines.removeAt(0);
    }
    while (lines.isNotEmpty && lines.last.trim().isEmpty) {
      lines.removeLast();
    }
  }

  trim();
  var title = read(subject).map((l) => l.trim()).where((l) => l.isNotEmpty).join(' ');
  if (title.length > _short || _address.hasMatch(title)) {
    // Too long to be one: a line like the others, unless the text says it already.
    if (!lines.any((l) => l.trim() == title)) lines.insert(0, title);
    title = '';
  }
  final first = lines.firstOrNull?.trim() ?? '';
  if (title.isEmpty && first.isNotEmpty && first.length <= _short && !_address.hasMatch(first)) title = first;
  if (title.isNotEmpty && first == title) {
    lines.removeAt(0);
    trim();
  }
  final fitted = IncomingNote(key: '', lines: [for (final l in lines) IncomingLine(l)]).fitted();
  return (
    title: title,
    lines: [
      for (final n in fitted)
        for (final l in n.lines) l.text,
    ],
  );
}
