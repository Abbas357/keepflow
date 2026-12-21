# Phase 2: Notes

Goal: a person writes a note, finds it again on every device, and can never lose it by
accident. After this phase the app is usable for plain notes.

Decisions 6, 8, 9, 10 and 12 in `decisions.md` apply. The shape of a note is in `rules.md`,
"The data model". This phase writes only `text` blocks; checklists are Phase 3 and
formatting Phase 4, and neither will need a new column.

## 2.1 Tables

- `notes` and `note_blocks`, with every column the data model lists (so `kind`, `marks`,
  `checked` and `indent` are there from the start; `marks` is empty and `kind` is `text` for
  now). Local database version 2; migration `0002_notes.sql`; both synced.
- Policies mirror the shell's: members read, editors and owners write. A block's `note_id`
  must be a note of the same notebook.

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
- The foot of an open note shows "Edited" with the time, and who wrote it in a shared
  notebook.
- Limits (decision 8) are enforced with a plain message, never by cutting text silently.
- A viewer can read and copy, and sees no control that would fail.

## 2.4 The home screen

- The open notebook's notes as cards: the title, then the first lines. Pinned notes first
  under "Pinned", then the others. Grid by default (two columns on a phone, more as the
  screen widens), with a list view one tap away, remembered.
- New note: one tap on a phone (a clear main button), and on desktop a "Take a note" line at
  the top plus Ctrl+N from anywhere. The cursor is in the note at once (rule 7).
- Opening a note: a full page on a phone. From 900 px the grid stays and the note opens in a
  pane beside it; Esc closes it.
- A simple filter box: typing narrows the cards to those whose title or text has the words.
  Phase 6 replaces it with the real search.
- Built lazily: 2,000 notes scroll smoothly.

## 2.5 What can be done to a note

- Pin and unpin. Colour (decision 10), in the editor and on the card.
- Archive and unarchive: an Archive page in the menu.
- Delete: to the Trash page in the menu, where each note shows the days it has left
  (decision 9). Restore, Delete forever, Empty trash (asked first). When the days run out
  the note is gone for good, as `rules.md` defines it, on every device.
- Archive and Delete show Undo for a few seconds.
- Each action has a tooltip and, on desktop, a shortcut.

## 2.6 With the shell

- Backup and restore include notes. Erase everything removes them.
- Help: a topic for notes. Privacy policy: notes are kept on the device, and in the cloud
  once signed in.
- Pictures: home (empty, a few notes, many notes), an open note, colours, Archive, Trash,
  phone and desktop, light and dark.

## Acceptance criteria

- [ ] A title and three lines typed, the app closed and opened: one note, three blocks, in
      order.
- [ ] Enter after "Hello " in "Hello world" gives two blocks; Backspace at the start of the
      second joins them again with the cursor between the words.
- [ ] 500 lines pasted become 500 blocks in under a second.
- [ ] Leaving a note by any way (back, Esc, closing the tab, the app going to the background)
      loses nothing.
- [ ] Two devices offline: one changes the first line, the other the third, and both add a
      line at the end. After sync both devices show all four changes in the same order.
- [ ] A change arriving by sync while typing in another block of the same note does not move
      the cursor or drop a letter.
- [ ] A deleted note shows 30 days left, can be restored with all its blocks, and after its
      days are over is gone on every device with its words blanked.
- [ ] A note in Urdu types, shows and filters correctly, right to left.
- [ ] A viewer of a shared notebook reads notes and cannot change them.
- [ ] Tests cover the document operations, positions, the merge of two devices, the trash
      running out, and the upgrade from version 1 with a backup made before it.
