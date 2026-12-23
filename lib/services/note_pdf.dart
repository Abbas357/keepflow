import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter/widgets.dart' show Matrix4;
import 'package:pdf/pdf.dart';

import '../core/utils/formatters.dart';
import '../core/utils/text_direction.dart';
import '../data/models/models.dart';
import '../state/marked_text.dart';
import 'files.dart';

const _ink = Color(0xFF1B211E);
const _quiet = Color(0xFF66706B);
const _green = Color(0xFF1E6B3F);

PdfColor _pdf(Color c) => PdfColor.fromInt(c.toARGB32());

/// The four faces of the app's own font. A line that they can write whole is text in the PDF, so it can be searched
/// and copied. Any other line, in Urdu or with an emoji in it, is drawn by the app as the screen draws it and goes in
/// as a picture of high resolution: only so are its letters joined and its words in order.
class _Faces {
  final PdfTtfFont plain;
  final PdfTtfFont bold;
  final PdfTtfFont italic;

  _Faces(this.plain, this.bold, this.italic);

  static Future<_Faces> load(PdfDocument doc) async {
    Future<PdfTtfFont> face(String name) async =>
        PdfTtfFont(doc, await rootBundle.load('assets/fonts/roboto-$name.ttf'));
    return _Faces(await face('regular'), await face('bold'), await face('italic'));
  }

  bool canWrite(String text) => text.runes.every(
    // Marks that join the letter before them are placed by hand, which a PDF writer does not do.
    (c) =>
        c == 0x20 ||
        c == 0xa0 ||
        c == 0x09 ||
        (c < 0x300 || c > 0x36f) && plain.font.charToGlyphIndexMap.containsKey(c),
  );
}

/// One note as a PDF on pages of [format]: its title, its lines with their formatting and ticks, and its pictures.
/// A line that reads from right to left starts on the right, as on the screen.
Future<Uint8List> notePdf(
  Note note,
  List<Block> blocks,
  Map<String, NoteFile> its,
  Files files, {
  PdfPageFormat format = PdfPageFormat.a4,
}) async {
  final doc = PdfDocument();
  final out = _Pages(doc, await _Faces.load(doc), format);
  if (kIsWeb) await _fontsFor([note.title, for (final b in blocks) b.text], out.faces);

  final title = note.title.trim();
  final whole = [title, for (final b in blocks) b.text].join(' ');
  final way = directionOf(whole, TextDirection.ltr);
  if (title.isNotEmpty) {
    await out.words(MarkedText(title), size: 21, weight: FontWeight.w700, fallback: way);
    out.gap(8);
  }
  final numbers = BlockKind.numbers([for (final b in blocks) (b.kind, b.indent)]);
  for (final (i, b) in blocks.indexed) {
    final words = MarkedText.parse(b.text, b.marks);
    switch (b.kind) {
      case BlockKind.h1 || BlockKind.h2:
        final first = b.kind == BlockKind.h1;
        out
          ..gap(i == 0 ? 0 : 8)
          // A heading at the foot of a page belongs to the next one.
          ..need(70);
        await out.words(words, size: first ? 16 : 13.5, weight: FontWeight.w700, fallback: way);
        out.gap(3);
      case BlockKind.check || BlockKind.bullet || BlockKind.number:
        await out.words(
          words,
          indent: b.indent.clamp(0, BlockKind.maxIndent),
          mark: b.kind,
          number: numbers[i],
          ticked: b.checked,
          fallback: way,
        );
        out.gap(3);
      case BlockKind.image || BlockKind.video || BlockKind.file:
        final f = its[b.id];
        final drawn = f != null && f.isPicture && await out.picture(files, f);
        if (!drawn) await out.card(b.kind, f, way);
        if (b.text.trim().isNotEmpty) await out.words(words, size: 9.5, color: _quiet, fallback: way);
        out.gap(8);
      default:
        await out.words(words, fallback: way);
        out.gap(3);
    }
  }
  out.numberPages();
  return doc.save();
}

