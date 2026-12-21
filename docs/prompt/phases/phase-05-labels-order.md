# Phase 5: Labels and order

Goal: notes are put where they belong and shown in the order the person wants.

Decisions 13 and 14 in `decisions.md` apply.

## 5.1 Tables

- `labels`: `id`, `account_id`, `parent_id` (empty for a top label), `name`, `color`,
  `position`, and the usual stamps.
- `note_labels`: `id`, `account_id`, `note_id`, `label_id`. Its `id` is made from the note and
  the label (a version 5 UUID, the same in the app and in the database), so two devices
  giving a note the same label make one row, not two.
- Local version up by one; one migration; both synced; policies as on `notes`.

## 5.2 Labels

- Two levels (decision 13): a label may sit under a top label, never deeper. A name is unique
  among its siblings, whatever the capitals.
- In the menu, under Home: the notebook's labels as a tree. A tap shows that label's notes; a
  top label shows its own and its children's.
- Manage labels: add, rename, colour, move under another, reorder, delete. Deleting a label
  never deletes a note; it asks first when notes carry it.
- On a note: its labels as chips, in the editor and on the card. A picker with a search box
  that also offers "Create" for a name that does not exist.
- Typing `#` in a note offers labels as letters follow; choosing one puts the label on the
  note and takes the typed `#word` out of the text.

## 5.3 Order and view

- Sort (decision 14): by hand, last edited (`edited_at`), created, title. Chosen apart for
  the notebook's main list and for each label, and remembered on the device. Pinned notes
  stay on top in every order.
- By hand: drag a card. It is offered only while the order is "by hand".
- Title order ignores capitals, puts "Note 2" before "Note 10", and puts notes with no title
  last by their first line.
- View: grid or list; cards compact or roomy; the edited time on the card, on or off.
- Colour filter: a row of the colours in use; a tap keeps only that colour.

## 5.4 Many at once

- Long press on a phone, Ctrl+click and Shift+click on desktop, and "Select all" choose
  several notes. Then: pin, colour, label, archive, delete, with one Undo for the lot.

## 5.5 With the rest

- The filter box finds notes by label name. Backup carries labels.
- Help: a topic. Pictures: the label tree, a label's page, the picker, each view and density,
  many selected, phone and desktop, light and dark.

## Acceptance criteria

- [ ] "Work" holds "Meetings" and "Ideas"; a third level is refused.
- [ ] Two devices offline give the same note the same label: after sync it has it once.
- [ ] Deleting a label leaves every note it was on.
- [ ] Each order sorts as described, with pinned notes on top, and the choice for a label is
      kept apart from the notebook's.
- [ ] "Note 2" sorts before "Note 10".
- [ ] A card dragged between two others stays there after a restart and on a second device.
- [ ] Ten notes selected and deleted come back with one Undo.
- [ ] Typing `#gro` offers "Groceries"; choosing it labels the note and removes `#gro`.
- [ ] Tests cover the label id (app and database agree), the two level rule, every order, and
      the database upgrade.
- [ ] Notes from earlier phases read exactly as before (rule 1).
