# Changelog

One short section per finished phase: what later phases can rely on, and what was left open. It
records only what still stands; the full story is in `git log`. Phase status is in `Prompt.md`.

## Before Phase 1 (2026-12-21)

The project began as Cash Flow's files at its commit `df87b43`, with no history. Not brought
over because they were never in git: `android/key.properties`, the release keystore and
`android/app/google-services.json`. KeepFlow needs its own. The Pages workflow runs only by
hand and builds with `--base-href /keepflow/`.

## Phase 1: The shell and categories (2026-12-21)

Cash Flow's account types, cash book, people, reports, PDF, charts and ads are gone. What is
left is KeepFlow's shell with Home as a screen of category tiles.

**Data.** `keepflow.db`, version 1 (`lib/data/db/app_database.dart`): `accounts` (top
categories, with `icon`, `color`, `trashed_at`), `account_members`, `categories`,
`sync_outbox`, `sync_meta`. The outbox triggers skip rows written while `sync_meta.applying`
is set. `accounts.sort_order` and `role` are the device's own and never queue a change.
`AppDatabase.baseTables` are the tables every cloud project has; a later phase's table goes
after them in `syncedTables` and waits on the device until its migration is run.

**Models** (`lib/data/models/models.dart`): `Account` (`sharedLook`), `Category`, `Place`
(`Place.home()`, `.top(id)`, `.sub(accountId, categoryId)`), `AccountRole`, `AccountMember`,
`MemberStatus`.

**The tree** (`lib/state/category_tree.dart`, plain code): `children(place)` in order,
`parentOf`, `path` (a list of `Crumb`), `name`, `under(place)` (everything below, trashed
branches left out), `search(place, query)` (`SearchHit.pathText` is "Work > Meetings"),
`nameTaken` (capitals ignored, `fold`), `maxName` 60, and positions: `between(before, after)`
and `moveTo(siblings, id, index)`, which changes only the moved row unless there is no room.

**State.** `AppRepository` (`lib/data/repositories/app_repository.dart`) holds the SQL:
top categories, sub-categories, members and invitations, backup (`backupTables`, `dump`,
`restore`) and `wipe`. `AppController` (`lib/state/app_controller.dart`) holds the tree and
the rules: `addCategory`, `editCategory` (both throw `NameProblem` with the words to show),
`moveCategory`, `trash` and `restore` (only the deleted row gets `trashed_at`),
`countUnder`, `canEdit(place)`, `canManage(accountId)`, `nearest(place)` (the closest place that
still exists, for a page whose category went away). A new person gets "My notes" (icon
`notes`, colour `fern`).

**Screens.**
- `lib/ui/home/place_page.dart`: one page for Home and every category. The top bar, the
  breadcrumb, search for the place, Esc and Alt+Up to go up, Ctrl+F and `/` to search.
- `lib/ui/home/category_grid.dart`: `CategoryGrid` of `TileData`, drag to reorder (long press
  on touch, plain drag with a mouse), `showTileMenu(context, place, at:)`, `deleteCategory`
  with Undo.
- `lib/ui/home/category_sheet.dart`: `showCategorySheet(context, parent:, editing:)`. It keeps
  an icon or colour name it does not know, so a newer app's choice survives an edit here.
- Addresses (`lib/core/routing/app_router.dart`): `Routes.place(place)`, `/c/<account>` and
  `/c/<account>/<category>`; an address whose category is gone goes to `nearest`.
- The look: `TileColors` (ten names: fern, lagoon, harbor, iris, plum, berry, ember, amber,
  olive, pebble; `known(name)` falls back), `context.tone` (`hairline`, `muted`, `canvas`,
  `swatch(name)`), `lib/core/category_icons.dart` (61 icons by name; `categoryIcon(name)`
  shows a folder for a name it does not know).
- Kept from the shell and reworded: the menu (Home; Manage: Sharing, Backup and restore; App:
  Settings, Help), menu search (pages and every category), the profile footer, Settings,
  Backup, Help and How to use, the sharing pages, the notifications page (invitations only),
  the welcome popup, Delete account, the privacy policy and its web page.

**Sync and services.** `CloudSync` (`lib/services/cloud_sync.dart`) syncs the three tables.
`sync()` called during a run now waits for one more round, so after `await sync()` what the
caller did is through. After uploading changes to a category shared with others it calls
`notify-changes` with `{account_ids}`. `Reminders(app, settings, sources)` takes a list of
`DueSource` and has none yet (Phase 7). `Notifier`'s channel is `shared_changes`. The install
count sends a random id, the country and the platform.

**Cloud.** `supabase/migrations/0001_shell.sql`: profiles (read only, written from the
sign-in), accounts, account_members, categories, account_invites (QR), push_devices,
installs; `account_role()`, invitations by email (`my_email()` is the address Google
verified, from `auth.users`), QR codes, `delete_my_account()`, `report_install` and
`delete_install`; row level security on every table; `touch_updated_at` with
`clock_timestamp`; realtime for the three synced tables. Two triggers of its own:
`keep_member` lets a device change only a member's role (or invite again someone who
declined), so a stale upload cannot undo an accept; `check_category_parent` refuses a parent
in another top category, either way round, and lets a child arrive before its parent.
`supabase/functions/notify-changes` pushes "<name> made changes in <category>", no more.

