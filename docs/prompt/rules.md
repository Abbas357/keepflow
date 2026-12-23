# KeepFlow build rules

The common rules for every phase. Read this file at the start of every phase. What one phase
needs is in that phase's file. Nothing here is repeated there.

## Product

KeepFlow is an offline-first notes app for Android and the web (also buildable for iOS,
Windows, macOS and Linux). Home is a screen of category tiles, like a phone's apps screen. A
category holds sub-categories, as deep as the person wants, and notes; a note holds text,
lists, pictures, video and files. People share a top category with others by email or QR code
with a role (owner, can edit, view only), and sign in with Google to sync. It is for someone
who has used Google Keep for years and wants the same speed without its gaps: `decisions.md`
lists each gap and what KeepFlow does about it.

It is not released yet. The user keeps real notes in it from Phase 2 on, so from then their
data is treated as live.

KeepFlow is its own app. It never copies Google Keep's look, icons, colours, sounds or wording.
Google Keep is named in only two places: the import screen and its help page.

## Where it came from

The project began on 2026-12-21 as a copy of Cash Flow (a cash book with 14 account types) at
its commit `df87b43`. Phase 1 removes the money and leaves the shell. What the shell is, is
listed in Phase 1's file and, once it is Done, in `CHANGELOG.md`.

Words that stay from Cash Flow, on purpose:
- **A top category is an `account` in code and in tables** (`accounts`, `account_members`,
  `Account`, `account_id`, `account_role`). It is a tile on Home and the thing that is
  shared. Only the words on screen say "category". The sharing, roles and sync were built and
  tested on these names; renaming them buys nothing.
- **A sub-category is a row of `categories`**, inside one account. On screen both are
  "category", and one screen serves both (see "Place" in the data model).
- No other money word stays in a name after Phase 1: no ledger, cash, entry, amount, currency.

## The codebase

Flutter, Dart, `provider` for state, `go_router` for addresses.

- Local data: SQLite through `sqflite` (WebAssembly on the web). Schema and upgrades in
  `lib/data/db/app_database.dart`; models in `lib/data/models/`; reads and writes in
  `lib/data/repositories/`.
- Sync: `lib/services/cloud_sync.dart`. Triggers note every local write in `sync_outbox`; the
  engine uploads the queue and downloads rows changed since a cursor. The tables it syncs are
  `AppDatabase.syncedTables`.
- Cloud: Supabase. Numbered SQL migrations in `supabase/migrations/`, row level security on
  every table through `account_role(account_id)`, Edge Functions in `supabase/functions/`.
- State: `lib/state/`. Screens: `lib/ui/<area>/`. The menu is `lib/ui/navigation/`; shared
  widgets are `lib/ui/widgets/common.dart`. The look is `lib/core/theme/app_theme.dart`.
- Pieces the web fetches on first use are in `lib/ui/parts.dart`. A big new screen is its own
  part, so the first download does not grow by it.
- Tests: `test/`, run with `flutter test`.
- `CHANGELOG.md` says what each finished phase left for the next ones. Read it before writing
  something: it may exist.

## The data model

One shape for the whole app, so every phase fits the others. A phase adds only its own tables
and columns, with these names.

- **Top category**: `accounts` and `account_members` from the shell, with `icon`, `color` and
  `trashed_at` added to `accounts`.
- **Sub-category**: `categories` (`id`, `account_id`, `parent_id`, `name`, `icon`, `color`,
  `position`, `trashed_at`, and the usual stamps). `parent_id` is empty for one that sits
  directly in the top category, else the `id` of the sub-category it sits in. There is no
  limit of depth. `icon` is a name from the app's set and `color` a name from the ten
  colours; a name this version does not know shows the default, so an older app copes with a
  newer set.
- **Place**: where a sub-category or a note sits: an `account_id`, and a `category_id` that
  is empty when it sits directly in the top category. Home is the place above every account.
  Tiles, the path, the plus, pages and search all take a place, so one screen serves every
  depth.
