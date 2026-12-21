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
  Phase 2 puts notes where the "Notes" heading is now.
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
restore, backup at every depth), `sync_outbox_test` (the outbox; a fresh database is version
1 with the shell's tables only), `cloud_sync_test` (two people against a fake cloud: upload,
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
- The Trash page comes with Phase 2. Until then a deleted category comes back only by Undo;
  it stays in the database with `trashed_at`, ready for that page.
- The count of notes on a tile, and notes themselves, come with Phase 2.
- Moving a sub-category to another parent is not offered (Phase 5).
- No Supabase project exists yet, so nothing has run against a live one; `notify-changes` was
  not run or type-checked (no Deno here). Firebase is not set up.
- `cupertino_icons` was removed with nothing importing it; the web build warns that the
  Cupertino icon font is missing. Nothing in `lib` draws one.
- The device region lookup stays, for the install count, with `tool/make_zone_countries.py`.
