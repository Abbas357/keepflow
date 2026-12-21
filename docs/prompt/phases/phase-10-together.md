# Phase 10: Working together

Goal: several notebooks and several people feel natural: notes move between notebooks, and a
shared notebook shows who did what without getting in the way.

Decisions 1, 12 and 19 in `decisions.md` apply. Sharing a notebook, roles and invitations
exist since the shell; this phase makes notes work well with them. `share_plus` may be added.

## 10.1 All notebooks

- The notebook switcher gets "All notebooks": every note the person can open, in one list,
  each card marked with its notebook's name and colour. Sort and view work as in a notebook.
- A notebook has a colour dot, chosen when it is made or later.
- A new note made in "All notebooks" goes to the notebook last written in, shown on the
  note, and changeable before the first word.

## 10.2 Moving and copying

- "Move to notebook" and "Copy to notebook", for one note or a selection, for someone who
  may edit both ends.
- A move writes the note into the other notebook as new rows (the note, its blocks, its
  pictures, its history) and then removes the old ones, so the other notebook's members get
  it and the first one's lose it. Labels go by name, made in the new notebook when missing.
  The person's own reminders go with it; reminders for everyone are dropped, with a warning.
- Until the pictures have been copied in the cloud the move is shown as "moving" and can be
  finished later; it never leaves a note in both places or in neither.
- Undo for a move, for a few seconds.

## 10.3 Seeing other people

- In a shared notebook a card shows who edited it last, as a small round initial, and the
  note's foot says "Edited by Sara, 3:40 PM".
- When another person's change arrives in the open note, the changed line is tinted for a
  moment. The cursor does not move (rule 5).
- New since the last look: notes changed by others carry a dot until opened.

## 10.4 Notices

- "Sara changed a note in Home" through the shell's push function, where the user has set
  Firebase up; nothing fails without it. The push carries the notebook's name and the
  person's name only, never a title or a word of a note (rule 10).
- Per notebook: notices on or off.

## 10.5 Sending a note out

- "Send": the note as plain text to any app, through the phone's share sheet; on the web,
  the browser's share where it exists, else Copy. Phase 4's writers are used.
- "Send a copy to a notebook member" is not needed: they already have it.

## 10.6 Roles, checked

- A viewer: reads, copies, searches, sets their own reminders, sends; no control that would
  fail anywhere in the app. Go through every screen as a viewer.
- An editor cannot rename or delete the notebook or change its members.
- Leaving a shared notebook removes its notes from the device.
- The invitation text and the join page talk about notebooks and notes.

## Acceptance criteria

- [ ] "All notebooks" lists notes from three notebooks, each marked, and search and sort
      work there.
- [ ] A note with a list, a picture, two labels and a reminder of my own, moved to another
      notebook, arrives whole; the members of the first no longer have it and those of the
      second do.
- [ ] A move stopped halfway (the app closed) finishes on the next start, with the note in
      exactly one notebook.
- [ ] A push for a change holds no title and no text of the note.
- [ ] A change by another person tints the line and leaves my cursor where it was.
- [ ] As a viewer, no screen offers an action that fails.
- [ ] Tests cover the move and the copy (ids, order, labels by name, reminders), the half
      done move, and what a push carries.
- [ ] Notes from earlier phases read exactly as before (rule 1).
