# Phase 2: Notes

Goal: a person writes a note in a category, finds it again on every device, and can never
lose it by accident. After this phase the app is usable for plain notes.

Decisions 6, 8, 9, 10, 12, 13, 24 and 25 in `decisions.md` apply. The shape of a note is in
`rules.md`, "The data model". This phase writes only `text` blocks; checklists are Phase 3,
formatting Phase 4, and pictures, video and files Phase 8, and none will need a new column on
these two tables.

## 2.1 Tables

- `notes` and `note_blocks`, with every column the data model lists (so `category_id`,
  `kind`, `marks`, `checked` and `indent` are there from the start; `marks` is empty and
  `kind` is `text` for now). Local database version 2; migration `0002_notes.sql`; both
  synced.
- Policies mirror the shell's: members read, editors and owners write. A block's `note_id`
  must be a note of the same account, and a note's `category_id`, when set, a category of
  the same account.
- Indexes for the lists this phase reads a page at a time: a place's notes in their order,
  the archive and the trash.

## 2.2 The note as a document

The logic lives apart from the screens, in `lib/state/` (a `NoteDoc`: the title and the blocks
in order), so it can be tested without a screen:

- split a block at the cursor (Enter), join it to the one before (Backspace at its start),
  insert, remove, move;
- paste text of many lines as many blocks, in one step;
- positions: a new block takes a number between its neighbours, ties break by `id`, and
  numbers are spread again only when two neighbours come too close to fit one between;
- taking in a change from sync: other blocks update, the block being typed in is left alone
  until the cursor leaves it (rule 5), and a block changed on both sides keeps the later one
  (the other is kept for history in Phase 9; for now note it in `CHANGELOG.md` as open).

## 2.3 Writing

- A title line and the body. The body feels like one sheet of text: arrow keys and selection
  move across blocks, Enter and Backspace split and join them, the cursor never jumps.
- Saving is automatic, a moment after typing stops and whenever the note is left or the app
  goes to the background. A note with no title and no text is not kept.
- The top of an open note shows where it lives, as a path that is a link. Its foot shows
  "Edited" with the time, and who wrote it in a shared category.
- Limits (decision 8) are enforced with a plain message, never by cutting text silently.
- A viewer can read and copy, and sees no control that would fail.

## 2.4 Notes in a category

The screen of Phase 1 that shows a place gets that place's notes.

- Under the sub-category tiles, the category's own notes as cards: the title, then the first
  lines. Pinned notes first under "Pinned", then the others. Grid by default (two columns on
  a phone, more as the screen widens), with a list view one tap away, remembered. A category
  shows the notes that sit directly in it; those of its sub-categories are behind their
  tiles.
- **Pages** (decision 24): more than 100 notes are shown 100 to a page. Under the cards:
  Back, the page numbers (the first, the last and those around the present one), Next, and
  where the person is ("101 to 200 of 340"). The tiles show on page 1 only. The page is in
  the address (`?page=2`), so going back from a note, and a refresh, return to it. Notes are
  read from the database a page at a time, and the count comes from the database.
- **A tile's count**: the notes in that category and in everything under it, leaving out
  archived and trashed ones, worked out in the database for the whole screen at once.
- **New note**: the main button, apart from the plus (which adds categories). On a phone it
  is a clear button at the bottom; on desktop a "Take a note" line above the cards, plus
  Ctrl+N from anywhere. The note is made in the open category and the cursor is in it at
  once (rule 7). On Home the note goes to the category last written in ("My notes" at
  first), shown at the top of the note and changeable there before the first word.
- Opening a note: a full page on a phone. From 900 px the category stays and the note opens
  in a pane beside it; Esc closes it.
- **The search box** (decision 25) now finds notes too: typing shows the notes whose title
  or text has every word, in the open category and everything under it, each with its path.
  A chip beside the box says where it is looking, and one tap widens it to everywhere. On
  Home it looks everywhere. Results follow the same pages. Phase 6 replaces the matching
  with the real search and keeps the box.

