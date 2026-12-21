# Phase 6: Search

Goal: whatever was written is found in a moment, with the reason shown.

Decision 15 in `decisions.md` applies. This phase replaces the simple filter box of Phase 2.

## 6.1 What it searches

- Every note the person can open, in every notebook: titles, every block (checklist items
  included), label names. Archived notes are included and marked "Archived". Notes in the
  trash are left out unless "In trash" is chosen.
- Kept on the device only: nothing about a search is sent anywhere, and the search works
  offline. If it needs a table of its own to be fast, that table is not synced and is built
  again from the notes when missing.

## 6.2 How words match

- Several words: all must be in the note, in any order and in any blocks.
- `"in quotes"`: those words together. `-word`: notes without it.
- The start of a word matches ("gro" finds "groceries"). Capitals and accents do not matter.
  Urdu and Arabic match as written, with or without their vowel marks (rule 6).
- Order of results: a match in the title first, then by last edited.
- The parser and the matcher are plain functions, apart from the screens.

## 6.3 The results

- Results appear as the person types, without waiting for Enter.
- Each result is the note's card with the matching line shown and the match highlighted.
- Opening a result opens the note at the first match, with every match highlighted and
  "next" and "previous".
- Filters as chips, combined with the words or used alone: notebook, label, colour, has a
  list, pinned, archived, in trash, edited (today, this week, this month, a range), written
  by (in a shared notebook). "Has an image" and "has a reminder" appear once those phases are
  Done; leave a place for them.
- Recent searches, kept on the device, each removable, and Clear all.

## 6.4 Where it is

- A search box at the top of the home screen. Ctrl+K and `/` open it from anywhere on
  desktop. The menu search of the shell is folded in: the same box also offers the app's
  pages (Settings, Trash, a label).

## 6.5 Inside one note

- Ctrl+F on desktop, "Find in note" in the note's menu on a phone: matches highlighted, a
  count ("3 of 12"), next and previous.
- Replace and Replace all, for editors, with Undo. Formatting on the replaced words stays.

## Acceptance criteria

- [ ] A word that is only inside a ticked checklist item of an archived note is found, and
      the result says "Archived".
- [ ] `milk -almond "to buy"` finds notes with "milk" and the phrase "to buy" and without
      "almond".
- [ ] "resume" finds "résumé"; an Urdu word is found with and without its vowel marks.
- [ ] With 5,000 notes, results for a new letter show in under 100 ms in a test on the
      device database.
- [ ] Opening a result lands on the match, highlighted.
- [ ] A label chip alone, with no words, lists that label's notes in every notebook.
- [ ] Replace all changes 12 matches in a note, keeps their bold, and one Undo puts all 12
      back.
- [ ] Turning off the network changes nothing about search.
- [ ] Tests cover the parser, matching in several scripts, the order of results, the
      highlight ranges, replace, and the speed.
