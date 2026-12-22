# Phase 5: Order and many at once

Goal: notes and categories are shown in the order the person wants, and many are handled in
one go.

Decisions 13, 14 and 24 in `decisions.md` apply. No synced table changes: `position` exists on
notes and on categories, and the choices of this phase are kept on the device.

## 5.1 Order of notes

- Sort (decision 14): by hand, last edited (`edited_at`), created, title. Chosen apart for
  each category, and for Archive, and remembered on the device. Pinned notes stay on top in
  every order.
- The order runs across the pages (decision 24): page 2 carries on where page 1 stopped, and
  the database does the sorting, a page at a time.
- By hand: drag a card, within its page. It is offered only while the order is "by hand".
  "Move to top" and "Move to bottom" in a card's menu reach across pages.
- Title order ignores capitals, puts "Note 2" before "Note 10", and puts notes with no title
  last by their first line. If that needs a key of its own to sort in the database, the key
  is kept on the device only, not synced, and built again from the notes when missing.

## 5.2 View

- Grid or list; cards compact or roomy; the edited time on the card, on or off.
- Colour filter: a row of the colours in use in the category; a tap keeps only that colour.
  The pages then count the notes that are left.

## 5.3 Many at once

- A long press on a phone, Ctrl+click and Shift+click on desktop choose several notes.
  "Select all" takes the page, and then offers "Select all 340 in this category".
- Then: pin, colour, move (to a place in the same top category), archive, delete, with one
  Undo for the lot.

## 5.4 Categories

- Tiles: by hand (Phase 1) or by name, chosen apart for Home and for each category.
- "Move to" for a sub-category: under another category of the same top category, or
  directly in the top category. Everything in it goes with it. It cannot go under itself or
  under one of its own.
- Two devices offline can still make a loop (A under B on one, B under A on the other). After
  sync the loop is broken at the category whose change is the later one (ties by `id`): it
  is put directly in the top category. Every device works out the same answer, and nothing
  is lost.
- In the menu, under Home: the categories as a tree that opens level by level, for going
  straight to a deep one. The open place is marked.
- "Details" in a category's menu: how many sub-categories and notes are in it and under it,
  when it was made, and who shares it.

## 5.5 With the rest

- Help: a topic. Pictures: each order, each view and density, the colour filter, many
  selected, Move to for a category, the tree in the menu, phone and desktop, light and dark.

## Acceptance criteria

- [x] Each order sorts as described across three pages, with pinned notes on top, and the
      choice for one category is kept apart from another's.
- [x] "Note 2" sorts before "Note 10".
- [x] A card dragged between two others stays there after a restart and on a second device.
- [x] "Move to top" on a note of page 3 puts it first on page 1.
- [x] Ten notes selected and deleted come back with one Undo. "Select all 340" and Move
      moves all 340.
- [x] "Meetings" moved under "Projects" takes its sub-categories and notes with it. Moving
      "A" under "A > B" is refused.
- [x] Two devices offline make a loop: after sync both show the same tree, and no category
      and no note is missing.
- [x] Tests cover every order across pages, the title key, the selection across pages,
      moving a category with what is under it, and the loop.
- [x] Notes from earlier phases read exactly as before (rule 1).
