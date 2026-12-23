# KeepFlow

Notes and lists that keep up with you. For Android and the web, in Flutter. It works offline,
and syncs through Supabase after Sign in with Google.

**Where it stands:** version 1.0.0, ready to be published. All 14 phases are done. What is left is
the owner's to do: `docs/RELEASE.md`.

## What it does now

- **Home is a screen of category tiles**, like a phone's apps screen. Each category has a
  name, an icon and a colour. The plus makes one; a tile opens it.
- **Categories nest as deep as you like.** Inside a category the plus adds a sub-category.
  The path ("Work > Meetings > Weekly") is at the top, each part a link; back goes up one
  level.
- **A tile's menu** (long press on a phone, right click or the small button on a computer):
  Rename, Icon and colour, Share, Move to, Details, Delete. Tiles are dragged to a new place,
  or kept by name (the three dots at the top, for Home and for each category apart). Move to
  puts a sub-category, with all that is under it, under any other category the person may write
  in, never under itself. Details counts what is in it and under it, and says when it
  was made and who shares it. Deleting asks first when there are sub-categories or notes,
  names how many, and Undo brings it all back. A top category that holds notes is deleted
  only after its owner types its name.
- **The menu holds the categories as a tree** under Home, opened down to where you are, for
  going straight to a deep one.
- **Notes** sit in a category under its tiles: a title and lines, saved by themselves as you
  type, with no Save button. New note on a phone, Take a note or Ctrl+N (Alt+N in a browser)
  on a computer. Cards in a grid or a list, pinned ones first, 100 to a page. From 900 px wide
  an open note sits beside the list; on a phone it has the page to itself. Each line takes
  the direction of its first letter, so Urdu and English mix.
- **Lists.** Any line can be an item with a box, among lines of text. New list (Ctrl+L, Alt+L
  in a browser), the box button, Ctrl+Shift+C or typing `[] ` makes items; Ctrl+Enter or a tap
  ticks one, in the note or on its card, which shows "3 of 8". Items go three levels deep
  (Tab and Shift+Tab, or buttons on a phone); ticking a parent ticks its children, and moving
  or removing it takes them along (drag by the handle, or Alt+Up and Alt+Down). Each note
  keeps its ticked items in place, at the bottom under a Ticked line that folds, or hidden.
  Untick all and Delete ticked come with Undo.
- **Formatting.** Bold, italic, underline, strikethrough and links inside a line; headings,
  bullets and numbered lines for whole lines, which nest with Tab like items and number by
  themselves. From a toolbar (at the top of a note on a computer, above the keyboard on a
  phone), from keys (Ctrl+B, I, U, Ctrl+Shift+X, Ctrl+K, Ctrl+Alt+1 and 2, Ctrl+Shift+8 and 7;
  Cmd on a Mac), or typed at the start of a line (`# `, `## `, `- `, `* `, `1. `, with Undo
  right after). What is typed is what shows, the same on a phone and on the web. Web
  addresses and emails are links at once; a tap opens one on a phone, Ctrl+click on a
  computer, and pointing at it shows its address with Open, Copy and Remove. Copy and paste
  inside KeepFlow keeps the formatting; Copy as Markdown and Copy as plain text are in a
  note's menu and a card's. Cards show the formatting in small.
- **Links between notes.** `[[` opens a list of notes, narrowed as you type. The link shows the
  title that note has now, a tap opens it and Back returns. "Linked from" at the foot of a note
  lists the notes that link to it.
- **Templates.** Keep as template moves a note out of its category's list and onto the Templates
  page. A long press on New note, or the small arrow beside Take a note, makes a new note from one,
  with every item unticked. Four starters come with one tap. Duplicate works on any note.
- **Quick capture.** On Android, share words, links or pictures into KeepFlow and save them in a new
  note or at the end of one, without opening the whole app. A long press on its icon has New note
  and New list. The installed web app has both, where the browser allows it.
- **Keyboard shortcuts** are all on one page: press `?`. **Note details** says when a note was made
  and edited, by whom, and what is in it.
- **A note's actions:** Pin, Colour, Move to and Copy to (any category the person may write in,
  other top categories too), Send (as plain text, to another app), Archive and Delete, with Undo
  for a move, an archive and a delete. A tile shows how many notes are in it and under it.
- **Order and view.** Notes go by hand, last edited, date created or title (Note 2 before
  Note 10, capitals ignored), chosen for each category and for the Archive, pinned ones always
  first. By hand, a card is dragged among the others (hold it on a phone), and Move to top
  and Move to bottom reach across pages. The View button picks grid or list, roomy or compact
  cards, and the edited time on cards. A row of colour dots keeps only the notes of one
  colour.
- **Many notes at once.** A long press on a phone, Ctrl+click or Shift+click on a computer
  chooses notes; Ctrl+A takes the page, and then "Select all 340 in this category". Pin,
  Colour, Move to, Copy to, Archive and Delete act on all of them, with one Undo.
- **All notes**, in the menu: every note from every category in one list, each card with its path
  and its top category's colour.
- **Reminders.** A note, or one item of a list, comes back at a time: once, or every day,
  weekday, chosen days of the week, month, year, or every few days or weeks. One's own, or for
  everyone who shares the category. Done, Snooze and a tap to the line from the notice; a
  Reminders page with overdue, today, coming up and done. On Android they ring with the app
  closed and offline; on the web while it is open.