**The mark.** `assets/brand/logo.svg`: a green note sheet with a light folded corner and a
white leaf, on nothing (redrawn after the phase, at the user's request). Where a platform needs a
filled square (iOS, Android's adaptive background, macOS, the web's maskable icons) it sits on
white. The app icons, splash and web icons are made from it (`README.md`, "Icons");
`tool/make_icons.dart` alone makes the web icons and favicon.

**Tests** (30, plus the pictures): `categories_test` (the tree, names, moving, trash and
restore, backup at every depth), `sync_outbox_test` (the outbox), `cloud_sync_test` (two people against a fake cloud: upload,
invitation, a viewer refused, a second person sees the sub-categories, a push asked for),
`viewer_test`, `delete_account_test`, `install_report_test`, `privacy_policy_test`.
`screenshots_test` draws Home with one tile and with many, search, a tile's menu, the new
category sheet (and a name taken), a category, three levels deep, an empty one, the menu,
Sharing and a category's sharing page, notifications, Settings, Backup, Help, How to use, the
welcome popup and the logo, on phone and desktop, light and dark.

**Checked here.**
- `flutter analyze` clean; `flutter test` passes.
- `0001_shell.sql` on Postgres 16 with Supabase's parts stubbed: it ran twice, then 35
  checks as signed-in people passed: an owner, an editor and a viewer each do what they may
  and are refused the rest; a stranger sees and writes nothing; a parent in another category
  is refused both ways; a child arriving before its parent is fine; ids made by the app come
  back unchanged and ids made by the database have the same lower-case v4 form; a stale
  upload of a member changes only the role; a declined person can be invited again; a profile
  claiming someone else's address gets nothing; rows written in one statement get distinct
  stamps; the install count works signed out and cannot be read back; deleting an account
  takes what it owns. This was not the live project.
- `flutter build web --release --no-web-resources-cdn`: `main.dart.js` 3,453,986 bytes, down
  from 4,350,245 before the phase; all JavaScript 6,449,532 bytes, down from 7,633,438.
- In headless Chromium on the release build: add a category, open it, add a sub-category,
  open that, reload on its address, search "meet" from Home, drag a tile to first place and
  reload.

**Left open.**
- Moving a sub-category to another parent is not offered (Phase 5).
- No Supabase project exists yet, so nothing has run against a live one; `notify-changes` was
  not run or type-checked (no Deno here). Firebase is not set up.
- `cupertino_icons` was removed with nothing importing it; the web build warns that the
  Cupertino icon font is missing. Nothing in `lib` draws one.
- The device region lookup stays, for the install count, with `tool/make_zone_countries.py`.

## Phase 2: Notes (2026-12-21)

Notes of plain lines, kept in a category or on Home, with pin, colour, move, archive and a
trash for notes and categories. Decisions 6, 8 and 12 were approved at its start.

**Data.** `keepflow.db` is version 2. `AppDatabase._upgrade` adds `notes` (`category_id`
null on Home, `title`, `color`, `pinned`, `position`, `edited_at`, `archived_at`,
`trashed_at`, `created_by`) and `note_blocks` (`note_id`, `kind`, `text`, `marks`, `checked`,
`indent`, `position`), with their outbox triggers. `kind` is always `text` for now; `marks`
and `checked` wait for Phases 3 and 4. `openWith(factory, path, upTo:)` opens a database at
an older version, for the upgrade test. A note gone for good keeps its row with its words
blanked and `deleted_at` set, so it goes from every device. On the device, `updated_at` of a
note or a block is the device's stamp of the change, which the cloud keeps as `changed_at`
(see Sync).

**Models.** `Note` (`place`), `Block`, `BlockKind`, `NoteItem` (a note with its first lines),
`NotePage` (`size` 100, `pages`, `first`, `last`), and `stampAfter`, which gives a change a
stamp later than the one it replaces even when a clock is behind.

**Positions** (`lib/state/positions.dart`): reals with ties broken by id. `between`,
`insert(before, after, count)` (it renumbers only when there is no room) and `moveTo`. The
category tree uses it too.

**The document** (`lib/state/note_doc.dart`, plain code). `NoteDoc` holds a note's title and
blocks while it is open: `setTitle`, `setText`, `split`, `join`, `joinNext`, `insert`,
`remove`, `move`, `paste`, `splitLines`. A line keeps its id with its words: Enter puts the
text after the cursor in a new block below (at the start of a line, a new empty one above),
and a join takes away the empty line, or else the second. Limits: 2,000 blocks and 10,000
letters a block (`LimitProblem` holds the words to show). `takeSave` and `peekSave` give a
`DocSave` of what changed; `merge(note, rows, focused:)` takes a change from sync and leaves
the block being typed in alone until `leave(id)`. Both compare stamps: a row no later than
the copy here (this device's own change coming back) changes nothing.

**State.** `NoteRepository` (`lib/data/repositories/note_repository.dart`): `inPlace`,
`archived`, `trashed`, `search` (a page each), `counts` (one GROUP BY, summed over the tree by
the controller), `note`, `blocks`, `save`, `setPinned`, `setColor`, `moveTo`, `setArchived`,
`setTrashed`, `restore`, `purge`, and `trashDays` 30 with `daysLeft`. Notes under a trashed
category are left out of every list, count and search. Search folds capitals of ASCII
letters only. `AppController` adds `noteCount(place)`, `notesGoingWith`, `startNote` and
`isFresh` (a new note's id before it holds a word), `saveDoc`, the note actions, and the
trash: `trashedCategories`, `restoreCategory`, `deleteCategoryForever`, `emptyTrash` and
`purgeExpired` (run at start). A sub-category restored after its parent is gone goes to the
top of its category (`AppRepository.untrashCategory(id, toTop:)`). Settings keep
`notesAsList` and `noteDrafts`: what is typed waits there, a key per note
(`note_draft:<id>`), written on every change, until the database has it.
`AppController._replayDraft` writes each at the next start if the app closed first, and keeps
one it cannot read. `NoteRepository.save` writes nothing into a note gone for good.

**Screens.**
- `lib/ui/notes/note_editor.dart`: `NoteEditor`, one `TextField` per block. The field with the
  cursor goes with the cursor to its new block (`_carry`), so what is typed right after Enter
  never lands in another field. Enter and paste make blocks; Backspace and Delete at the edges join; arrows cross blocks; Shift+Up and
  Down at the edges and Ctrl+A twice select whole blocks. It saves 400 ms after typing stops,
  and on leaving, on dispose and when the app goes to the background. No Save button. Each
  line takes the direction of its first letter. Read only for a viewer and in the trash.
  Leaving a note emptied here puts it in the trash, with Undo; a note only opened is left as
  it is.
- `lib/ui/notes/note_frame.dart`: `NoteFrame`, the open note as a page below
  `Breakpoints.pane` (900) and as a pane beside the list from there. One tree either way: the
  list stays mounted under a note open on a phone, so it keeps its place.
- `lib/ui/notes/note_card.dart`: `NoteCard`, `NoteCards` (Pinned and Others, grid or list),
  `Pager` ("101 to 200 of 250") and `PagedNotes` (says so when the notes cannot be read).
- `lib/ui/notes/note_actions.dart`: `showNoteMenu`, `pickColour`, `pickPlace`, `NoteKeys`
  (Alt+P, Alt+C, Alt+M, Alt+A, Alt+Delete, Esc), `confirmByName`, `plural`.
- `lib/ui/notes/new_note.dart`: `startNote`, and `NewNoteKeys` (Alt+N on the web, Ctrl+N
  elsewhere).
- `lib/ui/notes/archive_page.dart` and `trash_page.dart`: `/archive` and `/trash`. A deleted
  category is one entry in the Trash with what went with it.
- `PlacePage` takes `?page=` and `?note=` (`Routes.place(p, page:, note:)`; Home under
  `/archive` or `/trash` takes neither), shows "Take a
  note" on wide screens and a New note button on phones, tiles on page 1 only, and searches
  notes as well as categories. A tile shows its count of notes. Deleting a category with
  notes names what goes with it; a top category with notes asks for its name.
- `lib/core/utils/text_direction.dart`: `directionOf(text, fallback)`.

**Sync and cloud.** `syncedTables` adds `notes` and `note_blocks`. A table the cloud does not
have yet waits in the outbox, and each later table gets a realtime channel of its own.
`CloudSync._changeStamped` tables send their `updated_at` as `changed_at`, take `changed_at`
back as `updated_at`, and never let an older row replace a newer one here. Changes to notes
send no push (`_quiet`; Phase 10). `supabase/migrations/0002_notes.sql`: the two tables with
`changed_at`, row level security like categories, `check_note_category` and
`check_block_note` (same top category, a child may arrive first), `keep_later` (an upload
whose `changed_at` is older than the row's keeps the row), `touch_updated_at` on insert and
update (the cloud's clock, for downloads only), and realtime for both.

**Tests** (49, plus the pictures). New: `notes_test` (the document operations, a 500 line
paste, limits, Urdu, the merge of two devices, positions, pages and counts, 5,000 notes
against 50, where search looks, the trash running out for a note and for a category, a
sub-category restored after its parent is gone, the upgrade from version 1 with a backup made
before it, a line keeping its id, this device's own change coming back) and `editor_test`
(typing, the journal, a change from sync while typing). `cloud_sync_test` adds two devices
offline on one note, lines added with Enter, and a move reaching both, against a cloud whose
clock is a minute ahead. `viewer_test` opens a note read only and shows notes as a list. `sync_outbox_test`: a fresh database is version 2.
`screenshots_test` adds a category of notes, page 2, an open note, colours, move, search,
the archive and the trash. `test/settle.dart` lets the database answer in widget tests.

**Checked here.**
- `flutter analyze` clean; `flutter test` passes.
- `0002_notes.sql` on Postgres 16 after `0001_shell.sql`, with Supabase's parts stubbed: it
  ran twice, then 8 checks passed: a new row keeps the device's `changed_at` and gets the
  cloud's `updated_at`; a device an hour behind keeps its own next change, on a line and on
  the note; an editor's later change is kept; an older offline change loses and the row is
  stamped again; a viewer changes nothing; no line goes into another category's note; a
  stranger's note stays unseen. Not the live project.
- The `code-review` skill: 14 findings, all fixed (later-wins on the devices' stamps, a line
  keeping its id, drafts per note, a save timer that outlived its note, a note only opened
  sent to the trash, the path after Move, words written into a note gone for good, a hidden
  editor under Archive and Trash, the list losing its place, pushes on every note edit, a
  search too long for SQLite, the list view, an unreadable draft stopping the start).
- `flutter build web --release --no-web-resources-cdn`: `main.dart.js` 3,554,305 bytes, up
  from 3,453,986 after Phase 1.
- In headless Chromium on the release build: a title and three lines typed, reloaded, a line
  added and the tab reloaded at once (kept), Esc, Enter after "Hello " and Backspace (the
  cursor between the words), Urdu typed right to left and found by search, Alt+Delete to the
  Trash from a new note and from one opened again.

**Left open.**
- Later wins per row. Two changes to the same line keep only the later one, and a title
  changed on one device can lose to any change of that note on another, because the note's
  row carries both. The other version is kept from Phase 9.
- Later is judged by the devices' clocks: a device whose clock is far wrong can lose a change
  to an older one made elsewhere, or win over a newer one.
- No selection across blocks with the mouse; Shift+arrows and Ctrl+A do it.
- A note that arrives by sync into a category already gone for good stays hidden.
- Alt shortcuts may clash with some keyboard layouts. Browsers keep Ctrl+N, so the web uses
  Alt+N.
- In headless Chromium with the screen reader mode on, the first click on the title of a new
  note did not place the cursor; a second click did. Without it, it works.
- The pictures cannot show Urdu (no Arabic font in the test); the browser check did.
- Not run on an Android device; the save on going to the background is untested there.

## Phase 3: Checklists (2026-12-21)

Checklist items among lines of text, ticked in the note or on its card, three levels deep,
moved with their children, and shown in place, at the bottom or hidden. Decision 11 was
approved as written at its start.

**Data.** `keepflow.db` is version 3: `AppDatabase._checklists` adds `notes.checked_mode`
(`TEXT NOT NULL DEFAULT 'stay'`). An item is a block of kind `check` with `checked` and
`indent` (0 to 3), columns there since Phase 2. `AppDatabase.laterColumns` names columns
added to a table that already syncs, with their defaults (see Sync).
`supabase/migrations/0003_checklists.sql` adds the column if it is not there, with a check on
the shape of the value only, so a later mode needs no migration, and reloads PostgREST's
schema.

**Models.** `CheckedMode` (`stay`, `bottom`, `hide`; `known()` reads anything else as
`stay`), `Note.checkedMode`, `BlockKind.check`, `BlockKind.maxIndent` (3),
`BlockKind.wordsOnly`, and `CardLine` (a card's line: text, kind, ticked, indent).
`NoteItem.lines` are `CardLine`s, and `NoteItem` adds `items` and `ticked`.

**The document** (`lib/state/note_doc.dart`). An item's children are the items under it
indented further: `childrenEnd`, `parentsOf`. `setKind`, `toggleItems`, `everyLineToItem`,
`itemsToText`, `typed` (`[] ` or `[ ] ` at the start of a line), `tick` (its children follow;
unticking unticks the items above it), `untickAll` and `tickAgain`, `indent` (throws
`tooDeep` past three levels and `notUnder` past one level under the line above), `moveUnit`
(Alt+Up and Alt+Down, with children), `moveUnitTo` (a drag, to a depth), `removeItem`,
`removeTicked` and `removeWhere` (each gives copies for Undo), `bringBack`, `tally`, and
`view(mode, folded:)`, the `ViewRow`s to show: in place; each list's open items, then a
"Ticked" row and its ticked items; or the open items only. Showing never changes the order of
the blocks, so an item unticked is back where it was. In Bottom and Hide, `indent` and
`moveUnit` go by the lines that show. `NoteDoc.fresh(list:)` starts with an item. Enter in an
empty item steps it out a level, then makes it text; `joinTo` joins two blocks that are not
next to each other. A tick, a move or an indent is not a word: only the items' rows are
written, and the note's row and `edited_at` stay as they were (decision 12). `merge` takes a
row for the line being typed in at once when its words and place are unchanged (a tick or
indent from elsewhere).

**State.** `NoteRepository`: cards get their first lines as `CardLine`s (Bottom and Hide
leave ticked items out) and their counts from one GROUP BY; `setCheckedMode`.
`AppController`: `startNote(list:)`, `startsAsList`, `tickItem`, `changeNote(id, change)` (a
change made on the note as the database has it), `wroteOutside` (an open editor takes such
rows in as it does sync's), `setCheckedMode`, and `openForTicks`/`closedForTicks`: a card
tick on the note that is open goes through its editor, so words typed and not yet written
stay.

**Screens.**
- `note_editor.dart`: lines come from the view rows. `_Line` has a drag handle, the box, and
  a remove button that shows on hover or focus; each level is 28 px in. `_TickedLine` is
  "Ticked 3", which folds that list's ticked items. A row of buttons under the note: box
  (Ctrl+Shift+C), Indent (Tab), Outdent (Shift+Tab), Move up (Alt+Up), Move down (Alt+Down),
  and the list menu (where ticked items go, Untick all, Delete ticked, Turn every line into an
  item, Turn items into text). Ctrl+Enter ticks. Backspace at the start of an item makes it
  text first. Arrows and joins follow the lines as they show. A selection of whole lines ends
  when what shows changes; deleting one takes the children of its items, with Undo. An Undo
  pressed after the note closed is made on the note as it is then.
- `note_card.dart`: `_CardItem` ticks without opening the note, for owners and editors and
  not in the trash. The foot shows "3 of 8". `NoteCards.onTick`.
- `place_page.dart`: "Take a note" has a New list button (`newListKey`: Ctrl+L, Alt+L on the
  web); on a phone a small New list button sits beside New note.
- Help: a Lists topic; Notes names New list; Search names items; a question on two people
  ticking one list.

**Sync.** On `PGRST204` or `42703` naming a column of `laterColumns`, rows holding its
default go up without it and the others stay in the outbox, read past with a `seq` cursor and
not counted in `pending`, until the column is asked about again (30 minutes, or the next
start). Nothing else fails.

**Tests** (63, plus the pictures). New: `checklists_test` (depth and parents, three levels at
most, ticks with children and parents, Enter and Backspace in items, `[] `, the shortcut,
pasting many lines, the three ways of showing ticked items with fold, Untick all and Delete
ticked with Undo, moving with children by key and by drag, moves and Tab in Bottom and Hide,
a mixed note after a restart and a tick on its card, the upgrade from version 2 with a backup
made before it). `cloud_sync_test` adds the mixed note on a second device, two devices
ticking different items offline, and a cloud without `checked_mode`. `screenshots_test` adds
the `lists` scene.

**Checked here.**
- `flutter analyze` clean; `flutter test` passes.
- `0003_checklists.sql` on Postgres 16 after `0001` and `0002` with Supabase's parts stubbed:
  it ran twice, then 11 checks passed: an existing note reads `stay`; the owner sets `bottom`;
  a new note with `hide`; a note sent without the column gets `stay`; an older change loses;
  a later unknown mode is kept; `Bottom!` is refused; an item at depth 3; a viewer reads but
  changes neither the note nor a tick; a stranger sees nothing; an older app's upload without
  the column keeps `bottom`. Not the live project.
- The `code-review` skill: 8 findings, all fixed (a selection over lines that stopped
  showing, the cursor sent to a hidden first line, moves and Tab past items that show
  elsewhere, children deleted with no Undo, held rows counted as changes to sync, a card tick
  dropping words typed in the open note, an Undo after closing writing an old copy, a tick
  from elsewhere hiding the line being typed in).
- Pictures (`lists` scene, phone and desktop, light and dark): the cards with progress, a
  mixed note, three levels, Bottom open and folded, the list menu, Hide, Stay, a new list.
- `flutter build web --release --no-web-resources-cdn`: `main.dart.js` 3,602,639 bytes, up
  from 3,554,305 after Phase 2.
- In headless Chromium on the release build: Alt+L, items typed with Enter, Tab, Ctrl+Enter,
  Enter out of an empty item into text, `[] Tea`, Alt+Up twice past text and an item, Move to
  the bottom from the menu, the card's preview and count, a reload, a tick on the card without
  opening the note, a tick on the card of the open note keeping words typed a moment before,
  and Enter in the title of a note in Hide landing on the first line that shows. No errors in
  the console.

**Left open.**
- Later wins per row: a tick on one device and new words in the same item on another keep
  only the later.
- In headless Chromium with the screen reader mode on, a mouse click on the New list button
  did not put the cursor in the first item; Alt+L, and Enter on the button, did. Without that
  mode the click works.
- Browsers may keep Ctrl+Shift+C for their own tools; the box button does the same.
- Which lists have their ticked items folded is not kept once the note closes.
- A drag scrolls the note near its edges only while the pointer moves.
- A card shows its first 8 lines (3 in the list view); items past them are ticked in the note.
- Not run on an Android device.

## Phase 4: Formatting (2026-12-21)

Bold, italic, underline, strikethrough and links inside a line; headings, bullets and numbered
lines for whole lines; a toolbar, keys and typed shortcuts; links that open; copy that keeps
the formatting, and Markdown and plain text out. Decision 7 was approved as written at its
start.

**Data.** Nothing new in either database: `keepflow.db` stays at version 3 and there is no
migration. New kinds `h1`, `h2`, `bullet`, `number` go in `note_blocks.kind`; styles go in
`note_blocks.marks`, a JSON list of `{kind, start, end, url?}`, with offsets in letters as
seen (graphemes, rule 6). `text` stays plain. Old notes have `marks` null and read as before.

**Logic, apart from screens.**
- `lib/state/marked_text.dart`: `Mark`, `MarkKind` and `MarkedText`, a line's words with its
  marks, always tidy (marks of one style that touch or overlap are one, sorted, cut to the
  line). `parse` and `json` (marks that cannot be read are left out; unknown kinds are kept),
  `add`, `remove`, `toggle`, `covers`, `over` (what typing at a point or over a selection
  takes), `replace(start, end, words, on:)`, `diff` and `edit` (the change between two texts,
  settled by the cursor when letters repeat), `slice`, `split`, `+`, `lines`, `joinLines`,
  `paint`. `findLinks` finds http, https, www and emails in words (no punctuation that ends
  a sentence); `linkAddress` keeps what a person typed as an address only for a web page,
  an email or a phone number; `openableLink` opens only http, https, mailto and tel.
- `lib/state/note_writers.dart`: `noteToMarkdown` and `noteToPlainText`, plain functions for
  Phases 10 and 12. Markdown: the title as `#`, `h1` as `##`, `h2` as `###`, lists nested by
  their content column, `- [ ]` for items, `<u>` for underline, `~~` for strikethrough,
  overlapping marks nested with their spaces outside, and the rest escaped.
- `models.dart`: `BlockKind.h1`, `h2`, `bullet`, `number`, `listed`, `heading` and `numbers`
  (1, 2, 3 by run and by depth, again after any other line). `CardLine.marks`.
- `note_doc.dart`: `DocLine` (a line's marked words, kind, depth and tick, for copy, paste
  and Undo); `shortcuts` (`[] `, `[ ] `, `# `, `## `, `- `, `* `, `1. `), applied only when
  the space is typed, not pasted, and `untype` for Undo; `setMarked`, `splitMarked` (Enter and
  paste, marks split and joined with the words, pasted lines keeping their kinds),
  `typedMarked`, `restoreLine`, `toggleKind`. Bullets and numbered lines indent, move and
  step out with Enter like items, three levels deep. A list nests only under its own kind:
  items under items, bullets and numbers under bullets and numbers (`DocBlock.holds`); a kind
  change brings lines that no longer fit out to where they do.

**Screens.**
- `marked_field.dart`: `MarkedController`, a field's controller that keeps the marks in step
  with every edit and draws them. What typing puts on is taken where the cursor is put down
  (inside a mark, or over all of a selection); a style switched on or off there holds while
  typing on. Typing at a mark's end goes on with it only while it is switched on. `LinkCard`
  (address, Open, Copy address, Remove link) and `askLink` (Add a link, Edit link).
- `note_editor.dart`: the toolbar is at the top of a note on a computer (it wraps when the
  pane is narrow) and above the keyboard on a phone (it scrolls): Bold, Italic, Underline,
  Strikethrough, Link, H1, H2, Bulleted list, Numbered list, Checkbox, Indent, Outdent, Move
  up, Move down and the list menu, each lit when on where the cursor is. Keys: Ctrl+B, I, U,
  Ctrl+Shift+X, Ctrl+K, Ctrl+Alt+1 and 2, Ctrl+Shift+8 and 7 (Cmd on a Mac), over the line
  or over chosen lines. Ctrl+Z right after a style, a kind or a typed shortcut takes it back;
  so does Backspace at the start of a line made by a shortcut. Headings are larger, bullets
  change shape by depth, numbers use figures of one width. Links: a tap opens on a touch screen,
  Ctrl+click with a mouse (a plain click puts the cursor), hover shows the card, a long press
  or right click adds Open, Copy address and Remove link to the field's menu. Copy and Cut
  (Ctrl+C, Ctrl+X, the menu) keep the marks and kinds for a paste (Ctrl+V or the menu's
  Paste) inside KeepFlow; anything else comes in plain. The note's More menu has Copy as
  Markdown and Copy as plain text.
- `app_shell.dart`: Ctrl+B (sidebar) and Ctrl+K (menu search) stand aside while the cursor is
  in a line of a note that can be changed (`NoteEditor.takes`); in the title they work.
- `note_card.dart` and `note_repository.dart`: cards show headings, bullets, numbers and
  marks in small, with links in the card's ink.
- `note_actions.dart`: `copyNoteAs`; a card's menu has Copy as Markdown and Copy as plain
  text, for viewers too.
- Help: a Formatting topic; Lists names the toolbar; Search notes Ctrl+K in a note.

**Fixed on the way** (found in the browser): the line the toolbar and Ctrl+B act on did not
follow the cursor to the new line after Enter, which in Phase 3 sent Indent and Move to the
line above; with the screen reader mode on, the first save took the cursor out of the line
(the hover card's `OverlayPortal`; it is now an `OverlayEntry` put in while it shows); a
letter typed right after the browser moved the cursor took the style of where the cursor had
been.

**Tests** (87, plus the pictures). New: `formatting_test` (23: every `MarkedText` operation,
Urdu and emoji, repeated letters, unreadable marks, the field's controller with a cursor the
browser moved, Enter and paste with marks, copied lines with kinds, Enter on a heading, every
typed shortcut with Undo, numbering, bullets and numbers with Tab and Enter, nesting by kind
with the tick back on Undo, links found and typed, both writers). `cloud_sync_test` adds
formatting and kinds reaching a second device. `screenshots_test` adds the `formatting`
scene.

**Checked here.**
- `flutter analyze` clean; `flutter test` passes.
- The `code-review` skill: 9 findings, all fixed (a typed letter taken for a paste, a tick
  lost on Undo of a kind, Ctrl+K and Ctrl+B dead in the title, bullets nesting under items,
  a pasted "- " turned into a bullet, a link put on the wrong letters after a sync while its
  box was open, lines left too deep below a paste, AltGr with a digit taken as a heading key
  on Windows, phone numbers refused as a link's address).
- Pictures (`formatting` scene, phone and desktop, light and dark): cards with formatting, a
  note with every kind, Bold lit while typing, the link box, the More menu.
- `flutter build web --release --no-web-resources-cdn`: `main.dart.js` 3,658,147 bytes, up
  from 3,602,639 after Phase 3.
- In headless Chromium on the release build: `## ` then Ctrl+Z back to `## `; Ctrl+B on a
  word, then typing after it (plain), inside it (bold), Ctrl+B off in the middle; bullets and
  numbers with Tab, Shift+Tab and Enter out of an empty one; Ctrl+K on words with an address;
  a pasted address showing as a link; Urdu with bold on one word; Copy as Markdown and as
  plain text of that note, both right; the hover card with its address; a plain click not
  opening, Ctrl+click opening a new tab; Ctrl+C and Ctrl+V of a line with a link keeping it;
  toolbar clicks keeping the cursor and selection; Ctrl+K in the title opening the menu
  search; at phone size, the toolbar at the bottom and a tap on an address opening it;
  typing across Enter with the screen reader mode on. No errors in the console.

**Left open.**
- Ctrl+Z in a line takes back the last style, kind or shortcut only; the field's own undo
  of words does not bring back marks that went with them. Phase 9 brings history and undo.
- On the web a right click shows the browser's menu, not the field's; a paste from that menu
  comes in plain. Pointing at a link still shows its card.
- Driven faster than a person types (a script), Shift+arrows right after plain arrows can
  start from where the cursor was a moment before: the browser moves the cursor for plain
  arrows and tells the app a moment later. At a person's pace it is right.
- Ctrl+Alt+1 and 2 do nothing with the right Alt key, which types letters on many
  keyboards; the left one works.
- Markdown puts underline as `<u>`, which not every reader shows.
- Not run on an Android device; the live Supabase project was not used.

## Phase 5: Order and many at once (2026-12-21)

Notes in the order a person wants across pages, dragged by hand, viewed as they like, and
handled many at once; categories by name, moved, explained, and in a tree in the menu.
Decision 14 was approved as written at its start. Built on the branch
`claude/charming-franklin-xu4vr1`, on top of Phase 4's branch; both are on `main` since
2026-12-22.

**Data.** `keepflow.db` goes to version 4 (`_order`): a device-only table `note_keys (note_id,
title_key)`, the key that sorts by title, with triggers that clear a note's key when its title
or any of its lines change or it goes; `ensureTitleKeys` builds the missing ones before a
title order is read. Indexes `idx_notes_edited` and `idx_notes_created` on shown notes. No
synced table changed and there is no Supabase migration: `position` already existed on notes
and categories. A backup made before the phase restores as it was (tested from version 3).

**Logic, apart from screens.**
- `note_order.dart`: `NoteSort` (by hand, last edited, date created, title, and last archived
  for the Archive) and `TileSort` (by hand, by name). `naturalKey` and `titleKey`: capitals
  ignored, runs of figures by their value (Arabic and Urdu figures too), titled notes first,
  then untitled by their first line, then empty ones. `compareNatural` for tiles by name.
- `note_repository.dart`: every order is sorted in SQL, a page at a time, pinned first, ties by
  id. `inPlace(sort:, colour:)` also returns the colours in use; `idsInPlace` and `idsArchived`
  (every id across the pages, for Select all). `placeNote` puts a note between its new
  neighbours with a real number, and renumbers only the run that has no room;
  `moveToEdge` (Move to top and bottom, across pages). `within`, `snapshot`, `setMany` and
  `putBack` for a change to many notes with one Undo.
- `category_tree.dart`: `loopBreaks`, the one rule every device uses to break a loop of
  parents (at the latest change, ties by id); the tree, its paths and its parents follow it.
- `app_controller.dart`: `_breakLoops` writes the break for top categories this person may
  edit, so it syncs. `moveCategoryInto` (refused into another top category, under itself or
  its own, or next to a name already there, as `MoveProblem`), `movesFor`, `tilesInOrder`,
  `details` (`CategoryDetails`). `placeNote`, `noteToEdge`, and `pinNotes`, `colorNotes`,
  `moveNotes` (inside one top category), `archiveNotes`, `trashNotes`, each returning a
  `ManyUndo` for `undoMany`; only notes this person may change are touched, and an open note
  takes the change in.
- `note_selection.dart`: `NoteSelection`, the chosen ids across pages with whether each is
  pinned: toggle, Shift range, add, `keepOnly` (notes gone from the list leave the choice).
- `settings_controller.dart`, on the device: the order of notes for each place and for the
  Archive, the order of tiles for each place, compact cards, the edited time on cards.

**Screens.**
- `many_notes.dart`: `NotesHeader` (how many, the order button, the View button), `ColourRow`
  (a dot for each colour in use; a tap keeps only that colour, Show all), `SelectAllOffer`
  ("Select all 340 in this category" once the page is chosen), `SelectionBar` (how many
  chosen, Select all on this page, Pin or Unpin, Colour, Move to, Archive or Unarchive,
  Delete; More for this note while one is chosen), and the actions with one Undo.
- `note_card.dart`: cards compact or roomy, the edited time at their foot, a ring to choose
  and a mark when chosen. Choosing: a long press on a phone, Ctrl+click and Shift+click on a
  computer, any tap once choosing. By hand, a card is dragged among those of its group
  (pinned or not) with a line where it will land: at once with a mouse, after a hold with a
  finger (a held card let go unmoved is chosen), so a swipe still scrolls on a tablet.
  `PagedNotes` keeps the last page on screen while only the order or the filter changes.
- `place_page.dart` and `archive_page.dart`: the header, the colour row and the choice, with
  Esc, Ctrl+A and Delete. Move to top and Move to bottom in a card's menu while the order is
  by hand. An open note among the chosen closes before they are deleted, archived or moved.
- Categories: the three dots at the top hold Categories by hand or by name (Home and each
  category apart), Move to and Details. A tile's menu adds Move to and Details (Details for
  viewers too). `category_details.dart`: the Move dialog and the Details dialog (where, sub-
  categories in it and under it, notes, made, shared with).
- `menu_tree.dart`: under Home in the menu, the categories as a tree that opens level by
  level, opened down to the place on screen, which is marked.
- Help: a topic "Order and many at once"; Notes, Arranging tiles and Renaming and deleting
  say where the new things are.

**Tests** (102, plus the pictures). New: `order_test` (13: the title key, every order across
three pages with pinned on top and each category apart, Note 2 before Note 10 and the colour
filter, a drag kept after a restart and at a page edge, the shortest renumbering, Move to top
from page 3, a choice across pages with ten deleted and one Undo and all 340 moved, notes
kept inside their top category and nothing for a viewer, Meetings moved under Projects with
what is in it and the refusals, the loop rule and a looped tree's paths, a loop in the
database repaired and queued, tiles by name, the version 3 to 4 upgrade with a backup).
`cloud_sync_test` adds a loop made on two devices (both show the same tree, nothing missing)
and a dragged card's place on a second device. `screenshots_test` adds the `order` scene.

**Checked here.**
- `flutter analyze` clean; `flutter test` passes.
- The `code-review` skill: 6 findings, all fixed (a viewer's looped tree could hang the app in
  its paths and the trash; notes hidden by the colour filter stayed chosen; a double click on
  Delete broke its Undo; on a tablet's browser a card's drag took the swipe from the list; the
  menu tree threw on an address not yet in the tree; an open note could be deleted many at
  once and still be edited).
- Pictures (`order` scene, phone and desktop, light and dark): each order and its menu, the
  View menu, compact grid and list, the edited time, the colour filter, notes chosen, Select
  all, a tile's menu, Move "Meetings" into, the category options, Details, the tree in the
  menu, Home by name, the Archive's orders. The other scenes still pass.
- `flutter build web --release --no-web-resources-cdn`: `main.dart.js` 3,716,450 bytes, up
  from 3,658,147 after Phase 4.
- In headless Chromium on the release build: by hand, title (untitled notes by their first
  line, Note 2 before Note 10, capitals ignored), last edited; a card dragged to the end kept
  after a reload; Ctrl+click two, Pin and one Undo; Ctrl+click and Shift+click a range, the
  Delete key and one Undo; a double click on Delete with the open note chosen (it closes, one
  snackbar, one Undo for both); sub-categories by name; Move to with the category's own
  under it not offered; the tree opened level by level to a deep one, marked; Details. At
  phone size a long press chooses and a tap adds; at tablet size with touch a swipe scrolls
  and a hold chooses. No errors in the console.

**Left open.**
- The Archive has no order by hand (Last archived instead) and is not split by pin.
- Grid or list, compact cards and the edited time are one choice for the device, not for each
  category. The colour filter is not in the address and is gone after leaving the category.
- Moving a category has no Undo; it can be moved back.
- Until an editor's device repairs a loop, a viewer sees the same tree, but notes in those
  categories are left out of search and the Archive.
- On a phone a long press now chooses a note; the note's own menu is under More in the bar.
- Search results cannot be chosen many at once yet. On a tablet in a browser, notes
  are chosen by a hold only while the order is by hand.
- Not run on an Android device; the live Supabase project was not used.

## Phase 6: Search (2026-12-22)

Built on `main` before Phases 4 and 5 had reached it; the three were joined on 2026-12-22 (the
end of this section). Decision 15 was approved as written at its start. The filters for files and reminders, and captions and file names, wait for their phases.

**Data.** `keepflow.db` is version 5: `note_search` (`note_id`, `title`, `words`) holds each
note's words folded, the title first and then one line per block. It is the device's own: not
synced, not in a backup, and no cloud migration goes with it. Triggers delete a note's row
when its words change, and `NoteRepository.fillSearch()` writes the missing ones, after the
first screen and before each search. **A change to the folding must empty `note_search` in an
upgrade**, or old rows keep the old folding.

**Plain code.**
- `lib/core/utils/fold.dart`: `foldWords(text)` (words with a space around each, signs as
  gaps) and `foldText(text)` (as typed, only folded). Both drop capitals, accents and Arabic
  and Hebrew vowel marks and give the place in the source of each letter. The accents table is
  written by `tool/make_fold_table.py`.
- `lib/state/search.dart`: `SearchQuery.parse` (`want`, `without`, `matches`, `ranges`), at
  most 32 words; `findIn(text, what)` for a literal find; `snippet`; `SearchFilter`.
- `NoteDoc.replace(found, by)` gives the swaps and `undoReplace(swaps)` takes them back.
  `MarkedText.replaceAll` gives the new words the marks that were on all of the old ones.

**State.** `NoteRepository.search(scope, query, filter:, edited:, page:)`: a match in the
title first, then the last edited; each result carries up to 3 matching lines.
`AppController.search`, `searchAsked`, `findAsked`, `sharedIn`, `writersIn`.
`SettingsController.recentSearches` (the last 10), wiped with everything else on the device.

**Screens.**
- `lib/ui/home/search_panel.dart`: the chips, category tiles, "Go to" pages, notes, recent
  searches. **Phases 7 and 8 add their chips in `_Chips`**, where a comment marks the place.
  A caption or a file name is found once `fillSearch` and the triggers take it in.
- `lib/ui/navigation/search_keys.dart`: `openSearch(context)`, Ctrl+K, `/` and Ctrl+F from
  anywhere. The menu search is gone: the search box offers the pages.
- `lib/ui/notes/find_bar.dart` and the find part of `note_editor.dart`: Ctrl+F, Ctrl+H, the
  More menu on a phone (Find in note, Replace, Move to).
- `lib/ui/widgets/found_text.dart`: `foundSpan` marks matches over any flat span, its bold and
  links kept; `FoundText` does it for a field, in `TitleText` and Phase 4's `MarkedController`.
  Colours: `context.tone.mark` and `markNow`.

**Tests.** `search_test` (the parser, matching in several scripts, marked ranges, find,
snippets, Edited, Replace all of 12 with Undo, where it looks, order, chips, a very long note,
the table kept in step, the upgrade from version 3 and from both version 4s, 250 results, the speed). `screenshots_test`
adds the `search` scene.

**Checked here.**
- `flutter analyze` clean; `flutter test` passes.
- 5,000 notes on this machine's SQLite: 35 to 62 ms on Home, 35 to 43 ms inside a category.
- The `code-review` skill: 6 findings, all fixed (an ended search coming back with a note,
  Replace all over several words, a note too long for one Android row, the path of a note not
  leaving the results, results blinking between letters, Ctrl+H ignoring the selected match).
- `flutter build web --release --no-web-resources-cdn`: `main.dart.js` 3,697,122 bytes, up
  from 3,602,639 after Phase 3.
- In headless Chromium on the release build, desktop and phone width, no errors in the
  console: phrases, a word left out, "resume" for "Résumé", Urdu without its vowel marks,
  opening a result by Enter and by click, next match, Replace and Replace all, Undo with the
  note open and closed, Esc step by step, the scope button, the Edited and Colour menus,
  "sett" and Enter for Settings, a search with the network off. This found Esc doing nothing
  after a click beside a search box; fixed.
- Pictures (`search`, `home`, `notes`, `lists` scenes; phone and desktop, light and dark).

**Left open.**
- The speed and a very long note were not tried on an Android device.
- Which place a search looked in is not kept with the recent searches.

**Joining Phases 4, 5 and 6 (2026-12-22).** Phase 5 and Phase 6 had each called their database
version 4. Phase 5 keeps 4 and search is 5; the step to 5 also makes Phase 5's tables where
they are missing, so a device that ran either build is put right. Ctrl+K adds a link in a line
of a note and goes to the search box anywhere else. A numbered line found by a search shows a
bullet on its card, since its number there would be wrong. Opening the search ends a choice of
many notes. Cards in results follow Compact cards and the edited time.
Checked after joining: `flutter analyze` clean and all 118 tests; the `home`, `notes`, `lists`,
`formatting`, `order` and `search` scenes; `main.dart.js` 3,813,084 bytes; in headless Chromium,
bold and numbered lines found and marked, Replace all on a bold word and its Undo, Ctrl+K in a
line and outside one, a choice of notes ended by a search, and the More menu at phone width. No
errors in the console.

## Phase 7: Reminders (2026-12-22)

**Data.** Version 6: `reminders`, after `baseTables`, so it waits for `0004_reminders.sql`. An
empty `user_id` is one for everyone; an empty `block_id` is the whole note. A repeat keeps its
time of day and zone (`clock`, `zone`) apart from `at`, so a skipped hour or another member's
time zone never moves it. A snooze of one for everyone is in settings, never in the row.

**Code later phases can use.**
- `lib/state/reminder_times.dart`: plain functions. `Repeat` (`parse`, `text`, `next`, `first`),
  `ReminderTime`, `comingAfter` and `lastRing` on a `Reminder`, `quickTimes`, `snoozeTimes`,
  `RingData` (what a notice carries). `lib/state/zones.dart`: `ZoneClock`; the zones' rules are
  loaded only when a reminder comes from another zone.
- `AppController`: `reminders`, `addReminder`, `changeReminder`, `removeReminder`,
  `doneReminder` (gives the row for `undoDone`), `snoozeReminder`, `canChangeReminder`,
  `canRemindAll`, `noticeOpened`.
- `lib/services/reminders.dart` works out what rings; `notifier.dart` shows it or hands it to
  Android. A button pressed with the app closed is kept until the app opens and acts on it.
- `lib/ui/reminders/`: `showReminders(context, note, blockId:, edit:)`, `ReminderChip`, `AtTime`,
  the page. `Routes.reminder(note, line)` opens a note at a line and marks it for a moment.
- Android: `RemindersBootReceiver.kt` keeps only the last missed time of each reminder after a
  restart. Web: `tool/web_cache_bust.dart` keeps the notices plugin's worker to this app.

**Tests.** `reminders_test`, and one in `cloud_sync_test` for own, everyone's and a cloud
without the table. `screenshots_test` adds the `reminders` scene.

**Checked here.**
- `flutter analyze` clean; `flutter test` passes (136).
- The migration on a scratch Postgres, run twice, with every role.
- The `code-review` skill: 12 findings, all fixed (repeats across time zones and a skipped
  hour, presses lost or counted late, rings doubled, hidden or piled up, a double tap, note
  words in a web address, the page turning red late, changing a removed one).
- The release build in headless Chromium: setting one, its ring with the clock moved on, a tap
  to the note, Done. `main.dart.js` 3,891,679 bytes, up from 3,813,084.
- `RemindersBootReceiver.kt` compiled and run against stand-ins for Android's classes.

**Left open.**
- Not tried on a real Android phone, nor built for one: this machine has no Android SDK.
- Android may show a notice a few minutes late (no exact alarm permission is asked for).
- Done or Snooze pressed with the app closed reaches other devices when the app next opens.
- A snooze of one for everyone stays on the device it was pressed on.

## Phase 8: Images, video and files (2026-12-22)

**Data.** Version 7: `note_files` (synced, after `baseTables`, waits for `0005_files.sql`), and
two tables of the device's own: `file_uploads` (the queue, with where a big upload was cut off)
and `files_let_go` (removed from this device, so not fetched again by itself). The bytes are never
in a row or a backup.

**Where the bytes are.** On phones and desktops the folder `note_files/` of the app's support
folder, left out of Android's own backup. On the web **IndexedDB** (`keepflow-files`), as Blobs;
the browser is asked to keep it for good with the first file. A copy of 512 px for cards beside
each picture.

**Code later phases can use.**
- `lib/state/file_rules.dart`: `FileRules`, every limit, path, type and safe name.
  `lib/state/upload_queue.dart`: the queue as plain code.
- `lib/services/files.dart`: `Files`. `prepareBytes` (makes a picture smaller), `keep` (row, then
  bytes; the caller then puts the block in the note), `fetch`, `read`, `address`, `letGo`, `room`.
  `StoredPicture` shows one. `FileStore` (`lib/data/files/`) and `FileCloud` have stand-ins in tests.
- `FileRepository` is `app.notes.files`: `ofNote` (by block id), `ofNotes` (for cards).
- `NoteDoc.insertAttached`, with `NoteDoc.above` and `below`; `DocBlock.isAttached`. Joining,
  splitting and changing the kind leave such a block whole.
- `noteToMarkdown` and `noteToPlainText` take the files, to name them.
- `lib/ui/notes/`: `FileBlock`, `FileViewer` (loaded as a part), `file_actions.dart` (open, save,
  send). `FileFilter` in search. `Routes.room`.

**New packages:** `image_picker`, `video_player`, `open_filex`, `share_plus` (asked for: Send needs
it); `image` moved to the main ones. Android asks for no new permission: the media ones
`open_filex` declares are stripped in the manifest.

**Tests.** `files_test`, one in `cloud_sync_test` (two people, 30 MB, an upload cut off) and one in
`delete_account_test`. `screenshots_test` adds the `files` scene.

**Checked here.**
- `flutter analyze` clean; `flutter test` passes (152).
- The migration on a scratch Postgres, run twice, as owner, editor, viewer, a stranger and signed
  out, against a stand-in for Supabase's storage tables: 38 checks.
- The `code-review` skill: 14 findings, all fixed (a failed account deletion losing files, files
  left behind, a stalled connection stopping uploads, where files go in while one types, cutting
  lines with a picture, a program under a disguised name, and others).
- The release build in headless Chromium: a picture, a video and a 30 MB file added, there after a
  reload, viewed, played, and downloaded byte for byte; paste, drop, 51 MB refused.
  `main.dart.js` 4,162,533 bytes, up from 3,891,679.

**Left open.**
- Not tried on a real Android phone, nor built for one: this machine has no Android SDK. So the
  camera, video, opening a file in another app and Send there are the user's to try.
- Not tried against the live Supabase: the storage rules, the bucket's limit, resumable uploads, and
  that a deleted account's app may still remove its files.
- Paste and drop work in browsers only, not yet in the installed desktop apps (asked: web for now).
- Windows and Linux have no video player here: a video opens in another app.
- A moving GIF becomes a still picture. HEIC goes in as an unchanged file, hidden data included,
  where the browser cannot read it; the app says so.
- With a screen reader on, Space and Esc do not reach a playing video; its buttons do.

## Phase 9: History and undo (2026-12-22)

Decision 16 was approved as written at its start.

**Data.** Version 8: `note_versions` and `activity`, both synced, after `baseTables`, waiting for
`0006_history.sql`. `activity` is not in the phase's own list of tables: the Activity page needs
to know who moved, archived or deleted something, which no other table says. It holds ids and a
verb, never a title or a note's words, and is written only for a category that is shared.
`sync_outbox` gets `base` and `base_text`: the stamp and the words a note or a line had when this
device first changed it since the cloud last had it.

**When a version is kept** (`NoteRepository.save`): before a note that was there is changed, at
the first change after it is opened (`sitting`), and then at most every ten minutes for one
person (`Keeping.apart`), a tick on a card included. Before a version is put back, always. The
version is the note as the database had it before the change. The phase says "when a note that
was changed is closed": the version is written at the first change instead, so a crash loses
nothing, and by the time the note is closed it is there.

**Code later phases can use.**
- `lib/state/versions.dart`, plain code: `VersionLine` (a line of a version, `encode` and
  `decode`), `NoteVersion`, `VersionReason` (`edit`, `restore`, `conflict`, `import`: Phase 12
  keeps a version with `import` before it writes over a note), `Keeping.thin` (decision 16),
  `lineChanges` and `wordChanges` (what differs between a version and the note).
- `VersionRepository` is `app.notes.versions`: `ofNote`, `find`, `keep(txn, ...)` (also thins),
  `rows` (whole rows however long), `thinAll`, `purge`. `ActivityRepository` is
  `app.notes.activity`: `log`, `page`, `sweep`; `Verb`.
- `AppController`: `saveDoc(s, sitting:)`, `putVersionBack(id)`, `keepLost`, `noteNow`,
  `filesOf(version)`, `namesIn(account)`, `activity`, `thinHistory` (after the first screen).
  Every note and sub-category action logs to `activity` when its category is shared.
- `NoteDoc`: `putBack(title, lines)`; `state`, `since(state)` and `apply(step, undo:)` with
  `UndoStep` and `UndoStack` (one person's steps in one sitting; each part of a line changes only
  if it is still as the step left it); `takeLost` (words that lost while they were typed);
  `shortcutIn` and `applyShortcut`. `DocBlock.kept` is a line's words at its stamp.
- `CloudSync._keepLosers`: before uploading, it reads the cloud's copy of each changed note and
  line. Another stamp than `base` means it was changed elsewhere too; the later one shows as
  before, and words the loser wrote are kept as a version with reason `conflict`. This closes
  the item Phases 2 and 3 left open. Versions go up and come down 20 at a time.
- Screens: `lib/ui/notes/history_page.dart` (a part, at `Routes.history(noteId)`, opened with
  `showHistory(context, note)`; it pops true when a version was put back) and
  `lib/ui/sharing/activity_page.dart` (a part, at `Routes.activity(accountId)`). `context.tone`
  has `added` and `removed`.
- The editor: every change goes through `_changed`, which records the step; a change from sync
  goes through `_merged`, which does not. The old one-line undo is gone.

**Tests.** `history_test` (12: when a version is kept, putting back and taking that back, a gone
file, a viewer, thinning, what changed, the undo steps, activity, the upgrade from version 7 with
a backup) and one in `cloud_sync_test` (two devices on one line both ways round, a cloud without
0006, a move against new words, a note deleted forever). `screenshots_test` adds the `history`
scene.

**Checked here.**
- `flutter analyze` clean; `flutter test` passes (165).
- `0006_history.sql` on Postgres 16 after `0001` to `0005`, with Supabase's parts stubbed: it ran
  twice, then 24 checks as an owner, an editor, a viewer, a stranger and signed out passed
  (written once, `made_by` set by the cloud, thinning blanks and stays blank, a note gone for
  good takes its versions and blanks late ones, another category's note refused, nobody deletes).
  The first try found a fault in the migration (one trigger function for two tables), fixed
  before it was committed. Not the live project.
- The `code-review` skill: 7 findings, all fixed (a conflict kept when no words were lost, and
  kept twice; a tick or a kind that differs shown as the same; versions of a note deleted forever
  left on other devices and in the cloud; a version kept for a note being deleted forever;
  Backspace bringing a typed shortcut back long after; 500 versions asked for in one request).
- Pictures (`history` scene, phone and desktop, light and dark): the toolbar with Undo and Redo,
  the note's menu, History, a version with its changes and plain, a conflict, the category's
  menu, Activity. The other scenes still pass.
- `flutter build web --release --no-web-resources-cdn`: `main.dart.js` 4,199,769 bytes, up from
  4,162,533.
- The release build in headless Chromium, desktop five times and phone width twice, no errors in
  the console: lines typed, Ctrl+Z and Ctrl+Y over typing, Enter and a join; Delete ticked, then
  Ctrl+Z (every item back in place), Ctrl+Y, Ctrl+Shift+Z; the toolbar's Undo and Redo; a note
  closed, opened and changed, its version in History with the words added since marked; Copy;
  Put this version back, its Undo, both in History; a reload.

**Left open.**
- Not tried against the live Supabase project, nor on an Android phone.
- A conflict between two devices was tried against the test's stand-in for the cloud, not in a
  browser: that needs two signed-in devices.
- Who lost a conflict is known only when it is this device (`made_by` is empty otherwise).
- Later is still judged by the devices' clocks.
- Undo covers the words and lines of a note. Pin, colour, move, archive and reminders are not
  steps; a picture added is taken out by Ctrl+Z and comes back with Ctrl+Y.
- On a phone the toolbar scrolls: with Undo and Redo first, Link and the buttons after it need a
  swipe on a narrow screen.
- Putting a version back asks nothing first: Undo shows at once and the entry stays in History.
- With a screen reader on, a message with an Undo button stays until it is dismissed (Flutter's
  rule), so it can still show when another page opens.
- Notes changed before this phase have no history: the first version of each is kept at its
  first change from now on.


## Phase 10: Working together (2026-12-22)

Decision 19 was approved as written at its start.

**Data.** Version 9. `notes.edited_by` (who edited last, for `0007_together.sql`; a cloud without
it takes every note without it, `AppDatabase.looseColumns`). Three tables of this device alone,
never synced (`AppDatabase.ownTables`): `moves` (the pairs of ids of a move to another top
category until the cloud has it), `file_copies` (files whose bytes are still to be copied) and
`note_seen` (which changes by others have been seen). A backup made during a move also holds
`file_copies`. In the cloud `0007` adds `notice_mutes`.

**A move to another top category** (`docs/SUPABASE_SYNC.md`, "Working together"). The note is
written there as new rows and the old one is marked gone, in one transaction on the device. The
cloud hears of both in one statement, once Undo is over (8 seconds), the files are copied and
what others changed meanwhile is carried over. Until then nothing of it goes up. It goes on after
a restart, and goes back if the person may no longer write there.

**Code later phases can use.**
- `MoveRepository` is `app.notes.moves`: `moveNotes`, `moveCategory`, `copyNotes`, `held` (rows
  that wait for a move), `remindersLeft`, `takeBack`.
- `AppController`: `moveNote`, `moveNotes` and `moveCategoryInto` return an `UndoMove`;
  `copyNotes`; `writablePlaces({first})` (every place the person may write in, for a picker);
  `movedTo`, `moveFailed`; `editorOf(note)`, `nameOf`, `newsIn(place)`, `sawNote`. An editor calls
  `openForMoves`, so what is typed is written before a note goes elsewhere. Moves throw `MoveProblem`
  with words for the person.
- `NoteRepository`: `everywhere` and `idsEverywhere` (All notes), `news`, `see`, `seeAll`.
- `CloudSync`: `leaveCategory`, `setMuted`. `FileCloud.copy(from, to)`.
- `lib/ui/notes/note_actions.dart`: `moveNote`, `copyNotesTo`, `sendNote`, `offerUndoMove`.
  `sendNote` sends plain text through `share_plus`, or copies it where the browser cannot share;
  Phase 12 can add its PDF there.
- `lib/ui/notes/all_notes_page.dart`, at `Routes.notes` (`/notes`), in the menu.
- `supabase/functions/notify-changes/message.ts`: what a push says, apart from the sending.
- `test/fake_cloud.dart`: the stand-in for the cloud, its bucket and a device (`FakeCloud`,
  `Device`, `TestSync`), for every sync test.

**Tests.** `together_test` (15: a note with a list, a picture, a file, a history and reminders
moved between two people; a sub-category with two levels and 40 notes, and its Undo; a move
stopped half way; one refused, of a note and of a sub-category; its category deleted meanwhile, a second move, a
backup; a line both changed; files that cannot be copied; a connection lost after the download; a cloud
without 0007; copies; what a push carries, muting, the dots, leaving; All notes; the upgrade from
version 8 with a backup). `viewer_test` goes through All notes, a card's menu, the Archive and the
Trash as a viewer. `screenshots_test` adds the `together` scene, which also checks that the cursor
stays when another person's change arrives.

**Checked here.**
- `flutter analyze` clean; `flutter test` passes (181, and the 52 pictures are made apart).
- `0001` to `0007` on Postgres 16, `0007` twice, with Supabase's parts stubbed: as an owner, an
  editor, a viewer and a stranger (a forged `edited_by`, a pin, an upload that lost, an app from
  before 0007, muting for oneself and for someone else, a move in one statement, leaving,
  deleting a person). Not the live project.
- The words of a push with Node, from `message.ts`.
- The `code-review` skill, twice: 18 findings, all mended. The second time, among others: the words of
  both when two wrote in one line and one of them moved the note, a file never sent that held a move
  up for ever, and a sub-category that showed empty where a refused move was going.
- Pictures (`together` scene, phone and desktop, light and dark). In this cloud session texts
  with no font of their own (page titles, buttons) show as boxes in the pictures; they were read
  in the browser instead.
- `flutter build web --release --no-web-resources-cdn`: `main.dart.js` 4,280,244 bytes, up from
  4,199,769.
- The release build in headless Chromium, desktop and phone width, no errors in the console: a
  list moved to another top category, Undo, moved again and the page closed at once (there after
  the reload, in one place), Copy to, Send (copied, as this browser cannot share), All notes.

**Left open.**
- Not tried against the live Supabase project, with two signed-in browsers, on an Android phone,
  or with a real push.
- A tick or a pin does not count as an edit: it makes no dot and does not change "Edited by".
- After a move, "Edited by" is known only when it was the person who moved it, and so are the
  authors of its earlier versions: the cloud takes nobody's word for someone else.
- A note with a picture or file that is still only on another device cannot move to another top
  category until it has arrived; the app says so.
- The Undo of a move to another top category lasts 8 seconds, and no longer once the cloud has it.
- On a computer, a note opened with a click hears Alt+M and the other keys only after a click
  inside it. This is from before this phase.

## Phase 14: Release (2026-12-23)

Decision 4. No feature was added, no table changed and no package was added. Version 1.0.0,
build 1. The Pages trigger came back on the same day, after the user approved it: every push to `main`
is published as the web app.

**Found and mended.**
- **Notes could be lost on the web.** A big backup said "Backup restored" while the browser was
  still writing it: a reload in that second brought back what was there before. A restore and an
  import now wait for it (`AppDatabase.kept()`, `onDisk` in `db_factory_web.dart`). A line typed
  50 ms before a reload was kept before this too.
- **Large text.** At 200 percent, menus, dialogs, tiles, cards, reminders, the find bar and
  Settings had words cut off. What holds text at a fixed size now grows with it:
  `context.textGrowth` and `context.rowOf(height)` (`responsive.dart`).
- **The keyboard.** Tab stopped at the search box, which opened a search over the page; now it
  passes. A tile and a card have the menu key, Ctrl+Space and Ctrl+Shift+Left and Right
  (`CardKeys`), and keep the focus when they are chosen or moved.
- **Screen readers.** A tile did not say that the keyboard was on it (`NamedButton`).
- **Contrast.** Greys, the red of errors and some coloured words were too weak.
- The delete-account page still had Cash Flow's words about books and receipts. The privacy policy
  did not name Android's own backup.
- Beside an open note, the category's name was cut by the search box.
- A page of 100 cards drew all of them before it showed any: now 20 at first (`_Later` in
  `note_card.dart`), the rest in the frames after, into room already kept.
- `main.dart.js` is 185 KB smaller: the dates of every language were in it for English alone.

**Made.** `docs/RELEASE.md` (what is the user's to do), `docs/store/` (the Play listing, the data
safety answers, the pictures, made again by the `store` scenes), `dart tool/build.dart play` (the
bundle for Play, whose build number is 10000 more, above those of the APKs).

**Speed**, with 5,000 notes in 200 categories, some six deep, 30,005 lines. The release web build in
headless Chromium on a 4 core machine with no graphics card, the middle of three, from the press to
the thing on the screen, with the screen reader mode on:

| | Computer | Phone size, processor slowed 4 times |
| --- | --- | --- |
| First screen, on a later visit | 1.6 s | 2.9 s |
| First page of a category with 615 notes | 0.7 s | 2.8 s |
| A new note with the cursor in it | 0.7 s | 2.2 s |
| Search results after a letter | 0.3 s | 1.9 s |

Before the change to the cards, a category took 5.1 s in the right column. A real phone runs the
Android app, not this, and was not measured.

**First download**, by `tool/measure_start.mjs`: 4.56 MB until Home can be used, 4.80 MB in all, and
nothing on a later visit. Home on a fast connection: 1.9 s the first time, 1.3 s later. On a slow
4G and a slow processor: 23.7 s the first time, 3.2 s later. `main.dart.js` is 4,276,391 bytes, 1.27 MB
as sent. The rest is Flutter's engine, the database and the fonts. Settings, Trash, Archive, Backup
and Sharing are still in the main file: together 60 to 90 KB of it before packing, too little to be
worth a part of their own.

**Checked here.**
- `flutter analyze` clean, `flutter test` passes (230; the 78 pictures are made apart), and
  `flutter build web --release --no-web-resources-cdn --base-href /keepflow/`.
- Every scene as pictures, phone and desktop, light and dark, as owner, editor and viewer: at the
  usual size, at 200 percent text, and with the device set to Arabic. No overflow is reported.
- Right to left: a note in Urdu runs from the right wherever it shows. The app's own words are English
  only, so its layout stays left to right on an Arabic or Urdu device, on purpose.
- The release build in headless Chromium: a first run by keyboard alone, signed out, had a first note
  in under 4 seconds; Tab to a tile and a card, choosing, moving and the menu by keys; New list and the
  title taking the cursor with the screen reader mode on (left open in Phases 2 and 3: only a script's
  click of no length misses).
- The colours of text against what is behind them: 4.5 to 1 or more.
- `0001` to `0009` twice on Postgres 16 with Supabase's parts stubbed: an owner, an editor, a viewer, a
  stranger, files, and a deleted account. Not the live project.
- The earlier phases' acceptance lists: by the tests, the migrations and the scenes above, and the
  names Phase 1 forbids by a search of the files. What needs a phone or the live project is below.
- The release bundle for Google Play, signed with a key made for the try and thrown away: 81 MB, of
  which a phone gets only its own part.
- The `code-review` skill: 3 findings, all mended (a chosen card, and one moved past the 20th place, lost
  the keyboard's focus; Play could not have updated a phone that had the APK).

**Left open.** What each needs:
- *An Android phone:* reminders with the app closed and after a restart, the fingerprint lock and the
  list of recent apps, sharing into KeepFlow, the icon's shortcuts, the camera, videos, opening a file
  in another app, the speed, TalkBack. The list is in `docs/RELEASE.md`, step 3.
- *KeepFlow's own Supabase project*, made on 2026-12-23 (Singapore, free plan) with `0001` to `0009`;
  on it an owner, a viewer, a stranger and a deleted account were tried in SQL and undone. Not yet tried
  with real people: sign-in, sync between two devices, sharing, files in the cloud, deleting an account.
  `notify-changes` is not deployed: it waits for *Firebase*.
- *A real Takeout file, a real printer, an iPhone.*
- Limits kept on purpose are in each phase's own list above and below.



## Phase 13: Links, templates, quick capture (2026-12-23)

Decisions 22 and 23 were approved as written at its start. No package was added.

**Data.** Version 11, `0009_templates.sql`: `notes.template` (0 or 1), nothing else. The upgrade asks
the cloud for the notes once more, for what an older app took without the column. New triggers empty
the search index and the title order of the notes that link to a note whose title, or first words,
changed.

**How it works.**
- A link is a mark of kind `note` (`marked_text.dart`) with the other note's id in `url`. What it
  shows is worked out whenever lines are read (`LinkRepository.named`), so a rename writes nothing.
  `LinkState` (closed, trashed, gone) is never stored.
- `LinkRepository.toStore` is on the way of every line into the database: a link into another top
  category is stored with no title. Moves and imports give links their new ids (`follow`), and a
  version, which is never written again, is read through the ids this device saw change (`moved:` in
  `sync_meta`).
- The notes a link was followed from are in the address (`from=`, `Routes.linked`, `Routes.before`):
  Back, Esc and a reload all know the way.
- What is shared in: `Capture.kt` or `web/sw.js` hands it over, `sharedWords` makes a title and lines
  of it, `saveShared` writes the note on the device, and only then is the shared copy forgotten.

**Code later phases can use.**
- `LinkedNote`, `LinkPicks`, `NoteRow` for any list of notes to pick from. `LinkRepository.firstLine`
  and `firsts` for the first words of a note with no title.
- `NoteRepository.live()` and `template = 0`: a new list of notes leaves templates out, as every one
  there does.
- `shortcutGroups` (`shortcuts_page.dart`): **a new shortcut goes in there too.**
- An open note takes the keys at once, so its shortcuts work before anything in it is clicked.
- `Routes.forCapture('note' or 'list')`. The Android actions are `com.finance.keepflow.NEW_NOTE` and
  `NEW_LIST`; `shortcuts.xml` names the package, so the debug app has its own.

**Tests.** `links_templates_test` (18: links through a rename, the trash, a removal, a move with its
Undo, History, an export and an import, a note with no title, Undo in a line whose link changed its
title, what `[[` offers, the way back, templates and their copies, what shared text becomes, a
picture shared in, the counts, the upgrade from version 10 with its backup). `screenshots_test` adds
the `links` scene.

**Checked here.**
- `flutter analyze` clean; `flutter test` passes (230, and the pictures are made apart).
- `0001` to `0009` on Postgres 16, `0009` twice, with Supabase's parts stubbed: an app from before,
  an older write, a wrong value, an owner, an editor, a viewer, a stranger and signed out. Not the
  live project.
- The `code-review` skill: 11 findings, all mended. Among others: another app could have had KeepFlow
  read its own files through the share sheet, something shared during a save was lost, a line with a
  renamed link skipped a step of Undo, and an import wiped the title of a link whose note it lacked.
- Pictures (`links` scene, phone and desktop, light and dark).
- `flutter build web --release --no-web-resources-cdn`: `main.dart.js` 4,455,788 bytes, up from
  4,378,955.
- The release build in headless Chromium, no errors in the console: links by keyboard, mouse and
  menu, a rename and the way back, templates, `/?new=list`, `?` and the shortcuts on its page but for
  those of an open picture or video, and words with a picture posted to the share target offline, then saved.
- The Android debug app builds, with the share sheet and the icon's shortcuts and no new permission.

**Left open.**
- Not tried on an Android phone: the share sheet, the shortcuts on the icon and the return to the
  other app. Nor the share target of an installed web app, nor the live Supabase project.
- A version from before a linked note moved to another top category shows that link struck through on
  the other devices: only the one that moved it knows the new id.
- Importing a note without the note it links to leaves the link as plain words.
- Links between notes are not made from the `[[title]]` of other apps' Markdown.

## Phase 12: Import and export (2026-12-23)

Decision 21 was approved as written at its start. `archive`, `pdf` and `printing` were added
(decision 5). No table changed and there is no migration.

**How it works.**
- `lib/state/transfer/` is plain code with no screen and no database: `takeout.dart`,
  `markdown_reader.dart`, `text_notes.dart` and `keepflow_file.dart` read, each into an `Incoming`;
  `zip.dart` reads and writes zips a piece at a time; `file_names.dart` gives names that are safe
  everywhere. `noteToMarkdown` and `noteFacts` (`note_writers.dart`) write.
- `Importer.plan` is the preview and `Importer.run` does what it said, 50 notes at a time. The id
  of a note is made from its top category and the file it came from (uuid v5), so the same file
  finds its notes again. One deleted for good stays away unless the person asks for it.
- `Exporter.plan` says how big the zip will be and `Exporter.zip` writes it. `MadeFile` holds the
  result until it is saved or sent: a file on a phone, a Blob in a browser.
- `keepflow.json` in the zip holds everything exactly, reminders too. Its `version` goes up when an
  older app could no longer read it.
- `notePdf` draws lines in Latin letters as text, and every line in another script, or with an
  emoji, as a sharp picture made by the app's own text engine, since `pdf` joins no Urdu letters.

**Code later phases can use.**
- `app.transfer` is the one job that runs at a time (`TransferJob`): `start`, `stop`, `end`. Call
  `await app.transfer.end()` before anything that empties or replaces the notes on the device.
- `TransferStrip` under every page shows it. `openExport` and `openNoteExport` (`parts.dart`).
- `readMarkdown` for any Markdown text. **Phase 13 and 14: a new kind of line, or a new column of a
  note that a person would miss, goes into `noteToMarkdown`, `readMarkdown`, `KeepFlowFile` and
  `notePdf` too.**
- `Files.fetch` and `Files.letGo` with `passing: true`, for a file needed for a moment only.

**Tests.** `transfer_test` (14: the Takeout reader note by note, a file picked twice, an import that
was stopped, one ended by a sign-out, Markdown both ways with every kind of line and with 3,000
random notes, the file names, everything exported and read into an empty app, a note that is too
long, a PDF in Urdu). `screenshots_test` adds the `transfer` scene. Every note in them is made up.

**Checked here.**
- `flutter analyze` clean; `flutter test` passes (212, and the pictures are made apart).
- 5,000 notes with 500 pictures: the import and the export never held the app up for longer than
  about 0.2 seconds, the zip took 12 seconds, and the size in the preview was within 1 percent.
- The `code-review` skill: 10 findings, all mended. Among others: a sign-out during an import could
  leave notes behind, a slow preview could stand for a newer choice, files a Mac adds to a zip came
  in as notes, and pictures fetched for an export did not come by themselves later.
- Pictures (`transfer` scene, phone and desktop, light and dark).
- `flutter build web --release --no-web-resources-cdn`: `main.dart.js` 4,378,955 bytes, up from
  4,331,229.
- The release build in headless Chromium, no errors in the console: a Takeout file in, everything
  out as a zip, that zip into an empty app, an Urdu note as a PDF, the print window asked for, and
  5,000 notes coming in, then stopped.
- The Android debug app builds, with no new permission.

**Left open.**
- Not tried with a real Takeout file, a real printer, an Android phone or an iPhone.
- Bold and other formatting in a Google Keep note comes in as plain words. Reminders and the people
  it was shared with are not in the file.
- In a PDF, a line in Urdu or with an emoji is a picture: it cannot be selected or searched.
- On a phone, a zip over 100 MB is sent to another app and not saved from here.
- An import goes on only while the app is open. Picking the file again goes on from there.

## Phase 11: Lock (2026-12-23)

Decision 20 was approved as written at its start, and the package `crypto` with it (decision 5).

**Data.** Version 10, `0008_lock.sql`. `notes.private` (0 or 1), and one column more than the
phase named: `notes.private_at`, when it was last chosen. The sync keeps the whole note row that
was changed last, so without a stamp of its own another device's edit, made before it had heard
of it, would have shown the words again. `laterPrivate` (`note_repository.dart`) decides it on
the device, for sync and for moves; `keep_later_note` in the cloud, in place of `keep_later` on
`notes`. The upgrade also asks the cloud for the notes once more, for what an older app took
without the columns. The lock and the PIN's hash (PBKDF2, SHA-256, 20,000 rounds) are in the
device's settings only.

**Code later phases can use.**
- `AppLock` is `app.lock`: `locked`, `open` (private notes may be read), `check`, `errand(run)`
  (wrap a picker, the camera or the share sheet in it, or the app locks behind it with "at
  once"), `telling` (pages that show a private note's words now).
- `lib/ui/lock/lock_actions.dart`: `mayRead(context, note)` before anything that shows, sends or
  exports a note's words, `openPrivate(context, reason: ...)` for many. **Phase 12: ask it before
  every export, and when `notes.anyPrivate()` for one of everything.** `togglePrivate`,
  `passCheck`, `setUpPin`, `eraseDevice`.
- `PrivateGate` (in the place of a private note's words), `PinPad`, `PinCheck`.
- `LockGate` in `MaterialApp.builder` stands over everything, dialogs too. A global key handler
  must do nothing while `lock.locked`; so must anything the page hears for itself (a dropped or
  pasted file).
- `NoteRepository`: a card never comes with a private note's lines, tallies or files.
  `search(open:)`, `ofNote(words:)` for reminders. `CloudSync.unsaved()` counts all that is not in
  the cloud.
- `MainActivity` is a `FlutterFragmentActivity` and its themes are AppCompat ones: the phone's own
  check needs both.

**Tests.** `lock_test` (14: when it asks again, the camera, another tab, the PIN and its waits
through a restart, the PIN in no table and no backup, what cards, search, title order and notices
say, the upgrade from version 9 with its backup, coming back to the PIN pad). `together_test` has
three more: private against another device's edit, around a move, and a cloud without 0008.
`screenshots_test` adds the `lock` scenes.

**Checked here.**
- `flutter analyze` clean; `flutter test` passes (198, and the 60 pictures are made apart). One
  run under load failed once in `together_test`, "no file holds a move up for ever"; the test
  is older, and it passed in every run after that, with this phase and without it.
- `0001` to `0008` on Postgres 16, `0008` twice, with Supabase's parts stubbed: an app from before,
  a later edit that had not heard of it, a later and an older choice, a viewer. Not the live
  project.
- The `code-review` skill, twice: 17 findings, all mended. Among others: a note left open stayed
  readable after "Forgotten your PIN?", a second tab could set a new PIN, a PIN removed in one tab
  left the other locked for good, and a video went on playing behind the lock.
- Pictures (`lock` scenes, phone and desktop, light and dark).
- `flutter build web --release --no-web-resources-cdn`: `main.dart.js` 4,331,229 bytes, up from
  4,280,244.
- The release build in headless Chromium, no errors in the console: a note made private, a wrong
  PIN, the right one, five wrong ones and the wait, a reload while locked, a hidden tab, two tabs,
  the shortcuts while locked, and erasing with a private note open.
- The Android debug app builds (tried after the phase was pushed).

**Left open.**
- Not tried on an Android phone or an iPhone: the fingerprint, the app switcher, a reminder rung
  with the app closed. Nor on the live Supabase project.
- On Android, while the lock is on, every reminder says only "A reminder", also while KeepFlow is
  open: the phone is told the words beforehand.
- Passing the lock does not open private notes too: they ask once more.
- The PIN's hash can be guessed at by someone who can read the browser's storage, since a PIN is
  short. They could read the notes there too: this guards the screen.
