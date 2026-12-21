# Phase 3: Checklists

Goal: a list and its notes live in one note, and two people can tick the same shopping list
at the same time without undoing each other.

Decisions 6, 11 and 12 in `decisions.md` apply. A checklist item is a block of kind `check`
(`rules.md`, "The data model"); the columns exist since Phase 2.

## 3.1 Items among text

- Any line can be a checklist item, and items sit between ordinary lines in the same note.
  A button in the editor and Ctrl+Shift+C turn the current line (or the selected lines) into
  items and back. Typing `[] ` or `[ ] ` at the start of a line does the same.
- "New list" beside "New note" starts a note whose first line is an item.
- Enter in an item makes the next item at the same depth. Enter in an empty item steps out
  one level, and at the top level turns it back into text. Backspace at the start of an item
  turns it into text first, then joins.
- Pasting many lines into an item makes many items.

## 3.2 Ticking

- Tap the box, or Ctrl+Enter. A ticked item is struck through and dimmed.
- Items can be ticked on the card, without opening the note. A card with items shows how
  many are done ("3 of 8").
- A tick is a change to that block's row only, so ticks made on two devices at once are all
  kept (decision 12).

## 3.3 Depth

- Indent with Tab and Shift+Tab, and with buttons on a phone: three levels below the top
  (decision 11). An item's children are the items under it that are indented further.
- Ticking a parent ticks its children. Unticking a child unticks the parents above it.
- Moving or deleting a parent takes its children with it.

## 3.4 Order

- Drag by a handle, or Alt+Up and Alt+Down, with its children.
- For each note, where ticked items go (`notes.checked_mode`, a new column): stay in place,
  move to the bottom of their group under a "Ticked" line that can be folded, or hide. This
  changes only how the list is shown; unticking puts an item back where it was.
- Untick all and Delete ticked, each with Undo.
- "Turn every line into an item" and "Turn items into text" for the whole note.

## 3.5 Tables

- `notes.checked_mode` (`stay`, `bottom`, `hide`; default `stay`): local version up by one,
  one migration that only adds the column.

## 3.6 With the rest

- The search box of Phase 2 finds text inside items.
- Help: a topic for lists. Pictures: a mixed note, three levels, each ticked mode, a card
  with progress, phone and desktop, light and dark.

## Acceptance criteria

- [x] One note holds a line of text, three items, a line of text and two more items, in that
      order, after a restart and on a second device.
- [x] Two devices offline tick different items of one list; after sync both ticks are there.
- [x] Ticking a parent ticks its two children; unticking one child unticks the parent.
- [x] With "move to the bottom", a ticked item shows under "Ticked", and unticked it returns
      to its old place.
- [x] Moving a parent with Alt+Down takes its children and keeps their depth.
- [x] Delete ticked removes them, and Undo brings every one back in place.
- [x] An item can be ticked on the card, and the card's count changes.
- [x] A fourth level of indent is refused.
- [x] Tests cover depth and parents, the three ways of showing ticked items, moving with
      children, ticks merged from two devices, and the database upgrade.
- [x] Notes written in Phase 2 read exactly as before (rule 1).
