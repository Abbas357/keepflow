import '../data/models/models.dart';
import 'note_doc.dart';

/// A template KeepFlow offers where there is none yet: a title and its lines, each a kind and its words.
class StarterTemplate {
  final String title;
  final String color;
  final List<(String kind, String words)> lines;

  const StarterTemplate(this.title, this.color, this.lines);

  DocSave save(String id, Place at, String Function() newId) {
    final now = isoNow();
    return DocSave(
      noteId: id,
      accountId: at.accountId!,
      categoryId: at.categoryId,
      title: title,
      blocks: [
        for (final (i, (kind, words)) in lines.indexed)
          Block(
            id: newId(),
            accountId: at.accountId!,
            noteId: id,
            kind: kind,
            text: words,
            position: i + 1,
            createdAt: now,
            updatedAt: now,
          ).toRow(),
      ],
    );
  }
}

const starterTemplates = [
  StarterTemplate('Shopping list', 'fern', [
    (BlockKind.h1, 'Fruit and vegetables'),
    (BlockKind.check, 'Apples'),
    (BlockKind.check, 'Tomatoes'),
    (BlockKind.check, 'Onions'),
    (BlockKind.h1, 'Fridge'),
    (BlockKind.check, 'Milk'),
    (BlockKind.check, 'Eggs'),
    (BlockKind.check, 'Butter'),
    (BlockKind.h1, 'Cupboard'),
    (BlockKind.check, 'Bread'),
    (BlockKind.check, 'Rice'),
    (BlockKind.check, 'Coffee'),
  ]),
  StarterTemplate('To do', 'lagoon', [
    (BlockKind.h1, 'Today'),
    (BlockKind.check, ''),
    (BlockKind.check, ''),
    (BlockKind.h1, 'This week'),
    (BlockKind.check, ''),
    (BlockKind.h1, 'Later'),
    (BlockKind.check, ''),
  ]),
  StarterTemplate('Meeting notes', 'iris', [
    (BlockKind.text, 'Date and place: '),
    (BlockKind.text, 'Who was there: '),
    (BlockKind.h1, 'To talk about'),
    (BlockKind.bullet, ''),
    (BlockKind.h1, 'What was decided'),
    (BlockKind.bullet, ''),
    (BlockKind.h1, 'Who does what'),
    (BlockKind.check, ''),
  ]),
  StarterTemplate('Packing list', 'amber', [
    (BlockKind.h1, 'Papers and money'),
    (BlockKind.check, 'Passport or ID'),
    (BlockKind.check, 'Tickets'),
    (BlockKind.check, 'Bank card'),
    (BlockKind.h1, 'Clothes'),
    (BlockKind.check, 'Shirts'),
    (BlockKind.check, 'Trousers'),
    (BlockKind.check, 'Socks and underwear'),
    (BlockKind.check, 'Something warm'),
    (BlockKind.h1, 'Wash bag'),
    (BlockKind.check, 'Toothbrush'),
    (BlockKind.check, 'Medicine'),
    (BlockKind.h1, 'Before leaving'),
    (BlockKind.check, 'Phone charger'),
    (BlockKind.check, 'Windows shut'),
    (BlockKind.check, 'Rubbish out'),
  ]),
];
