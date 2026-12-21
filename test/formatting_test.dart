import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keepflow/data/models/models.dart';
import 'package:keepflow/state/marked_text.dart';
import 'package:keepflow/state/note_doc.dart';
import 'package:keepflow/state/note_writers.dart';
import 'package:keepflow/ui/notes/marked_field.dart';

void main() {
  const b = MarkKind.bold;
  const i = MarkKind.italic;
  const link = MarkKind.link;

  /// The letters each mark is on, as "bold:word".
  List<String> on(MarkedText m) => [
    for (final x in m.marks) '${x.kind}:${m.slice(x.start, x.end).text}${x.url == null ? '' : ' ${x.url}'}',
  ];

  var ids = 0;
  String newId() => 'b${(++ids).toString().padLeft(5, '0')}';

  NoteDoc doc(List<(String, String?)> lines) {
    final d = NoteDoc.fresh(id: 'n1', accountId: 'a1', newId: newId);
    d.paste(0, 0, 0, [for (final l in lines) l.$1].join('\n'));
    for (final (k, l) in lines.indexed) {
      d.blocks[k].marks = l.$2;
    }
    return d;
  }

  group('marks inside a line', () {
    test('bold on a word stays on exactly that word: typing before, after and in the middle of it', () {
      var m = MarkedText('hello world').add(b, 6, 11);
      expect(on(m), ['bold:world']);
      m = m.edit('Oh, hello world');
      expect(on(m), ['bold:world']);
      m = m.edit('Oh, hello world!');
      expect(on(m), ['bold:world']);
      m = m.edit('Oh, hello wo-rld!');
      expect(on(m), ['bold:wo-rld']);
      // Stored and read back: the same letters.
      expect(on(MarkedText.parse(m.text, m.json)), ['bold:wo-rld']);
    });

    test('typing at the end of a mark goes on with it only while it is switched on', () {
      final m = MarkedText('say hi').add(b, 4, 6);
      expect(on(m.replace(6, 6, '!', on: {b})), ['bold:hi!']);
      expect(on(m.replace(6, 6, '!', on: const {})), ['bold:hi']);
      expect(m.over(6, 6), isEmpty);
      expect(m.over(5, 5), {b});
      expect(m.over(4, 6), {b});
      // Switched off in the middle, the mark is cut around what is typed.
      expect(on(m.replace(5, 5, '-', on: const {})), ['bold:h', 'bold:i']);
    });

    test('deleting shrinks a mark or removes it; typing over a selection keeps what was over all of it', () {
      final m = MarkedText('one two three').add(b, 4, 7);
      expect(on(m.edit('one o three')), ['bold:o']);
      expect(m.edit('one  three').marks, isEmpty);
      expect(on(m.replace(4, 7, 'six')), ['bold:six']);
      expect(on(m.replace(3, 8, '-')), isEmpty);
    });

    test('marks of one kind that touch or overlap become one; toggling turns a kind on, or off where all on', () {
      var m = MarkedText('abcdefgh').add(b, 0, 3).add(b, 3, 5).add(i, 2, 6);
      expect(m.marks, [const Mark(b, 0, 5), const Mark(i, 2, 6)]);
      m = m.toggle(b, 1, 7);
      expect(m.marks.where((x) => x.kind == b), [const Mark(b, 0, 7)]);
      m = m.toggle(b, 2, 4);
      expect(m.marks.where((x) => x.kind == b), [const Mark(b, 0, 2), const Mark(b, 4, 7)]);
      expect(m.covers(i, 2, 6), isTrue);
      expect(m.covers(i, 1, 6), isFalse);
    });

    test('a link keeps its address; another put over it takes its place; typing inside it is part of it', () {
      var m = MarkedText('read the docs now').add(link, 9, 13, 'https://a.example');
      expect(on(m), ['link:docs https://a.example']);
      m = m.add(link, 5, 13, 'https://b.example');
      expect(on(m), ['link:the docs https://b.example']);
      m = m.edit('read the new docs now');
      expect(on(m), ['link:the new docs https://b.example']);
      m = m.edit('read the new docs, now');
      expect(on(m), ['link:the new docs https://b.example']);
      expect(m.linkAt(6)?.url, 'https://b.example');
      expect(m.linkAt(17), isNull);
    });

    test('Urdu and emoji: offsets count letters as they are seen, so marks stay on the right ones', () {
      // A word with its vowel marks: each letter with its marks is one.
      const word = 'بِسْمِ اللّٰہ';
      var m = MarkedText(word);
      expect(m.length, 'بسم اللہ'.length);
      m = m.add(b, 1, 3);
      expect(on(m), ['bold:سْمِ']);
      m = m.edit('یہ $word');
      expect(on(m), ['bold:سْمِ']);
      // A vowel mark added to a bold letter stays bold.
      m = m.edit(m.text.replaceFirst('سْ', 'سَْ'));
      expect(on(m), ['bold:سَْمِ']);

      var e = MarkedText('I 👍🏽 it').add(b, 2, 3);
      expect(e.length, 6);
      expect(on(e), ['bold:👍🏽']);
      e = e.edit('🎉 I 👍🏽 it');
      expect(on(e), ['bold:👍🏽']);
      expect(e.utf16(4), '🎉 I '.length);
      expect(e.letterOf('🎉 I '.length), 4);
      // A family emoji joined by ZWJ is one letter: a mark never splits it.
      final f = MarkedText('a👨‍👩‍👧b').add(i, 1, 2);
      expect(on(f), ['italic:👨‍👩‍👧']);
    });

    test('where a change sits when letters repeat is settled by the cursor', () {
      final m = MarkedText('aa').add(b, 1, 2);
      // Typed before the bold "a": the cursor is after the new letter, at 2.
      expect(on(m.edit('aaa', cursor: 2)), ['bold:a']);
      expect(m.edit('aaa', cursor: 2).marks.single.start, 2);
      // Typed in front of everything.
      expect(m.edit('aaa', cursor: 1).marks.single.start, 2);
      // Backspace of the first "a".
      expect(m.edit('a', cursor: 0).marks.single, const Mark(b, 0, 1));
    });

    test('marks that cannot be read are left out; unknown kinds are kept; out of range is cut to the line', () {
      expect(MarkedText.parse('hi', 'not json').marks, isEmpty);
      expect(MarkedText.parse('hi', '{"a":1}').marks, isEmpty);
      final m = MarkedText.parse('hello', '[{"kind":"glow","start":1,"end":3},{"kind":"bold","start":3,"end":99}]');
      expect(m.marks, [const Mark('glow', 1, 3), const Mark(b, 3, 5)]);
      expect(on(m.edit('hey hello', cursor: 4)), ['glow:el', 'bold:lo']);
      expect(MarkedText.parse(m.text, m.json), m);
      expect(MarkedText('plain').json, isNull);
    });

    test('lines split at every kind of line break, each with its marks', () {
      final m = MarkedText('one\r\ntwo\nthree').add(b, 1, 6);
      final lines = m.lines();
      expect([for (final l in lines) l.text], ['one', 'two', 'three']);
      expect(on(lines[0]), ['bold:ne']);
      expect(on(lines[1]), ['bold:tw']);
      expect(lines[2].marks, isEmpty);
      expect(MarkedText.joinLines(lines).text, 'one\ntwo\nthree');
    });

    test('a field: bold switched on and off while typing, and a cursor the browser moved unseen', () {
      final c = MarkedController(MarkedText('Ship by March now', [const Mark(b, 8, 13)]));
      c.selection = const TextSelection.collapsed(offset: 17);
      // The arrow keys moved the cursor into "March"; only the letter typed there tells of it.
      c.value = const TextEditingValue(text: 'Ship by MarXch now', selection: TextSelection.collapsed(offset: 12));
      expect(on(c.marked), ['bold:MarXch']);
      expect(c.toggle(b), isNull);
      c.value = const TextEditingValue(text: 'Ship by MarXYch now', selection: TextSelection.collapsed(offset: 13));
      expect(on(c.marked), ['bold:MarX', 'bold:ch']);
      c.selection = const TextSelection(baseOffset: 0, extentOffset: 4);
      expect(on(c.toggle(b)!), ['bold:Ship', 'bold:MarX', 'bold:ch']);
      expect(c.isOn(b), isTrue);
    });
  });

  group('lines with marks', () {
    test('Enter in the middle of a bold phrase gives two blocks, each bold where it was', () {
      final d = doc([('make it bold now', '[{"kind":"bold","start":5,"end":12}]')]);
      final c = d.split(0, 8);
      expect(c, const Caret(1, 0));
      expect([for (final x in d.blocks) x.text], ['make it ', 'bold now']);
      expect(on(d.blocks[0].marked), ['bold:it ']);
      expect(on(d.blocks[1].marked), ['bold:bold']);
      // Backspace joins them, and the two marks are one again.
      d.join(1);
      expect(d.blocks.single.text, 'make it bold now');
      expect(on(d.blocks.single.marked), ['bold:it bold']);
    });

    test('typing and pasting move the marks; a plain paste brings no marks of its own', () {
      final d = doc([('abc', '[{"kind":"italic","start":0,"end":3}]')]);
      d.setText(0, 'xabc');
      expect(on(d.blocks[0].marked), ['italic:abc']);
      d.paste(0, 4, 4, 'one\ntwo');
      expect([for (final x in d.blocks) x.text], ['xabcone', 'two']);
      expect(on(d.blocks[0].marked), ['italic:abc']);
      expect(d.blocks[1].marks, isNull);
    });

    test('lines copied inside KeepFlow keep their kinds and marks, and fit under the line above', () {
      final d = doc([('', null)]);
      final pasted = [
        DocLine(MarkedText('Trip').add(b, 0, 4), kind: BlockKind.h1),
        DocLine(MarkedText('socks'), kind: BlockKind.bullet, indent: 2),
        DocLine(MarkedText('pack'), kind: BlockKind.check, indent: 1, checked: true),
      ];
      final m = MarkedText.joinLines([for (final l in pasted) l.text]);
      d.splitMarked(0, m, m.text.length, styles: pasted);
      expect([for (final x in d.blocks) (x.kind, x.indent, x.checked, x.text)], [
        (BlockKind.h1, 0, false, 'Trip'),
        (BlockKind.bullet, 0, false, 'socks'),
        (BlockKind.check, 0, true, 'pack'),
      ]);
      expect(on(d.blocks[0].marked), ['bold:Trip']);
    });

    test('Enter on a heading: words after it stay a heading, an empty new line is text', () {
      final d = doc([('Title', null)]);
      d.setKind(0, BlockKind.h1);
      d.split(0, 5);
      expect([for (final x in d.blocks) x.kind], [BlockKind.h1, BlockKind.text]);
      d.split(0, 2);
      expect([for (final x in d.blocks) (x.kind, x.text)], [
        (BlockKind.h1, 'Ti'),
        (BlockKind.h1, 'tle'),
        (BlockKind.text, ''),
      ]);
    });
  });

  group('whole lines', () {
    test('typed at the start of a line: # and ## for headings, - or * for a bullet, 1. for a numbered line', () {
      final d = doc([('', null), ('', null), ('', null), ('', null), ('', null), ('', null)]);
      expect(d.typed(0, '# Trip'), 2);
      expect(d.typed(1, '## Days'), 3);
      expect(d.typed(2, '- socks'), 2);
      expect(d.typed(3, '* shoes'), 2);
      expect(d.typed(4, '1. book'), 3);
      expect([for (final x in d.blocks) (x.kind, x.text)], [
        (BlockKind.h1, 'Trip'),
        (BlockKind.h2, 'Days'),
        (BlockKind.bullet, 'socks'),
        (BlockKind.bullet, 'shoes'),
        (BlockKind.number, 'book'),
        (BlockKind.text, ''),
      ]);
      // In a line that is not text, or typed again, nothing happens.
      expect(d.typed(2, '# socks'), 0);
      expect(d.blocks[2].text, '# socks');
      // Undo right after puts what was typed back as text, with its marks where they were.
      d.blocks[1].marks = '[{"kind":"bold","start":0,"end":4}]';
      d.untype(1, '## ');
      expect((d.blocks[1].kind, d.blocks[1].text), (BlockKind.text, '## Days'));
      expect(on(d.blocks[1].marked), ['bold:Days']);
      // "## " typed as "#", "##", "## " is a second heading, not a first.
      d.setText(5, '#');
      d.setText(5, '##');
      expect(d.typed(5, '## x'), 3);
      expect(d.blocks[5].kind, BlockKind.h2);
    });

    test('numbered lines count 1, 2, 3, start again after text, and count on their own at each depth', () {
      List<int> n(List<(String, int)> lines) => BlockKind.numbers(lines);
      const t = BlockKind.text;
      const num = BlockKind.number;
      const bul = BlockKind.bullet;
      expect(n([(num, 0), (num, 0), (num, 0)]), [1, 2, 3]);
      expect(n([(num, 0), (num, 0), (t, 0), (num, 0)]), [1, 2, 0, 1]);
      expect(n([(num, 0), (num, 1), (num, 1), (num, 0), (num, 1), (bul, 1), (num, 1)]), [1, 1, 2, 2, 1, 0, 1]);
      expect(n([(num, 0), (bul, 0), (num, 0)]), [1, 0, 1]);
      expect(n([(num, 0), (BlockKind.check, 1), (num, 0)]), [1, 0, 2]);
    });

    test('bullets and numbered lines indent like items, and Enter in an empty one steps out', () {
      final d = doc([('a', null), ('b', null), ('c', null)]);
      d.toggleKind([0, 1, 2], BlockKind.bullet);
      expect(() => d.indent(0, 1), throwsA(NoteDoc.notUnder));
      d.indent(1, 1);
      d.indent(2, 1);
      d.indent(2, 1);
      expect([for (final x in d.blocks) x.indent], [0, 1, 2]);
      expect(d.childrenEnd(0), 3);
      // Moving the first takes its children.
      d.insert(3, text: 'end');
      d.moveUnit(0, up: false);
      expect([for (final x in d.blocks) x.text], ['end', 'a', 'b', 'c']);
      // Turning them all into a bullet again turns them back into text, and text has no depth.
      d.toggleKind([1, 2, 3], BlockKind.bullet);
      expect([for (final x in d.blocks) (x.kind, x.indent)], [
        (BlockKind.text, 0),
        (BlockKind.text, 0),
        (BlockKind.text, 0),
        (BlockKind.text, 0),
      ]);
      final e = doc([('x', null), ('', null)]);
      e.toggleKind([0, 1], BlockKind.number);
      e.indent(1, 1);
      e.splitLines(1, '\n', 1);
      expect((e.blocks[1].kind, e.blocks[1].indent), (BlockKind.number, 0));
      e.splitLines(1, '\n', 1);
      expect(e.blocks[1].kind, BlockKind.text);
      expect(e.blocks.length, 2);
    });

    test('a list goes in only under its own kind of list, and Undo of a kind brings back the tick', () {
      final d = doc([('milk', null), ('oat', null), ('note', null)]);
      d.toggleItems([0, 1]);
      d.indent(1, 1);
      d.setKind(2, BlockKind.bullet);
      expect(() => d.indent(2, 1), throwsA(NoteDoc.notUnder));
      expect(d.childrenEnd(0), 2);
      d.tick(0);
      final was = DocLine.of(d.blocks[0]);
      // The parent item made a bullet: its item comes out from under it, and Undo puts the tick back.
      d.setKind(0, BlockKind.bullet);
      expect([for (final x in d.blocks) (x.kind, x.indent)], [
        (BlockKind.bullet, 0),
        (BlockKind.check, 0),
        (BlockKind.bullet, 0),
      ]);
      d.restoreLine(0, was);
      expect((d.blocks[0].kind, d.blocks[0].checked), (BlockKind.check, true));
    });
  });

  group('links written in words', () {
    test('http, https, www and an email are found, without the punctuation that ends a sentence', () {
      final found = findLinks('See https://example.com/a_(b). Or www.example.org, or me@mail.example.com!');
      expect([for (final l in found) l.url], [
        'https://example.com/a_(b)',
        'https://www.example.org',
        'mailto:me@mail.example.com',
      ]);
      expect(findLinks('no links here: 3.5 and a.b'), isEmpty);
    });

    test('an address typed for a link is kept only if it opens a web page, an email or a phone', () {
      expect(linkAddress('example.com/x'), 'https://example.com/x');
      expect(linkAddress('me@example.com'), 'mailto:me@example.com');
      expect(linkAddress('HTTP://example.com'), 'HTTP://example.com');
      expect(linkAddress('javascript:alert(1)'), isNull);
      expect(linkAddress('ftp://example.com'), isNull);
      expect(linkAddress('two words'), isNull);
      expect(linkAddress('+1 (555) 123-4567'), 'tel:+15551234567');
      expect(linkAddress('555.123.4567'), 'tel:5551234567');
      expect(linkAddress('192.168.1.10'), 'https://192.168.1.10');
      expect(openableLink('javascript:alert(1)'), isNull);
      expect(openableLink('https://example.com')?.host, 'example.com');
    });
  });

  group('writers', () {
    List<Block> blocks(List<(String, String, {String? marks, int indent, bool checked})> lines) => [
      for (final (k, l) in lines.indexed)
        Block(
          id: 'x$k',
          accountId: 'a1',
          noteId: 'n1',
          kind: l.$1,
          text: l.$2,
          marks: l.marks,
          indent: l.indent,
          checked: l.checked,
          position: k.toDouble(),
          createdAt: '2026-12-01T00:00:00.000Z',
          updatedAt: '2026-12-01T00:00:00.000Z',
        ),
    ];

    final every = blocks([
      (BlockKind.h1, 'Trip', marks: null, indent: 0, checked: false),
      (
        BlockKind.text,
        'Pack light and early',
        marks: '[{"kind":"bold","start":5,"end":11},{"kind":"italic","start":15,"end":20}]',
        indent: 0,
        checked: false,
      ),
      (BlockKind.h2, 'Lists', marks: null, indent: 0, checked: false),
      (BlockKind.check, 'tickets', marks: null, indent: 0, checked: false),
      (BlockKind.check, 'passport', marks: null, indent: 1, checked: true),
      (BlockKind.bullet, 'socks', marks: null, indent: 0, checked: false),
      (BlockKind.bullet, 'wool', marks: null, indent: 1, checked: false),
      (BlockKind.number, 'first', marks: null, indent: 0, checked: false),
      (BlockKind.number, 'second', marks: null, indent: 0, checked: false),
      (BlockKind.number, 'inner', marks: null, indent: 1, checked: false),
      (BlockKind.number, 'third', marks: null, indent: 0, checked: false),
      (
        BlockKind.text,
        'See docs old',
        marks:
            '[{"kind":"underline","start":0,"end":3},{"kind":"link","start":4,"end":8,"url":"https://example.com/docs"},'
            '{"kind":"strike","start":9,"end":12}]',
        indent: 0,
        checked: false,
      ),
      (BlockKind.text, '', marks: null, indent: 0, checked: false),
      (BlockKind.text, 'Write to me@x.com or https://example.com/a_b', marks: null, indent: 0, checked: false),
      (BlockKind.text, '2 * 3 = 6 and [not a link]', marks: null, indent: 0, checked: false),
      (BlockKind.text, '- not a bullet', marks: null, indent: 0, checked: false),
    ]);

    test('a note with every kind as Markdown', () {
      expect(noteToMarkdown('Plan', every), '''# Plan

## Trip

Pack **light** and *early*

### Lists

- [ ] tickets
  - [x] passport
- socks
  - wool
1. first
2. second
   1. inner
3. third

<u>See</u> [docs](https://example.com/docs) ~~old~~

Write to me@x.com or https://example.com/a_b

2 \\* 3 = 6 and \\[not a link\\]

\\- not a bullet
''');
    });

    test('marks that overlap nest, and their spaces go outside them', () {
      Block line(String text, String marks) => blocks([(BlockKind.text, text, marks: marks, indent: 0, checked: false)]).single;
      expect(
        noteToMarkdown('', [line('a b c', '[{"kind":"bold","start":0,"end":3},{"kind":"italic","start":2,"end":5}]')]),
        '**a *b*** *c*\n',
      );
      expect(noteToMarkdown('', [line('bold ', '[{"kind":"bold","start":0,"end":5}]')]), '**bold**\n');
      expect(noteToMarkdown('', [line('C# #', '')]), 'C# #\n');
    });

    test('a note with every kind as plain text', () {
      expect(noteToPlainText('Plan', every), '''Plan

Trip
Pack light and early
Lists
[ ] tickets
  [x] passport
• socks
  • wool
1. first
2. second
  1. inner
3. third
See docs (https://example.com/docs) old

Write to me@x.com or https://example.com/a_b
2 * 3 = 6 and [not a link]
- not a bullet''');
      expect(noteToPlainText('', []), '');
      expect(noteToPlainText('Only a title', []), 'Only a title');
    });
  });
}
