# Phase 13: Links, templates, quick capture

Goal: the small things that save time every day: notes that point to each other, lists that
start half written, and a thought saved from any app in two taps.

Decisions 22 and 23 in `decisions.md` apply. No package is added: the Android parts are a few
lines of the project's own Kotlin in `MainActivity`, as the shell already has.

## 13.1 Links between notes

- Typing `[[` opens a picker of notes, narrowed as letters follow; choosing one puts a link
  there. It is a mark of kind note link in the block's `marks`, holding the note's id, and it
  always shows that note's present title.
- A tap opens the note; Back returns.
- "Linked from" at the foot of a note lists the notes that link to it.
- A link to a note the reader cannot open shows as "A note you cannot open"; to a note that
  is gone, as struck through text.
- Export writes a link as the other note's title; a KeepFlow export keeps it exact.

## 13.2 Templates

- `notes.template` (0 or 1), a new column: local version up by one, one migration that only
  adds it.
- "Keep as template" in a note's menu. A template leaves its category's list and lives on
  a Templates page.
- "New from template": beside New note (a long press on a phone, a small arrow on desktop).
  The new note is a copy with every tick cleared and today's date as edited.
- "Add starter templates" on an empty Templates page offers four: Shopping list, To do,
  Meeting notes, Packing list. Nothing is added without that tap.
- Duplicate, for any note.

## 13.3 Quick capture

- **Android, sharing in**: KeepFlow appears in the share sheet for text, links and pictures.
  A small sheet opens: the category (the one last written in, changeable), "new note" or
  "add to" a recent note, then Save, without opening the whole app. Shared text whose first
  line is short becomes the title.
- **Android, the app icon**: a long press offers New note and New list.
- **The web**: the installed web app declares the same two shortcuts and a share target in
  `manifest.json`, and `/?new=note` and `/?new=list` open straight into a new one.
- What is shared in is saved on the device first, like any note (rule 3).

## 13.4 Knowing the keys, knowing the note

- A Keyboard shortcuts page in Help, listing every shortcut of the app; `?` opens it on
  desktop when no text field has the cursor.
- "Note details" in a note's menu: made and edited, by whom, where it lives, counts of
  words, letters, items, pictures and files.

## 13.5 With the rest

- Help: topics for links, templates and capturing. Pictures: the link picker, "Linked
  from", Templates, the share sheet, the shortcuts page, phone and desktop, light and dark.

## Acceptance criteria

- [ ] A link to "Trip plan" still opens it, and shows its new name, after the note is
      renamed.
- [ ] "Linked from" on "Trip plan" lists the two notes that link to it.
- [ ] A note made from the Shopping list template has every item unticked, and the template
      is unchanged.
- [ ] Templates do not show in a category, in "All notes" or as search results unless
      Templates is chosen.
- [ ] Text shared from another Android app is saved as a note with the phone offline (the
      Kotlin and the reader of what arrives are in place and tested as far as a cloud
      session can; a real phone is the user's to try).
- [ ] `/?new=list` opens a new list with the cursor in the first item.
- [ ] `?` shows the shortcuts page, and every shortcut on it works.
- [ ] Tests cover links through a rename and a removal, "Linked from", a template copy, what
      shared text becomes, and the database upgrade.
- [ ] Notes from earlier phases read exactly as before (rule 1).
