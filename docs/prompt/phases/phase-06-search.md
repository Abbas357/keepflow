# Phase 6: Search

Goal: whatever was written is found in a moment, with the reason shown.

Decisions 15, 24 and 25 in `decisions.md` apply. This phase keeps the search box of Phases 1
and 2 and replaces what is behind it.

## 6.1 What it searches

- Every note the person can open: titles and every block (checklist items included).
  Archived notes are included and marked "Archived". Notes in the trash are left out unless
  "In trash" is chosen.
- Category names, at every depth: a category that matches is shown as its tile, above the
  notes, with its path.
- Kept on the device only: nothing about a search is sent anywhere, and the search works
  offline. If it needs a table of its own to be fast, that table is not synced and is built
  again from the notes when missing.

## 6.2 Where it looks

Decision 25.

- The box is in the top bar of Home and of every category. Ctrl+K and `/` put the cursor in
  it from anywhere on desktop.
- Inside a category it looks in that category and everything under it. A chip beside the
  box names the place ("In Work > Meetings"); one tap widens it to "Everywhere", and another
  narrows it again.
- On Home it looks everywhere.
- Every result shows its path, so a note found three levels down says where it lives.
- The menu search of the shell is folded in: the same box also offers the app's pages
  (Settings, Trash, Archive).

## 6.3 How words match

- Several words: all must be in the note, in any order and in any blocks.
- `"in quotes"`: those words together. `-word`: notes without it.
- The start of a word matches ("gro" finds "groceries"). Capitals and accents do not matter.
  Urdu and Arabic match as written, with or without their vowel marks (rule 6).
- Order of results: a match in the title first, then by last edited.
- The parser and the matcher are plain functions, apart from the screens.

## 6.4 The results

- Results appear as the person types, without waiting for Enter.
- Each result is the note's card with the matching line shown and the match highlighted.
- More than 100 results follow the pages of decision 24, with the count of all of them.
- Opening a result opens the note at the first match, with every match highlighted and
  "next" and "previous".
- Filters as chips, combined with the words or used alone: colour, has a list, pinned,
  archived, in trash, edited (today, this week, this month, a range), written by (in a
  shared category). "Has a file" and "has a reminder" appear once those phases are Done;
  leave a place for them.
- Recent searches, kept on the device, each removable, and Clear all.

## 6.5 Inside one note

- Ctrl+F on desktop, "Find in note" in the note's menu on a phone: matches highlighted, a
  count ("3 of 12"), next and previous.
- Replace and Replace all, for editors, with Undo. Formatting on the replaced words stays.

## Acceptance criteria

- [x] A word that is only inside a ticked checklist item of an archived note is found, and
      the result says "Archived".
- [x] `milk -almond "to buy"` finds notes with "milk" and the phrase "to buy" and without
      "almond".
- [x] "resume" finds "résumé"; an Urdu word is found with and without its vowel marks.
- [x] "milk" typed inside "Family > Shopping" finds the note in "Shopping" and the one in
      "Shopping > Weekly", and not the one in "Work". Widened to everywhere it finds all
      three, each with its path.
- [x] "meet" finds the category "Meetings" as a tile, and opening it goes there.
- [x] 250 results show as three pages with the count of all 250.
- [x] With 5,000 notes, results for a new letter show in under 100 ms in a test on the
      device database, inside a category and everywhere.
- [x] Opening a result lands on the match, highlighted.
- [x] A colour chip alone, with no words, lists the notes of that colour in the place the
      person is.
- [ ] Replace all changes 12 matches in a note, keeps their bold, and one Undo puts all 12
      back. (Done but for the bold: there is no formatting yet. Phase 4 finishes it.)
- [x] Turning off the network changes nothing about search.
- [x] Tests cover the parser, matching in several scripts, where it looks, the order of
      results, the highlight ranges, replace, and the speed.