- **Note**: `notes` (`id`, `account_id`, `category_id`, `title`, `color`, `pinned`,
  `position`, `edited_at`, `archived_at`, `trashed_at`, `created_by`, and the usual stamps).
  A note is in exactly one place (decision 13). `edited_at` is when a person last changed the
  note's words; it is what "last edited" shows and sorts by. `updated_at` belongs to sync and
  changes for any reason, so it is never shown.
- **Block**: `note_blocks`. A note's content is an ordered list of blocks, one row each:
  `id`, `account_id`, `note_id`, `kind` (`text`, `h1`, `h2`, `check`, `bullet`, `number`,
  `image`, `video`, `file`), `text`, `marks` (formatting, Phase 4), `checked`, `indent`,
  `position`. Every kind mixes freely in one note. Because each block is its own row, two
  people changing different lines of one note while offline both keep their work.
- **Order**: `position` is a real number. A block, a note or a sub-category put between two
  others takes a number between theirs; ties are broken by `id`. A phase that reorders never
  renumbers more rows than it must. The order of the top categories on Home is each person's
  own, kept on the device as the shell keeps it.
- **Pages**: a list of notes is read from the database 100 at a time, in its order, and never
  whole (decision 24). Counts come from the database too, not from rows held in memory.
- **Trash**: `trashed_at` on a note, a sub-category or a top category puts it in the trash
  (decision 9). What is inside a trashed category shows nowhere else: not in lists, counts,
  search or reminders. It all comes back when the category is restored.
- **Later tables**: `reminders` (Phase 7), `note_files` (Phase 8), `note_versions` and `activity`
  (Phase 9). Their columns are in their phases. Later columns on `notes`: `checked_mode`
  (Phase 3), `private` (Phase 11), `template` (Phase 13).
- **Gone for good** means the words go too: a note deleted forever, or whose trash days ran
  out, has its title and its blocks' text blanked and `deleted_at` set. Only the empty row is
  left, so other devices learn of it.
- Flags are 0 or 1. A calendar day is `YYYY-MM-DD`. A moment is UTC ISO text.

## Common rules

1. **Notes are never lost.** This is the first rule and it wins over every other.
   - From Phase 2 the user keeps real notes in the app. No phase may delete, rewrite or
     reinterpret rows that exist. A change to how something is stored is additive: a new
     column with a default, or a new table.
   - The local database version goes up by one in a phase that changes tables, the upgrade
     only adds, and one test upgrades a database from the version before. A backup file made
     before the phase still restores.
   - Each phase that needs the cloud adds one new numbered migration. A migration that has
     been committed is never edited. It is safe to run on a project with data and safe to run
     twice (`if not exists`, `create or replace`).
   - Deleting is soft everywhere (`deleted_at`). A note leaves for good only from the trash,
     by the person's own tap or when its days run out (decision 9). The same holds for a
     category and everything in it.
   - Phase 1 is the one exception to all of this: it runs before any note exists, so it
     starts the database and the migrations again from 1.
2. **Safe to deploy in any order.** A new app must keep syncing with a cloud project that
   does not have the newest migration yet: rows for a table or column the cloud lacks wait in
   the outbox and nothing else fails.
3. **Offline first.** Everything works with no connection and syncs when signed in. Nothing
   on screen waits for the network. A synced table follows the existing ones: text UUID id,
   `account_id`, UTC ISO timestamps, `created_at`, `updated_at`, soft delete with `deleted_at`,
   row level security through `account_role(account_id)`, and the `touch_updated_at` trigger.
4. **Sharing.** Viewers read; editors and owners write. A new table's policies mirror the ones
   on `notes`. A screen shown to a viewer has no control that would fail.
5. **Typing is never interrupted.** A sync that arrives while a note is open never moves the
   cursor, never replaces the block being typed in, and never drops a keystroke. Saving is
   automatic: there is no Save button and no way to lose text by leaving a screen.
6. **Any language.** A note may be in Urdu, Arabic, English or a mix. Text in a right to
   left script types, shows, searches, sorts and exports correctly; each block takes its
   direction from its own first letters. Nothing assumes Latin letters or one byte a letter.
7. **Fast.** The app opens on Home, not on a spinner. A new note is one tap or one key away
   from anywhere, and the keyboard is up at once. A category with 5,000 notes opens as fast
   as one with 50: notes are read and shown a page at a time (decision 24).
