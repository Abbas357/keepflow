import 'package:keepflow/core/utils/note_search.dart';
import 'package:flutter_test/flutter_test.dart';

List<String> notesOf(List<NoteMatch> m) => [for (final x in m) x.note];

void main() {
  // Most used first, then most recent, as the repository gives them.
  const notes = [
    'Fare to office',
    'Electricity bill',
    'Shop: milk and bread',
    'Buttermilk',
    'Milk',
    'Bill for shop rent',
  ];

  test('an empty query lists every note in the order given', () {
    expect(notesOf(matchNotes(notes, '')), notes);
    expect(notesOf(matchNotes(notes, '   ')), notes);
  });

  test('every typed word must be found, in any order, ignoring capitals', () {
    expect(notesOf(matchNotes(notes, 'milk shop')), ['Shop: milk and bread']);
    expect(notesOf(matchNotes(notes, 'SHOP Milk')), ['Shop: milk and bread']);
    expect(notesOf(matchNotes(notes, 'ele bil')), ['Electricity bill']);
    expect(matchNotes(notes, 'milk taxi'), isEmpty);
  });

  test('a word that starts a word ranks above one found inside a word', () {
    // "Buttermilk" is used more than "Milk", but only has "milk" inside a word.
    expect(notesOf(matchNotes(notes, 'milk')), ['Shop: milk and bread', 'Milk', 'Buttermilk']);
    expect(notesOf(matchNotes(notes, 'bil')), ['Electricity bill', 'Bill for shop rent']);
  });

  test('a note exactly equal to the query is left out', () {
    expect(notesOf(matchNotes(notes, 'Milk ')), isNot(contains('Milk')));
    expect(notesOf(matchNotes(notes, 'milk')), contains('Milk'));
  });

  test('bold parts prefer the start of a word and merge when they overlap', () {
    final m = matchNotes(['Shop: milk and bread'], 'milk sh mil').single;
    expect(m.bold, [(0, 2), (6, 10)]);
    expect(matchNotes(['Buttermilk'], 'milk').single.bold, [(6, 10)]);
  });
}
