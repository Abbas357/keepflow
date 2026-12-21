# Decisions

Each decision is a choice the phases build on. A box is ticked when the user has approved it.
A phase that needs a decision whose box is empty asks the user first (`rules.md`, "How you
work", step 2). To change one, edit its text here before the phase that uses it is built, and
say so in the conversation.

Written on 2026-12-21 by the agent from what Google Keep is known to lack. **None is approved
yet.** The user's own list of Keep's problems goes at the end of this file; each line there
becomes a decision or a change to a phase.

## The base

- [ ] **1. Notebooks.** Notes live in notebooks. Everyone starts with one, "My notes", and can
  add more ("Home", "Work"). A notebook is shared whole, with a role for each person: owner,
  can edit, view only. Keep shares one note at a time and has no view-only role; here a
  shopping list shared with the family sits in a shared "Home" notebook, and a note is moved
  between notebooks in two taps. Sharing a single note is not built (decision 19).
- [ ] **2. No ads.** The ad code and the ads package are removed in Phase 1.
- [ ] **3. A new Supabase project.** KeepFlow gets its own project and its own Google sign-in
  client, set up by the user from `docs/SUPABASE_SYNC.md`. Until its address and key are in
  the build, the app works fully on the device and hides Sign in.
- [ ] **4. One branch, nothing published.** Phases are built on `main`. The web app and the
  APK are published only in the release phase.
- [ ] **5. Packages a phase may add without asking again:** `image_picker` (Phase 8),
  `share_plus` (Phase 10), `local_auth` (Phase 11), `archive`, `pdf` and `printing`
  (Phase 12). Any other package is asked for first. No rich text editor package: the editor
  is the project's own (decision 7).

## Notes

- [ ] **6. Blocks.** A note is a title and a list of blocks: text, heading, checklist item,
  bullet, numbered line, image. Text and checklist items mix in one note. Keep makes a note
  either all text or all checklist, and turning one into the other flattens it.
- [ ] **7. Formatting, the same everywhere.** Bold, italic, underline, strikethrough, two
  heading sizes, bullets, numbered lines and links, from a toolbar and from shortcuts
  (Ctrl+B and the rest), on the phone and on the web alike. What is typed is what shows: no
  visible marks. Keep's formatting came late and is not the same on every device.
- [ ] **8. No small limits.** A note holds up to 2,000 blocks and a block up to 10,000
  characters. Labels are not counted. Keep stops a note near 20,000 characters and at 50
  labels.
- [ ] **9. Trash for 30 days, archive forever.** A deleted note stays 30 days and shows the
  days left; Keep empties after 7. An archived note leaves the main list and is still found
  by search.
- [ ] **10. Colours.** Ten quiet note colours of the app's own, each tuned for light and
  dark. No background pictures.
- [ ] **11. Checklists that do more.** Indent three levels (Keep: one). Ticking a parent ticks
  its children. For each note: ticked items stay in place, move to the bottom, or hide.
  Untick all and Delete ticked, each with Undo. Drag to reorder, or Alt+Up and Alt+Down.
- [ ] **12. Two people, one note.** Each block syncs on its own, so two people editing
  different lines offline both keep their work, and two people ticking different items never
  undo each other. When both change the same block, the later one shows and the other is in
  the note's history (decision 16).

## Finding and ordering

- [ ] **13. Labels in two levels, with colours.** "Work" can hold "Meetings" and "Ideas".
  A note takes many labels. Keep's labels are one flat list with no colour.
- [ ] **14. Sort and view.** By hand, last edited, created, or title, chosen for each notebook
  and each label, remembered. Grid or list, cards compact or roomy. A card shows when it was
  last edited. Keep orders by hand only.
- [ ] **15. Search that finds it.** Every word of every note, checklist items and labels
  included; archived notes too, marked as such; the match shown in the result. Filters: label,
  colour, has a list, has an image, has a reminder, notebook, who wrote it. Find inside an
  open note with Ctrl+F.
- [ ] **16. History.** A note keeps its earlier versions: when, by whom, and what it said. Any
  version can be read, copied from or put back. Up to 50 versions a note, thinned as they age,
  kept one year. Undo and redo while editing, and after closing.

## Around a note

- [ ] **17. Reminders.** Several on one note, and on a single checklist item. Repeats: daily,
  weekdays, weekly on chosen days, monthly, yearly, every N days. Snooze from the notice. A
  reminder is the person's own unless they set it "for everyone in the notebook". Place
  reminders are not built.
- [ ] **18. Images anywhere.** A picture is a block: it sits where it is put, between lines,
  and can be moved. Keep puts every picture at the top. Pictures are made smaller before they
  are stored (longest side 2,048 px), work offline and upload later. Drawings and voice notes
  are not in this round.
- [ ] **19. Sharing.** By notebook, with roles (decision 1). A note can also be sent as text,
  or as a PDF, to any app. A public link to a note is not built.
- [ ] **20. Lock.** The app can ask for the phone's fingerprint, face or PIN when opened, and
  a note can be marked private: its card shows the title only, and it opens after the same
  check. This guards the screen; it is not end to end encryption, and the help page says so.
- [ ] **21. In and out.** Import from Google Keep (the Takeout file): notes, lists, labels,
  colours, pinned, archived, dates and pictures. Export one note or everything as Markdown
  files in a zip, with pictures, and a note as PDF or print. Nothing is locked in.
- [ ] **22. Links between notes, templates.** Typing `[[` links to another note, and a note
  shows what links to it. Any note can be kept as a template. Duplicate a note.
- [ ] **23. Quick capture on Android.** Share text, a link or a picture from any app into
  KeepFlow; a long press on the app icon offers New note and New list. A home screen widget
  is left for a later round.

## The user's own list

Write here, in any words, what has bothered you in Google Keep. One line each is enough.

- (nothing yet)
