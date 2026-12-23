# Decisions

Each decision is a choice the phases build on. A box is ticked when the user has approved it.
A phase that needs a decision whose box is empty asks the user first (`rules.md`, "How you
work", step 2). To change one, edit its text here before the phase that uses it is built, and
say so in the conversation.

Written on 2026-12-21 by the agent from what Google Keep is known to lack. The same day the
user set the shape of the app: categories shown like apps and nested as deep as wanted, notes
that hold video and files, numbered pages, and a search that knows where it is. Decisions 1,
13, 18, 24 and 25 say that shape and are approved. **The others are not approved yet.** The
user's own list of Keep's problems goes at the end of this file; each line there becomes a
decision or a change to a phase.

A number is a decision's name, not its place: 24 and 25 were added later and sit with the
decisions they belong to.

## The base

- [x] **1. Categories, shown like apps.** Home is a screen of tiles, like a phone's apps
  screen. Each tile is a category: an icon, a colour, its name and a count of its notes. The
  plus in the top bar adds a category; the person gives it a name, an icon from the app's set
  and a colour. Opening a category shows its sub-categories as the same kind of tiles, then
  its notes. Sub-categories are optional and go as deep as the person wants; the plus inside
  a category adds one there. A separate main button adds a note. Everyone starts with one
  category, "My notes", so a note always has somewhere to go. A top category (a tile on Home)
  is what is shared, whole, with everything under it, with a role for each person: owner, can
  edit, view only. A sub-category is not shared alone. Keep has one flat list, shares one
  note at a time and has no view-only role.
- [x] **2. No ads.** The ad code and the ads package are removed in Phase 1.
- [x] **3. A new Supabase project.** KeepFlow gets its own project and its own Google sign-in
  client, set up by the user from `docs/SUPABASE_SYNC.md`. Until its address and key are in
  the build, the app works fully on the device and hides Sign in.
- [x] **4. One branch, nothing published.** Phases are built on `main`. The web app and the
  APK are published only in the release phase.
- [x] **5. Packages a phase may add without asking again:** `image_picker`, `video_player` and
  `open_filex` (Phase 8), `share_plus` (Phase 10), `local_auth` (Phase 11), `archive`, `pdf`
  and `printing` (Phase 12). Added later with the user's yes: `crypto` (Phase 11, the hash of
  the PIN). Any other package is asked for first. No rich text editor
  package: the editor is the project's own (decision 7).

## Notes

- [x] **6. Blocks.** A note is a title and a list of blocks: text, heading, checklist item,
  bullet, numbered line, image, video, file. They mix in one note, and each sits where it is
  put. Keep makes a note either all text or all checklist, turning one into the other
  flattens it, and it puts every picture at the top.
- [x] **7. Formatting, the same everywhere.** Bold, italic, underline, strikethrough, two
  heading sizes, bullets, numbered lines and links, from a toolbar and from shortcuts
  (Ctrl+B and the rest), on the phone and on the web alike. What is typed is what shows: no
  visible marks. Keep's formatting came late and is not the same on every device.
- [x] **8. No small limits.** A note holds up to 2,000 blocks and a block up to 10,000
  characters. Categories are not counted and have no limit of depth. Keep stops a note near
  20,000 characters and at 50 labels.
- [x] **9. Trash for 30 days, archive forever.** A deleted note stays 30 days and shows the
  days left; Keep empties after 7. A deleted category goes to the trash whole, with every
  sub-category and note in it, for the same 30 days, and comes back whole. An archived note
  leaves its category's list and is still found by search.
- [x] **10. Colours.** Ten quiet colours of the app's own, each tuned for light and dark,
  used for notes and for category tiles. No background pictures.
- [x] **11. Checklists that do more.** Indent three levels (Keep: one). Ticking a parent ticks
  its children. For each note: ticked items stay in place, move to the bottom, or hide.
  Untick all and Delete ticked, each with Undo. Drag to reorder, or Alt+Up and Alt+Down.
- [x] **12. Two people, one note.** Each block syncs on its own, so two people editing
  different lines offline both keep their work, and two people ticking different items never
  undo each other. When both change the same block, the later one shows and the other is in
  the note's history (decision 16).

## Finding and ordering

- [x] **13. One place for a note.** A note lives in exactly one category and can be moved to
  another. There are no labels: the categories, as deep as wanted, do that work, and search
  finds the rest.
- [x] **14. Sort and view.** By hand, last edited, created, or title, chosen for each
  category, remembered. Grid or list, cards compact or roomy. A card shows when it was last
  edited. Keep orders by hand only.
- [x] **24. Pages of 100.** A list of notes longer than 100 (a category, search results,
  Archive, Trash) is shown in numbered pages of 100, with Next and Back and where the person
  is ("101 to 200 of 340"). Pinned notes come first, so they are on page 1. Category tiles
  are not paged.
- [x] **15. Search that finds it.** Every word of every note, checklist items, captions, file
  names and category names included; archived notes too, marked as such; the match shown in
  the result. Filters: colour, has a list, has a file, has a reminder, who wrote it. Find
  inside an open note with Ctrl+F. Where it looks is decision 25.
- [x] **25. Search knows where you are.** The search box is in the top bar of Home and of
  every category. Inside a category it looks in that category and everything under it, and
  says so; one tap widens it to everywhere. On Home it looks everywhere.
- [x] **16. History.** A note keeps its earlier versions: when, by whom, and what it said. Any
  version can be read, copied from or put back. Up to 50 versions a note, thinned as they age,
  kept one year. Undo and redo while editing, and after closing.

## Around a note

- [x] **17. Reminders.** Several on one note, and on a single checklist item. Repeats: daily,
  weekdays, weekly on chosen days, monthly, yearly, every N days. Snooze from the notice. A
  reminder is the person's own unless they set it "for everyone who shares this category".
  Place reminders are not built.
- [x] **18. Images, video and files.** A note can hold pictures, video and files of any type
  (a document, a spreadsheet, a PDF). Each is stored as binary: as a file on the device, so
  it works offline, and in a private storage bucket in the cloud once signed in, uploaded
  later when there is no connection. Nothing is kept as a data URL or inside a table row:
  that makes every file about a third bigger and slows sync and backup. One file is at most
  50 MB. Drawings and recording sound inside the app are not in this round.
- [x] **19. Sharing.** By top category, with roles (decision 1). A note can also be sent as
  text, or as a PDF, to any app. A public link to a note is not built.
- [x] **20. Lock.** The app can ask for the phone's fingerprint, face or PIN when opened, and
  a note can be marked private: its card shows the title only, and it opens after the same
  check. This guards the screen; it is not end to end encryption, and the help page says so.
- [x] **21. In and out.** Import from Google Keep (the Takeout file): notes, lists, colours,
  pinned, archived, dates and pictures; a Keep label becomes a sub-category. Export one note
  or everything as Markdown files in a zip, in folders that follow the categories, with
  pictures and files, and a note as PDF or print. Nothing is locked in.
- [x] **22. Links between notes, templates.** Typing `[[` links to another note, and a note
  shows what links to it. Any note can be kept as a template. Duplicate a note.
- [x] **23. Quick capture on Android.** Share text, a link or a picture from any app into
  KeepFlow; a long press on the app icon offers New note and New list. A home screen widget
  is left for a later round.

## The user's own list

Write here, in any words, what has bothered you in Google Keep. One line each is enough.

- (nothing yet)