- **Pictures, videos and files**, up to 50 MB each, sit between the lines of a note where they
  were put, with a caption. From the paperclip (camera, gallery, any file; Alt+I on a computer),
  and in a browser by paste or drop. Pictures are made smaller and lose their place data; videos
  and files stay exactly as they are. They work offline and upload by themselves later. A viewer
  with zoom and swipe, video in the app, other files in the device's own app. Cards show the
  first picture; Settings shows the room they take and frees it.
- **Undo and History.** While writing, Ctrl+Z and Ctrl+Y (or the two arrows on a phone's
  toolbar) take back and make again one step at a time: a run of typing, Enter, a join, a
  move, a tick, a style, a removed line, Delete ticked. What came from another device is never
  undone. After a note is closed, History (its menu, or Alt+H) lists what it said before each
  change, with when and whose change it was; a version opens read only with what changed since
  marked, down to the words, and can be copied or put back. When two devices change the same
  line offline, the later one shows and the other is in History, marked Conflict. Up to 50
  versions a note: all of the last day, one a day for a month, one a week for a year.
- **Working together.** In a shared category a card shows the initial of who edited it last, and
  the open note says "Edited by Sara, 3:40 PM". A line another person changes is tinted for a
  moment while the cursor stays where it is. A dot marks notes others changed until they are
  opened, on the tiles above them too, up to Home. Notices of changes go on or off for each top
  category. A viewer reads, searches, copies, sends and sets reminders of their own; anyone but
  the owner can leave.
- **Activity.** A shared category lists who made, changed, moved, archived, deleted or restored
  which note or sub-category, and when. Names and titles only, never a note's words.
- **Lock and private notes.** KeepFlow can lock when you leave it, at once or after 1, 5 or 15
  minutes: on a phone with its own fingerprint, face or screen lock, elsewhere with a PIN. A
  private note shows only its title and a lock until the same check is passed. It guards the
  screen and is not encryption.
- **Archive and Trash** pages in the menu. A deleted note or category waits in the trash for
  30 days, then is gone for good on every device. Restore puts it back where it was, or in the
  nearest place above it that is still there.
- **Search** in the top bar finds categories by name and notes that have every word typed,
  archived ones too, where you are and everything under it, or everywhere. `"to buy"` finds
  words together and `-milk` leaves a word out; capitals, accents and Urdu vowel marks do not
  matter. Matches are marked, on the card and in the opened note. Chips narrow by colour, list,
  pinned, archived, trash, when edited and who wrote it. It works offline, on the device alone.
- **Find and replace** inside a note (Ctrl+F, Ctrl+H, or More on a phone), with Undo.
- **Sharing:** a top category is shared, with everything in it, by Gmail address or QR code,
  as Can edit or View only.
- **Import** from Google Keep (the zip Google Takeout gives), from Markdown and text files, and from
  a KeepFlow export. Labels become sub-categories, and notes keep their dates, ticks, colours, pins
  and pictures. A preview shows first what is in the file, and the same file twice adds nothing.
- **Export and print.** One note as Markdown, plain text or PDF, or on paper. The chosen notes, a
  category or everything as one zip: a Markdown file for each note in folders like the categories,
  its pictures and files beside it, and a file that lets KeepFlow take it all back exactly.
- **Backup and restore** to a file, notes included; **cloud sync** after Sign in with Google,
  each line of a note on its own, so two devices that change different lines keep both, and
  ticks made on two devices at once are all kept.
- Light and dark, phone and desktop layouts.

## Running it

| Command | What it does |
| --- | --- |
| `flutter pub get` | Fetches the packages. |
| `flutter analyze` | Checks the code. |
| `flutter test` | Runs the tests. |
| `flutter run -d web-server --web-port 8080 --no-web-resources-cdn` | Runs the web app on http://localhost:8080. |
| `flutter build web --release --no-web-resources-cdn` then `python tool/serve_web.py` | Builds the release web app and serves it on http://127.0.0.1:8080. |
| `dart tool/build.dart` | Builds the Android release APKs (needs `android/key.properties` and the keystore). |
| `dart tool/build.dart play` | Builds the bundle that Google Play takes (needs the same). |
| `dart tool/build.dart dev` | Builds KeepFlow Dev, which sits beside the released app. |

The Flutter version is the one in `.github/workflows/pages.yml`. In a Claude Code cloud
session, `bash tool/cloud_setup.sh` installs it.

**Sync is off until there is a Supabase project.** Without its address the app keeps
everything on the device and hides Sign in. To set one up and give its address and key to a
build, follow `docs/SUPABASE_SYNC.md`.

**Pictures of the screens**, for a look without a device:
`flutter test test/screenshots_test.dart --dart-define=SHOTS=<folder> --dart-define=FONTS=<flutter folder>/bin/cache/artifacts/material_fonts`.

**Icons** are made from `assets/brand/logo.svg`: draw it at 512 px into
`assets/brand/app_icon.png`, then `dart run tool/make_icons.dart`,
`dart run flutter_launcher_icons`, `dart run tool/inline_logo.dart` and
`dart run tool/make_privacy_html.dart`. The web icons and favicon come from `make_icons.dart`
only.

**Publishing** is step by step in `docs/RELEASE.md`. The Google Play texts, the data safety answers
and the pictures are in `docs/store/`. **Every push to `main` is published** to
https://abbas357.github.io/keepflow/ by the Pages workflow, which can also be started by hand.

## Building it

The plan is in `docs/prompt/`:

- `Prompt.md`: the main file, the list of phases and how to start one.
- `rules.md`: the rules every phase follows.
- `decisions.md`: the choices the phases build on.
- `CHANGELOG.md`: what each finished phase left for the next ones.
- `phases/`: one file per phase.

The roadmap is complete. A new wish becomes a new phase there first, and is built once it is
approved.