8. **Build once, reuse.** Before writing something, look for it in `CHANGELOG.md` and in the
   shell. Match the names and structure of sibling files.
9. **Look.** Green palette, no gradients, no em dashes in any text, light and dark themes,
   phone and desktop layouts (side by side from 900 px where it helps). Use the
   `frontend-design` skill, when the session has it, before designing a new screen, so it
   looks intentional and not like a template. New screens are built from the existing theme
   and shared widgets. Every action has a tooltip, and on desktop a keyboard shortcut where
   one is natural.
10. **Privacy.** Notes are private writing. Nothing from a note's text ever goes into a log,
   an error report, a notification sent through a server, or analytics. When a phase starts
   storing something new about people, update the privacy policy
   (`lib/core/legal/privacy_policy.dart`, then `dart run tool/make_privacy_html.dart`), the
   help pages, and list the change for the Play Store data safety form in the hand-over.
11. **Few tests.** Write a small number of tests, only where a mistake would silently lose or
    scramble what someone wrote:
    - ordering and merging (positions, pages, the category tree, two devices changing one
      note, checklists);
    - anything that parses or converts text (formatting marks, import, export, search);
    - reminders' next times; the database upgrade of a phase that changes tables.

    One test file per phase is usually enough. No tests for screens, layout, styling, simple
    getters and setters, or code that only passes values along. Check screens by looking at
    them (see "Looking at the app"), not with widget tests.
12. **Few comments.** Names and types explain the code. A comment is written, and kept, only
    where it records a trap, a reason the code cannot show, or a rule of the product, and it
    is one line. A comment that is there now is there for a reason: read it before changing
    the code under it.
13. **One branch: `main`.** Since 2026-12-23 every push to it is published as the web app.
    - Commit each finished part, and push `main` to `origin` when the phase is done.
    - **Push only to `main`, always** (the user's rule, 2026-12-22). A cloud session is often
      given a `claude/` branch of its own: do not work on it, do not push to it, and open no
      pull request. Phases 4 and 5 were left on such a branch, and Phase 6 was built without
      them.
    - Start by `git fetch origin`, then bring `main` up to date. If another branch on GitHub
      holds work that `main` lacks (`git log origin/main..origin/<branch>`), tell the user
      before building.
    - If a push to `main` is refused because `main` has moved on, fetch, merge and push again.
      If it is refused for any other reason, push nowhere else: say so first in the hand-over
      and wait for the user.
    - Never force-push. Never turn on the Pages workflow's `push` trigger before the release
      phase.
    - Commit messages are plain: a short subject and, if needed, a few lines of why. No
      `Co-Authored-By` line and no other attribution line.
14. **Ask first** before any step that cannot be undone, and before adding a package to
    `pubspec.yaml` that `decisions.md` has not already approved.
15. **Never touch Cash Flow.** Its repository, its Supabase project, its package id
    `com.finance.cash_flow`, its AdMob ids and its Play listing belong to another app with
    real users. If any of them shows up in this project, remove it.

## Trying a migration

A cloud session has Postgres 16 but not Supabase. Before a migration is committed, run every
migration in order on a scratch database with Supabase's parts stubbed, then run the new one
a second time, then try its rules as a signed-in user:

- start a server as the `postgres` user (`initdb` refuses root) on a spare port;
- stub: roles `anon`, `authenticated`, `service_role`; schema `auth` with a `users` table
  (`id`, `email`, `phone`, `raw_user_meta_data`, `created_at`) and `auth.uid()` reading
  `request.jwt.claim.sub`; schema `extensions` with `pgcrypto`; publication
  `supabase_realtime`; `grant usage on schema public, extensions to authenticated` and
  `grant all on all tables in schema public to authenticated`;
- `set role authenticated`, set the claim, and check that a member can write, a viewer and a
  stranger cannot, and that an id made by the database equals the one made by the app.

Say in `CHANGELOG.md` what was tried. It is not the live project: the hand-over says so.

## Looking at the app

Every phase is looked at, at phone width and at desktop width, in light and dark, before it is
handed over. How depends on where the session runs.

**In a cloud session** (Linux, no screen the user can see):
- If `flutter` is not found, run `bash tool/cloud_setup.sh` first.
- Render the phase's screens to pictures and look at them:
  `flutter test test/screenshots_test.dart --dart-define=SHOTS=<folder>
  --dart-define=FONTS=<flutter folder>/bin/cache/artifacts/material_fonts`
  Add the phase's new screens to that file, at a phone size and a desktop size. This file is a
  way of looking, not a test suite: it is the one exception to rule 11's "no tests for
  screens". In these pictures button and chip labels draw as boxes (a limit of the test
  fonts); that is not a fault of the screen.
