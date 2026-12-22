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

## Phase 6: Search (2026-12-22)

Built before Phases 4 and 5, at the user's choice. Decision 15 was approved as written at its
start. The filters for files and reminders, and captions and file names, wait for their phases.

**Data.** `keepflow.db` is version 4: `note_search` (`note_id`, `title`, `words`) holds each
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
- `lib/ui/widgets/marked_text.dart`: `markedSpan`, and `NoteText`, the controller of every
  line of a note, which paints the matches. **Phase 4's formatting goes in the same
  controller.** Colours: `context.tone.mark` and `markNow`.
- `PagedNotes(keep: true)` shows the last page until the next one is read.

**Tests.** `search_test` (the parser, matching in several scripts, marked ranges, find,
snippets, Edited, Replace all of 12 with Undo, where it looks, order, chips, a very long note,
the table kept in step, the upgrade from version 3, 250 results, the speed). `screenshots_test`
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
- Replaced words keep their bold: Phase 4 brings formatting and must finish this (the open
  line in `phase-06-search.md`).
- The speed and a very long note were not tried on an Android device.
- Which place a search looked in is not kept with the recent searches.