## 2.5 What can be done to a note

- Pin and unpin. Colour (decision 10), in the editor and on the card.
- Move (decision 13): "Move to" shows the tree of the note's top category, and choosing a
  place puts the note there. Only its `category_id` changes. Moving to another top category
  is Phase 10.
- Archive and unarchive: an Archive page in the menu, with the archived notes of every
  category, each card marked with its path.
- Delete: to the Trash page in the menu, where each note shows the days it has left
  (decision 9). Restore, Delete forever, Empty trash (asked first). When the days run out
  the note is gone for good, as `rules.md` defines it, on every device.
- Archive and Delete show Undo for a few seconds.
- Archive and Trash follow the same pages as a category.
- Each action has a tooltip and, on desktop, a shortcut.

## 2.6 Deleting a category that holds notes

Phase 1 deletes a category into the trash before notes exist. With notes (decision 9):

- The question names how many sub-categories and notes go with it. For a top category that
  holds notes, the owner types its name to go on.
- The category goes to the trash whole. While it is there, nothing in it shows anywhere
  else: not in lists, counts, search or the archive. A note that reaches it later, from a
  device that was offline, is in the trash with it.
- The Trash page lists trashed categories above trashed notes, each with what is in it
  ("3 sub-categories, 42 notes") and the days left. Restore brings all of it back where it
  was, or directly in the top category when the one it sat in is gone. A category deleted
  in Phase 1 and still inside its 30 days is listed too.
- When the days run out, or on Delete forever, the category and everything in it are gone
  for good, as `rules.md` defines it.
- A note restored on its own from the trash returns to its category when that is still
  there, else to the nearest one above it that is.

## 2.7 With the shell

- Backup and restore include notes. Erase everything removes them.
- Help: a topic for notes, and one for the trash. Privacy policy: notes are kept on the
  device, and in the cloud once signed in.
- Pictures: a category (empty, with tiles and a few notes, with many notes on page 2), an
  open note, colours, Move to, Archive, Trash with a category in it, phone and desktop,
  light and dark.

## Acceptance criteria

- [x] A title and three lines typed, the app closed and opened: one note, three blocks, in
      order.
- [x] Enter after "Hello " in "Hello world" gives two blocks; Backspace at the start of the
      second joins them again with the cursor between the words.
- [x] 500 lines pasted become 500 blocks in under a second.
- [x] Leaving a note by any way (back, Esc, closing the tab, the app going to the background)
      loses nothing.
- [x] A note made inside "Work > Meetings" is there and nowhere else. Moved to "Work > Ideas"
      it is only there, on a second device too. The tile of "Work" counts it both times.
- [x] A category with 250 notes has three pages (100, 100 and 50), its pinned notes on page
      1, and "101 to 200 of 250" on page 2. A note opened from page 2 and closed returns to
      page 2.
- [x] The first page of a category with 5,000 notes opens as fast as that of one with 50,
      measured in a test on the device database.
- [x] Searching inside "Work" finds a note in "Work > Meetings" and not one in "My notes".
      Widened to everywhere, it finds both.
- [x] Two devices offline: one changes the first line, the other the third, and both add a
      line at the end. After sync both devices show all four changes in the same order.
- [x] A change arriving by sync while typing in another block of the same note does not move
      the cursor or drop a letter.
- [x] A deleted note shows 30 days left, can be restored with all its blocks, and after its
      days are over is gone on every device with its words blanked.
- [x] "Meetings", deleted with 12 notes and a sub-category, is in the Trash as one entry and
      none of its notes is found by search. Restored, the category, the sub-category and
      the 12 notes are back in place.
- [x] A note in Urdu types, shows and is found by the search box, right to left.
- [x] A viewer of a shared category reads notes and cannot change them.
- [x] Tests cover the document operations, positions, pages and counts, where the search box
      looks, the merge of two devices, the trash running out for a note and for a category,
      and the upgrade from version 1 with a backup made before it.
