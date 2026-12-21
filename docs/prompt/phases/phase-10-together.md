# Phase 10: Working together

Goal: several top categories and several people feel natural: notes move between top
categories, and a shared one shows who did what without getting in the way.

Decisions 1, 12, 13 and 19 in `decisions.md` apply. Sharing a top category, roles and
invitations exist since the shell; this phase makes notes work well with them. `share_plus`
may be added.

## 10.1 All notes

- "All notes" in the menu: every note the person can open, from every category, in one list,
  each card marked with its path and its top category's colour. Sort, view and pages work as
  in a category.
- A new note made there goes to the category last written in, as on Home (Phase 2).

## 10.2 Moving and copying between top categories

- "Move to" and "Copy to" now offer every top category the person may edit, each with its
  tree, for one note or a selection.
- Inside one top category a move changes only where the note sits (Phase 2). Into another
  top category it writes the note there as new rows (the note, its blocks, its files, its
  history) and then removes the old ones, so the other category's members get it and the
  first one's lose it. The person's own reminders go with it; reminders for everyone are
  dropped, with a warning.
- A sub-category can be moved into another top category the same way, with every
  sub-category and note under it.
- Until the files have been copied in the cloud the move is shown as "moving" and can be
  finished later; it never leaves a note in both places or in neither.
- Undo for a move, for a few seconds.

## 10.3 Seeing other people

- In a shared category a card shows who edited it last, as a small round initial, and the
  note's foot says "Edited by Sara, 3:40 PM".
- When another person's change arrives in the open note, the changed line is tinted for a
  moment. The cursor does not move (rule 5).
- New since the last look: notes changed by others carry a dot until opened, and so does
  the tile of a category that holds one, up to the tile on Home.

## 10.4 Notices

- "Sara changed a note in Family" through the shell's push function, where the user has set
  Firebase up; nothing fails without it. The push carries the top category's name and the
  person's name only, never a title or a word of a note (rule 10).
- Per top category: notices on or off.

## 10.5 Sending a note out

- "Send": the note as plain text to any app, through the phone's share sheet; on the web,
  the browser's share where it exists, else Copy. Phase 4's writers are used.
- "Send a copy to a member" is not needed: they already have it.

## 10.6 Roles, checked

- A viewer: reads, copies, searches, sets their own reminders, sends; no control that would
  fail anywhere in the app. Go through every screen as a viewer.
- An editor adds, renames, moves and deletes sub-categories and notes, and cannot rename or
  delete the top category or change its members.
- Leaving a shared category removes it, its sub-categories and its notes from the device.
- The invitation text and the join page talk about categories and notes.

## Acceptance criteria

- [ ] "All notes" lists notes from three top categories, each with its path, and sort and
      pages work there.
- [ ] A note with a list, a picture, a file and a reminder of my own, moved to another top
      category, arrives whole; the members of the first no longer have it and those of the
      second do.
- [ ] A sub-category with two levels under it and 40 notes, moved to another top category,
      arrives with the same tree and the same notes.
- [ ] A move stopped halfway (the app closed) finishes on the next start, with each note in
      exactly one place.
- [ ] A push for a change holds no title and no text of the note.
- [ ] A change by another person tints the line and leaves my cursor where it was.
- [ ] As a viewer, no screen offers an action that fails.
- [ ] Tests cover the move and the copy (ids, order, the tree, reminders), the half done
      move, and what a push carries.
- [ ] Notes from earlier phases read exactly as before (rule 1).