- `flutter build web --release --no-web-resources-cdn` must succeed.
- Try the phase's main path in the release build, in headless Chromium (Playwright is
  installed): serve `build/web` with `python3 tool/serve_web.py <port>`, set what the welcome
  needs in `localStorage` before the page loads, click `flt-semantics-placeholder` to turn on
  the accessibility tree, then find controls with `getByRole` and `getByText`. To type into a
  field, click it and use `page.keyboard.type`; `fill` does not reach Flutter.
- The user cannot open the app from a cloud session. The hand-over says so, lists which
  screens were looked at as pictures, and tells the user to pull the branch and run the local
  web server below to try the phase themselves.

**On the user's Windows computer:**
- Start the web app at the start of the phase and keep it running:
  `flutter run -d web-server --web-port 8080 --no-web-resources-cdn`
  then open http://localhost:8080 in normal Chrome. `flutter run -d chrome` fails on that
  machine, so it is not used. In Git Bash, `--base-href /keepflow/` is rewritten to a Windows
  path, so any build that needs it is run from PowerShell.
- After each change, hot restart it so the change can be looked at straight away.
- Stop the server at the end of the phase, or when asked.

## How you work: one phase at a time

A phase is one file in `docs/prompt/phases/`. Never load or build more than one.

1. **Find the phase.** Be on `main` (rule 13). Read `docs/prompt/Prompt.md` (the main file).
   The phase is the file the task names; if none is named, the first phase in its table that
   is not Done.
2. **Load only what it needs.** Read this file, that one phase file and `CHANGELOG.md`. Do not
   read another phase file. Read in `decisions.md` the decisions the phase names, and ask the
   user to confirm any of them that is not ticked before building on it.
3. **Plan.** Restate the phase's scope and list what you will build (tables, migration, models,
   repository methods, state, screens, tests). Go on unless something is unclear; then ask.
4. **Build part by part, in this order:** local tables and upgrade, cloud migration, models and
   repository, sync, state, screens, tests. Look at each screen as it takes shape.
5. **Verify.** `flutter analyze` and `flutter test` pass. The phase is looked at as "Looking at
   the app" above says. Run the `code-review` skill on the phase's diff and fix what it finds.
   Tick the phase file's acceptance criteria that are met.
6. **Record progress.** Update the phase's row in `Prompt.md` (status and what is open; mark the
   following phase Next when this one is Done). Add the phase's section to `CHANGELOG.md`: what
   it built that later phases can reuse, and what it left open. Update `README.md`, the help
   pages and `docs/SUPABASE_SYNC.md`, including any setup step. Commit, and push `main`.
7. **Finish, then hand over.** Keep building until the whole phase is done. Then report what was
   built, what was checked and how, what could not be checked here (in a browser from a cloud
   session, on a real phone, against the live Supabase project), and what the user must do
   themselves (migration to run, function to deploy, a setting in Supabase or Google). Never
   start the next phase in the same conversation. End the report with the line the user pastes
   into a new conversation, in a code block of its own:
   `Implement docs/prompt/phases/<next phase file>`
   (after the last phase, say the roadmap is complete).

## Definition of done

The phase's acceptance criteria are met or reported as open; `flutter analyze` is clean and
`flutter test` passes; rule 1 holds (notes written before the phase read exactly as before; in
a phase that changes tables, one test upgrades an old database); the phase was looked at, at
phone and desktop width in light and dark; progress is recorded; the phase is committed and
pushed to `main`, and nothing was published.