/// The browser fetches the letters of other scripts when they are first drawn: this draws them once and waits until
/// no more come, for a few seconds at most.
Future<void> _fontsFor(List<String> all, _Faces faces) async {
  final other = all.where((t) => !faces.canWrite(t)).join(' ');
  if (other.isEmpty) return;
  var last = DateTime.now();
  final until = last.add(const Duration(seconds: 8));
  void came() => last = DateTime.now();
  PaintingBinding.instance.systemFonts.addListener(came);
  try {
    while (DateTime.now().isBefore(until) && DateTime.now().difference(last) < const Duration(milliseconds: 900)) {
      final p = TextPainter(
        text: TextSpan(
          text: other,
          style: const TextStyle(fontFamily: 'Roboto', fontSize: 11),
        ),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: 500);
      p.dispose();
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  } finally {
    PaintingBinding.instance.systemFonts.removeListener(came);
  }
}

class _Pages {
  final PdfDocument doc;
  final _Faces faces;
  final PdfPageFormat format;
  final _all = <PdfPage>[];
  late PdfGraphics _g;

  /// How far down the page the next line starts, from its top.
  double _y = 0;

  static const _margin = 54.0;
  static const _step = 20.0;

  /// Dots to a point: about 300 to an inch, as printers draw.
  static const _sharp = 4.0;

  _Pages(this.doc, this.faces, this.format) {
    _turn();
  }

  double get _width => format.width - _margin * 2;
  double get _foot => format.height - _margin;

  void _turn() {
    final page = PdfPage(doc, pageFormat: format);
    _all.add(page);
    _g = page.getGraphics();
    _y = _margin;
  }

  void gap(double by) {
    if (_y > _margin) _y += by;
  }

  /// On a new page when [height] is no longer there on this one.
  void need(double height) {
    if (_y > _margin && _y + height > _foot) _turn();
  }

  /// A height from the top as the PDF counts, from the foot.
  double _up(double y) => format.height - y;

  /// The words of one line of the note, in as many lines as they take, with what stands before them in a list.
  Future<void> words(
    MarkedText m, {
    double size = 11,
    FontWeight weight = FontWeight.w400,
    Color color = _ink,
    int indent = 0,
    String? mark,
    int number = 0,
    bool ticked = false,
    TextDirection fallback = TextDirection.ltr,
  }) async {
    final way = directionOf(m.text, fallback);
    final rtl = way == TextDirection.rtl;
    final base = TextStyle(
      fontFamily: 'Roboto',
      fontSize: size,
      height: 1.42,
      fontWeight: weight,
      color: ticked ? _quiet : color,
      decoration: ticked ? TextDecoration.lineThrough : null,
    );
    final inset = indent * _step + (mark == null ? 0 : _step);
    final wide = _width - inset;
    final painter = TextPainter(text: _span(m, base), textDirection: way)..layout(maxWidth: wide);
    final ranges = <TextRange>[];
    for (var at = 0; at < m.text.length;) {
      final line = painter.getLineBoundary(TextPosition(offset: at));
      final end = line.end > at ? line.end : at + 1;
      ranges.add(TextRange(start: at, end: end));
      at = end;
    }
    painter.dispose();
    if (ranges.isEmpty) ranges.add(const TextRange(start: 0, end: 0));

    for (final (i, r) in ranges.indexed) {
      final text = m.text.substring(r.start, r.end);
      final kept = r.start + text.trimRight().length;
      final line = m.slice(m.letterOf(r.start), m.letterOf(kept));
      final p = TextPainter(text: _span(line, base), textDirection: way)..layout();
      final height = p.height;
      need(height);
      final x = rtl ? _margin + wide - p.width : _margin + inset;
      if (line.text.isNotEmpty) {
        faces.canWrite(line.text) && !rtl ? _write(p, line, base, x) : await _draw(p, x);
      }
      if (i == 0 && mark != null) {
        final baseline = p.computeDistanceToActualBaseline(TextBaseline.alphabetic);
        _mark(mark, number, ticked, rtl ? _margin + wide : _margin + inset - _step, height, baseline, size, rtl);
      }
      _y += height;
      p.dispose();
    }
  }

  TextSpan _span(MarkedText m, TextStyle base) {
    final cuts = {
      0,
      m.length,
      for (final k in m.marks) ...[k.start, k.end],
    }.toList()..sort();
    return TextSpan(
      style: base,
      children: [
        for (var i = 0; i + 1 < cuts.length; i++)
          TextSpan(
            text: m.text.substring(m.utf16(cuts[i]), m.utf16(cuts[i + 1])),
            style: _styled(m.over(cuts[i], cuts[i + 1]), base),
          ),
      ],
    );
  }

  static TextStyle? _styled(Set<String> on, TextStyle base) {
    if (on.isEmpty) return null;
    final link = on.contains(MarkKind.link);
    return TextStyle(
      fontWeight: on.contains(MarkKind.bold) ? FontWeight.w700 : null,
      fontStyle: on.contains(MarkKind.italic) ? FontStyle.italic : null,
      color: link ? _green : null,
      decoration: TextDecoration.combine([
        if (link || on.contains(MarkKind.underline)) TextDecoration.underline,
        if (base.decoration != null || on.contains(MarkKind.strike)) TextDecoration.lineThrough,
      ]),
    );
  }

  /// A line as text, each word where the screen has it.
  void _write(TextPainter p, MarkedText m, TextStyle base, double x) {
    final size = base.fontSize!;
    final metrics = p.computeLineMetrics().first;
    final baseline = _up(_y + metrics.baseline);
    final cuts = {
      0,
      m.length,
      for (final k in m.marks) ...[k.start, k.end],
    }.toList()..sort();
    for (var i = 0; i + 1 < cuts.length; i++) {
      final from = m.utf16(cuts[i]);
      final to = m.utf16(cuts[i + 1]);
      final on = m.over(cuts[i], cuts[i + 1]);
      final bold = on.contains(MarkKind.bold) || base.fontWeight == FontWeight.w700;
      final italic = on.contains(MarkKind.italic);
      final link = m.linkAt(cuts[i])?.url;
      final color = _pdf(link != null ? _green : base.color!);
      final font = bold ? faces.bold : (italic ? faces.italic : faces.plain);
      _g.setColor(color);
      for (final word in RegExp(r'[^\s\u00a0]+').allMatches(m.text.substring(from, to))) {
        final box = _box(p, from + word.start, from + word.end);
        if (box == null) continue;
        final said = word[0]!;
        // The screen sets some letters closer than their widths say: the word is made to end where it ends there.
        final own = font.stringMetrics(said).advanceWidth * size;
        final each = said.runes.length < 2 ? 0.0 : (box.right - box.left - own) / said.runes.length;
        if (bold && italic) {
          _g
            ..saveContext()
            ..setTransform(
              Matrix4.identity()
                ..setEntry(0, 1, 0.2)
                ..setEntry(0, 3, -0.2 * baseline),
            )
            ..drawString(font, size, said, x + box.left, baseline, charSpace: each)
            ..restoreContext();
        } else {
          _g.drawString(font, size, said, x + box.left, baseline, charSpace: each);
        }
      }
      final under = link != null || on.contains(MarkKind.underline);
      final through = on.contains(MarkKind.strike) || base.decoration == TextDecoration.lineThrough;
      final box = _box(p, from, to);
      if (box == null) continue;
      for (final at in [if (under) -size * 0.11, if (through) size * 0.27]) {
        _g
          ..setLineWidth(size * 0.06)
          ..drawLine(x + box.left, baseline + at, x + box.right, baseline + at)
          ..strokePath();
      }
      if (link != null) _link(link, x + box.left, x + box.right, metrics.height);
    }
    // Addresses in plain words work too.
    for (final w in findLinks(m.text)) {
      final box = _box(p, w.start, w.end);
      if (box != null && m.linkAt(m.letterOf(w.start)) == null) {
        _link(w.url, x + box.left, x + box.right, metrics.height);
      }
    }
  }

  void _link(String url, double left, double right, double height) {
    PdfAnnot(_all.last, PdfAnnotUrlLink(rect: PdfRect(left, _up(_y + height), right - left, height), url: url));
  }

  static ({double left, double right})? _box(TextPainter p, int from, int to) {
    final boxes = p.getBoxesForSelection(TextSelection(baseOffset: from, extentOffset: to));
    if (boxes.isEmpty) return null;
    return (left: boxes.map((b) => b.left).reduce(math.min), right: boxes.map((b) => b.right).reduce(math.max));
  }

  /// A line as the screen draws it.
  Future<void> _draw(TextPainter p, double x) async {
    // Letters of some scripts reach over their line.
    final over = p.height * 0.4;
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder)
      ..scale(_sharp)
      ..translate(over / 2, over);
    p.paint(canvas, Offset.zero);
    final picture = recorder.endRecording();
    final wide = p.width + over;
    final high = p.height + over * 2;
    final drawn = await picture.toImage((wide * _sharp).ceil(), (high * _sharp).ceil());
    picture.dispose();
    final data = await drawn.toByteData(format: ui.ImageByteFormat.rawStraightRgba);
    final image = PdfImage(doc, image: data!.buffer.asUint8List(), width: drawn.width, height: drawn.height);
    _g.drawImage(
      image,
      x - over / 2,
      _up(_y - over + drawn.height / _sharp),
      drawn.width / _sharp,
      drawn.height / _sharp,
    );
    drawn.dispose();
  }

  /// The box, the dot or the number before a line, in the [_step] that starts at [left].
  void _mark(String kind, int number, bool ticked, double left, double height, double baseline, double size, bool rtl) {
    final middle = _up(_y + height / 2);
    switch (kind) {
      case BlockKind.check:
        const side = 9.0;
        final x = rtl ? left + _step - side : left + 1;
        _g
          ..setColor(_pdf(ticked ? _green : _quiet))
          ..setLineWidth(1)
          ..drawRRect(x, middle - side / 2, side, side, 1.8, 1.8);
        if (!ticked) {
          _g.strokePath();
          return;
        }
        _g
          ..fillAndStrokePath()
          ..setStrokeColor(PdfColors.white)
          ..setLineWidth(1.3)
          ..moveTo(x + 2.1, middle)
          ..lineTo(x + 3.9, middle - 1.9)
          ..lineTo(x + 7, middle + 2.1)
          ..strokePath();
      case BlockKind.bullet:
        _g
          ..setColor(_pdf(_ink))
          ..drawEllipse(rtl ? left + _step - 6 : left + 6, middle, 1.7, 1.7)
          ..fillPath();
      default:
        final said = '$number.';
        final wide = faces.plain.stringMetrics(said).advanceWidth * size;
        _g
          ..setColor(_pdf(_ink))
          ..drawString(faces.plain, size, said, rtl ? left + 5 : left + _step - 5 - wide, _up(_y + baseline));
    }
  }

  /// False when it is not here, or this device cannot read it.
  Future<bool> picture(Files files, NoteFile f) async {
    try {
      await files.fetch(f);
      final bytes = await files.read(f.id);
      if (bytes == null) return false;
      final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      final about = await ui.ImageDescriptor.encoded(buffer);
      final (w, h) = (about.width, about.height);
      // As big as its dots allow, and never more than most of a page.
      final fit = [_width / w, (_foot - _margin) * 0.7 / h, 0.75].reduce(math.min);
      final PdfImage image;
      if (bytes[0] == 0xff && bytes[1] == 0xd8) {
        image = PdfImage.jpeg(doc, image: bytes);
      } else {
        final most = math.min(1.0, _width * _sharp / w);
        final codec = await about.instantiateCodec(targetWidth: (w * most).round(), targetHeight: (h * most).round());
        final drawn = (await codec.getNextFrame()).image;
        final data = await drawn.toByteData(format: ui.ImageByteFormat.rawStraightRgba);
        image = PdfImage(doc, image: data!.buffer.asUint8List(), width: drawn.width, height: drawn.height);
        drawn.dispose();
        codec.dispose();
      }
      about.dispose();
      buffer.dispose();
      need(h * fit + 4);
      _g.drawImage(image, _margin, _up(_y + h * fit), w * fit, h * fit);
      _y += h * fit + 4;
      return true;
    } on Object catch (e) {
      debugPrint('KeepFlow: a picture is not in the PDF (${e.runtimeType})');
      return false;
    }
  }

  /// What cannot be on paper: its kind, its name and its size, in a frame.
  Future<void> card(String kind, NoteFile? f, TextDirection way) async {
    const high = 26.0;
    need(high + 4);
    final what = switch (kind) {
      BlockKind.image => 'Picture',
      BlockKind.video => 'Video',
      _ => 'File',
    };
    final p = TextPainter(
      text: TextSpan(
        text: [what, if (f != null && f.name.isNotEmpty) f.name, if (f != null) Fmt.size(f.bytes)].join('  '),
        style: const TextStyle(fontFamily: 'Roboto', fontSize: 10, color: _quiet),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
      ellipsis: '...',
    )..layout(maxWidth: _width - 24);
    final wide = p.width + 20;
    final x = way == TextDirection.rtl ? _margin + _width - wide : _margin;
    _g
      ..setStrokeColor(_pdf(const Color(0xFFB9C2BD)))
      ..setLineWidth(0.8)
      ..drawRRect(x, _up(_y + high), wide, high, 5, 5)
      ..strokePath();
    final top = _y;
    _y += (high - p.height) / 2;
    await _draw(p, x + 10);
    _y = top + high + 4;
    p.dispose();
  }

  void numberPages() {
    if (_all.length < 2) return;
    for (final (i, page) in _all.indexed) {
      final said = '${i + 1} / ${_all.length}';
      final wide = faces.plain.stringMetrics(said).advanceWidth * 9;
      page.getGraphics()
        ..setColor(_pdf(_quiet))
        ..drawString(faces.plain, 9, said, (format.width - wide) / 2, _margin / 2);
    }
  }
}
