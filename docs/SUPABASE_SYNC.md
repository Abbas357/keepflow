# Cloud sync and Google sign-in

KeepFlow is **offline-first**. Every read and write goes to the SQLite database on the device.
Signing in with Google adds a copy in Supabase that stays in step in the background, so the
same categories and notes appear on every phone and browser the person signs in on, and a top
category can be shared with other people.

Without a Supabase address in the build the app works fully on the device: Sign in is hidden
and nothing is sent anywhere.

```
 Phone / Desktop / Web                            Supabase
 +--------------------------------+              +------------------------------+
 | UI  ->  AppRepository          |              | Auth: Google                 |
 |            |  SQL              |   upsert     | Postgres                     |
 |            v                   | -----------> |  accounts, account_members,  |
 |   local SQLite (always)        |              |  categories, notes,          |
 |                                |              |  note_blocks, reminders,     |
 |                                |              |  note_files, note_versions,  |
 |                                |              |  activity                    |
 |                                |              | Storage: bucket notes        |
 |     triggers -> sync_outbox    |   select     |  RLS: owner/editor/viewer    |
 |            ^                   | <----------- |  updated_at stamped on write |
 |            |  CloudSync        |   realtime   |                              |
 +--------------------------------+ <- - - - - - +------------------------------+
```

In code and tables a top category is an `account` (`accounts`, `account_members`); a
sub-category is a row of `categories`. On screen both are "category".

## Setting up the project

KeepFlow has its own Supabase project and its own Google sign-in client. It never uses Cash
Flow's. Do these once, in order.

1. **Create the project.** At https://supabase.com, New project. Name it `keepflow`, pick the
   region closest to the people who will use it, and keep the database password somewhere
   safe (the app never needs it). The free tier is enough.
2. **Run the migrations, in order.** SQL editor, New query: paste all of
   `supabase/migrations/0001_shell.sql` and Run, then the same with
   `supabase/migrations/0002_notes.sql`, `supabase/migrations/0003_checklists.sql`,
   `supabase/migrations/0004_reminders.sql`, `supabase/migrations/0005_files.sql`,
   `supabase/migrations/0006_history.sql`, `supabase/migrations/0007_together.sql`,
   `supabase/migrations/0008_lock.sql` and `supabase/migrations/0009_templates.sql`. `0005` also makes the storage bucket. Each is safe
   to run again. With the Supabase CLI
   instead: `supabase link --project-ref <ref>` then `supabase db push`.
3. **Make a Google sign-in client.** In Google Cloud Console (https://console.cloud.google.com),
   make a project for KeepFlow, then APIs and Services:
   * OAuth consent screen: External, app name KeepFlow, your support email. While it is in
     testing, add the Google addresses that may sign in as test users.
   * Credentials, Create credentials, OAuth client ID, type **Web application**, name
     KeepFlow. Authorised redirect URI: `https://<ref>.supabase.co/auth/v1/callback`, where
     `<ref>` is the project's reference (Project Settings, General).
   * Copy the client ID and the client secret.
4. **Turn on Google in Supabase.** Authentication, Sign In / Providers, Google: on, paste the
   client ID and secret, Save.
5. **Allow the app's return addresses.** Authentication, URL Configuration:
   * Site URL: `https://abbas357.github.io/keepflow/`
   * Redirect URLs, add each of:
     * `https://abbas357.github.io/keepflow/**` (the web app on GitHub Pages)
     * `http://localhost:*/**` and `http://127.0.0.1:*/**` (the web app run locally)
     * `com.finance.keepflow://login-callback` (the Android app)
     * `com.finance.keepflow.dev://login-callback` (the Android debug app)
6. **Deploy the push function** (optional; sharing works without it). With the Supabase CLI:
   `supabase functions deploy notify-changes --no-verify-jwt --project-ref <ref>`.
   JWT verification is off because the function checks the caller itself. It sends nothing
   until Firebase is set up ("Turning on Firebase push" below), and nothing fails meanwhile.
7. **Point the app at it.** Project Settings, API: copy the Project URL and the publishable
   (anon) key. The key is meant to ship in the app: row level security decides what each
   person sees. Give them to the build in one of these ways:
   * For one build or run: `--dart-define=SUPABASE_URL=https://<ref>.supabase.co
     --dart-define=SUPABASE_KEY=<key>`, for example
     `flutter run -d web-server --web-port 8080 --no-web-resources-cdn --dart-define=...`.
   * For the web app on GitHub Pages: in the repository, Settings, Secrets and variables,
     Actions, Variables, add `SUPABASE_URL` and `SUPABASE_KEY`. The Pages workflow
     (`.github/workflows/pages.yml`) passes them to the build.
   * For every build: put them as the `defaultValue`s in `lib/core/config/cloud_config.dart`
     and commit. This is how the Android build (`dart tool/build.dart`) gets them.
8. **Try it.** Run the web app with the two values, choose Continue with Google at the bottom
   of the menu, and sign in. In the Supabase dashboard, Table editor, `accounts` now holds
   "My notes".

Until step 7 the app runs exactly as before, fully on the device. Before other people use it, go
through "The project's settings for a live app" in `docs/RELEASE.md`.

## Signing in

* **Web:** "Continue with Google" at the bottom of the menu opens Google's account chooser in
  a small window over the page. The window ends on `web/auth-callback.html`, which passes the
  code to the page on a `BroadcastChannel` (`keepflow-auth`) and closes; the page then
  finishes the sign-in (`lib/services/auth_popup_web.dart`). If the browser blocks the window,
  the whole tab goes to Google and back instead, and Supabase finishes the sign-in on load.
* **Android:** the same button opens Google in a Custom Tab, not a WebView (Google refuses to
  sign in inside one). It returns by the deep link `com.finance.keepflow://login-callback`
  (`com.finance.keepflow.dev://...` for the debug app), declared in `AndroidManifest.xml`.
* **Desktop apps** have no address to come back to, so they stay on the device and say so.
  Use the web app on a computer.
* There are no passwords. Supabase keeps the session on the device and refreshes it.

## How sync works (`lib/services/cloud_sync.dart`)

1. **Outbox.** Triggers on the synced tables (`lib/data/db/app_database.dart`, version 3)
   record every insert, update and delete in `sync_outbox`, one row per changed record.
   Changes made offline, or before signing in, wait there. The order of the tiles on Home
   (`accounts.sort_order`) is each person's own on each device: changing it queues nothing.
2. **First sign-in on a device.** Rows written so far carry a random local id as their owner;
   it becomes the Google user's id. If the cloud already has categories and this device only
   has the empty starter "My notes", that one is dropped instead of uploaded, so it does not
   appear twice.
3. **Upload.** Waiting rows go up with `upsert`, parents first: `accounts`, then
   `account_members`, `categories`, `notes` and `note_blocks`. Only the owner uploads a top category and its
   invitations. A row the cloud refuses for good (a viewer's change, say) is counted and
   skipped so it cannot block the rest; network errors leave everything queued.
4. **Download.** For each table, rows whose server `updated_at` is newer than the last
   download come down a page at a time, ordered by `(updated_at, id)`. A row with a newer
   change still waiting on the device is left alone; that change wins and comes back after
   uploading. Members are few and come down in full, so removals show too. A top category
   newly visible (an invitation accepted, a code scanned) comes down whole, with every
   sub-category.
5. **When.** After each change on the device (1.2 s later), on sign-in, when the app comes
   back to the front, every two minutes, and at once when Supabase Realtime reports a change.
6. **Sign out** uploads what it can, then removes the device's copy. It all comes back on the
   next sign-in.

**Deleting** a category sets `trashed_at` on it alone. Everything under it is hidden with it
and comes back with it. Nothing is deleted in the cloud through the app: rows are trashed or
marked gone (`deleted_at`) so every device hears of it. Only people removed from a category
are really removed.

**Sub-categories.** `parent_id` is empty for one directly in its top category. A trigger, not
a foreign key, checks that a parent is in the same top category, so a sub-category may upload
before its parent. `position` is a real number: a tile dropped between two others takes a
number between theirs.

## Notes (`0002_notes.sql`)

A note is one row of `notes` (its category, title, colour, pin, archive and trash times, who
began it) and one row of `note_blocks` per line, each with a `position`. Each line syncs on
its own, so two devices that change different lines of one note offline keep both changes,
and lines added on both appear on both, in the same order (ties broken by `id`).

* **The later change wins.** Each device stamps a row it changes after the stamp it last had
  (`stampAfter`), and uploads that stamp as `changed_at`. In the cloud `keep_later` keeps the
  stored row when an upload's `changed_at` is older, and `touch_updated_at` then stamps
  `updated_at` anew, so the device that lost downloads the kept version. `updated_at` is the
  cloud's clock and only orders downloads; `changed_at` is the devices' clock and only judges
  which change is later, so a device whose clock is behind the cloud's never loses its own
  next change. On the device the two are one column, `updated_at`, which holds `changed_at`.
  When two devices change the same line, the change made later shows; the other is kept for
  history from Phase 9.
* **A line keeps its id.** Enter at the end of a line, or Backspace at the start of an empty
  one, leaves the other line's row as it was, so a change made to it on another device still
  finds it.
* **The open note.** A change that arrives while the person types in a line leaves that line
  alone until the cursor leaves it, unless they typed over it since. The person's own changes
  coming back down change nothing.
* **Same top category.** `check_note_category` refuses a note whose category is in another
  top category, and `check_block_note` a line whose note is; one that arrives first is fine.
* **Who may.** Members read; the owner and editors write; nobody deletes through the API.
* **The trash.** A deleted note or category has `trashed_at`, for 30 days. Then, or on Delete
  forever, it is gone for good: its words are blanked and `deleted_at` is set, so every
  device hears of it. The device of someone who may write there does this; a viewer's waits
  for the others. A top category is the owner's to remove.
* **Before 0002 is run** the notes wait on each device (see below), and nothing fails.

**Tables newer than the cloud.** `AppDatabase.baseTables` are the tables every project has. A
table a later phase adds comes with its own migration, which may not have been run yet. When
the cloud answers that such a table does not exist, its rows stay in the outbox without an
error and the table is asked about again later.

**Columns newer than the cloud.** `AppDatabase.laterColumns` names the columns a later phase
adds to a table that already syncs, with their defaults. When the cloud answers that one of
them does not exist (`PGRST204`, or `42703` from Postgres), rows that hold the default go up
without it, and the others stay in the outbox, not counted as changes to sync, while
everything else goes on. The column is asked about again after 30 minutes, or at the next
start.

## Lists (`0003_checklists.sql`)

A checklist item is a line (`note_blocks` row) of kind `check`, with `checked` and `indent`
(0 to 3), columns that exist since `0002`. The migration only adds `notes.checked_mode`
(`stay`, `bottom` or `hide`; `stay` by default), where ticked items show. It changes only the
showing, so it is one value for everyone who opens the note.

* **A tick is its item's row.** Ticking, indenting and moving change only the rows of the
  items concerned, never the note's row, so two people ticking different items of one list
  at once both keep their ticks.
* **Before 0003 is run** a note whose ticked items move to the bottom or hide keeps that on
  its device and waits to upload it; its lines, and every other note, sync as before.

## Reminders (`0004_reminders.sql`)

A reminder is one row of `reminders`: its note, its line (`block_id`, empty for the whole
note), whose it is (`user_id`, empty when it is for everyone who shares the category), the next
time (`at`), the repeat as text with its time of day and time zone (`clock`, `zone`), a last
day, and when it was done or snoozed. A repeat is worked out on the clock of whoever set it, so
every device gets the same next time.

* **Who may write.** Any member, a viewer too, their own. Only editors and the owner one for
  everyone. Nobody else can read a person's own reminders, the owner included.
* **Ringing is the device's work.** Each device sets its own notices from its rows; the cloud
  sends none and never puts a note's words in one.
* **Done** changes the row, so one for everyone is done for all once their devices sync. A
  snooze of one for everyone is kept on the device that snoozed.
* **Before 0004 is run** reminders work on each device and wait there; everything else syncs.

## Pictures, videos and files (`0005_files.sql`)

A picture, a video or a file is a line of kind `image`, `video` or `file` whose `text` is the
caption, and one row of `note_files` with the facts about it: name, type, size, shape, length,
`path` and `uploaded_at` (empty until its bytes are in the cloud). The bytes are never in a row.

* **The bucket.** `notes`, private, made by the migration. A path is
  `<account_id>/<note_id>/<file id>`. The rules read the top category from its first part:
  members read, the owner and editors add and remove, nobody changes a stored file. A path of any
  other shape is refused, and a `note_files` row can only name its own path.
* **The limit is 50 MB a file.** It is set in the migration (`file_size_limit` of the bucket,
  52428800) and in the app (`FileRules.maxBytes`, `lib/state/file_rules.dart`): change both
  together. Storage, Settings in the dashboard has a limit for the whole project as well; on the
  free plan it is 50 MB and cannot be raised.
* **Room on the free plan:** 1 GB of files for the project, everyone's together, and 5 GB of
  downloads a month (plus 5 GB from the cache) for the organization. As of December 2026; see
  https://supabase.com/pricing. When it is full, uploads wait on the device.
* **Upload** (`lib/services/files.dart`, `file_cloud.dart`). After a sync, one file at a time.
  Up to 6 MB in one request; more by Supabase's resumable uploads, in parts of 6 MB, so one cut
  off goes on where it was. The queue is in `file_uploads`, on the device only.
* **Download.** Pictures, and files up to 5 MB, by themselves; a bigger one when it is opened.
* **Removing.** When a note is gone for good, or 30 days after a line was removed, the app of
  someone who may edit there removes the bytes and empties the row, after a sync.
* **Before 0005 is run** files work on each device and wait there; everything else syncs.

## History and activity (`0006_history.sql`)

`note_versions` holds what a note said before a change: its title and its lines as JSON text
(`VersionLine` in `lib/state/versions.dart`), when it was kept, by whom and why (`edit`,
`restore`, `conflict`, `import`). `activity` holds who did what to which note or sub-category of
a shared category: ids and a verb, never a title or a note's words.

* **Written once.** A device sends a version or an entry once. After that the cloud lets only
  `deleted_at` be set (`keep_history`), and setting it blanks a version's words. `made_by` is
  the person signed in, whatever the device sent; an empty one stays empty (a conflict whose
  loser the device could not name).
* **Thinning** (decision 16) is the app's work, where the person may edit: all of the last day,
  one a day for a month, one a week for a year, 50 for a note (`Keeping.thin`). Days and weeks
  are counted in UTC, so every device thins the same ones. A thinned version keeps its row, empty
  and marked deleted, so the others hear of it. Entries of `activity` older than a year go too.
* **A note gone for good takes its versions with it:** the cloud blanks them when the note is
  blanked (`purge_versions`), and blanks a version that arrives for such a note later.
* **Conflicts** (decision 12). Before it uploads, a device asks the cloud for the notes and lines
  it has changed. One whose `changed_at` is not the stamp this device started from (kept in
  `sync_outbox.base`, with the words in `base_text`) was changed elsewhere too. The later change
  shows, as before; if the loser wrote words, they are kept as a version with reason `conflict`.
  This costs one more request in a sync that has note changes to send.
* **Size.** A version holds a whole note, so they go up and come down 20 at a time, and a long
  one is read from SQLite in pieces (Android reads no row over about 1 MB).
* **Before 0006 is run** versions and entries are kept on each device and wait there; everything
  else syncs, and conflicts are still found.

## Working together (`0007_together.sql`)

* **Who edited last.** `notes.edited_by` is the person signed in, whatever the device sent
  (`say_who_edited`). It changes only when `edited_at` does, so a pin or a move inside the top
  category names nobody. Empty means not known. A cloud without the column takes every note
  without it (`AppDatabase.looseColumns`).
* **Notices off.** `notice_mutes` holds a row for each top category a person chose about, which
  only they can read or write. `notify-changes` skips those with `muted` set.
* **What is new** to a person (the dots) is on the device alone, in `note_seen`.
* **Moving to another top category** needs nothing of its own in the cloud. Access is per top
  category, so the note is written there as new rows and the old ones are marked gone:
  1. On the device, in one transaction. The pairs of ids are kept in `moves`, and the old rows
     keep their words. For the person who moved it, it is done.
  2. The files are copied in storage (`file_copies`); one that is only on this device is sent
     from here. Undo can take the move back for eight seconds (`MoveRepository.undoFor`).
     Until both are over nothing of the move goes up, so for the others nothing has changed.
  3. What others changed in the old note meanwhile is carried over (`MoveRepository.carry`). Then
     the lines, files and history of the new note go up, which nobody sees without their note.
  4. One statement writes the new note's row and marks the old one gone (`CloudSync._settle`), so
     it is never in both places or in neither. Then the old rows are blanked, as for a note
     deleted forever.
  Closing the app at any point leaves the pairs in `moves`, and the next sync goes on from there.
  If the person may no longer write where the note was going, it goes back with what was written
  in it since. If they may no longer write where it came from, it stays in both.

## Private notes (`0008_lock.sql`)

`notes.private` is 1 for a note whose words show only after a check on the device it is opened
on, for every member of a shared category. `notes.private_at` is when that was last chosen, and
the two follow that stamp alone (`keep_later_note` in the cloud, `laterPrivate` on the device):
another device's edit, made before it had heard of it, never shows the words again.

It changes nobody's rights and encrypts nothing: the row and its lines are stored and read as
before. The lock itself, its times and the PIN's hash are settings of each device and are never
sent. Until this has run, notes sync without the two columns, and a private one waits on its
device.

## Templates and links (`0009_templates.sql`)

`notes.template` is 1 for a note kept to make new notes from, for every member of its category.
Nobody's rights change. An older app leaves the column as it is and lists a template among the
other notes. Until this has run, notes sync without the column, and a template waits on its
device.

A link to a note needs no migration: it is a range of kind `note` in `note_blocks.marks`, with
the other note's id in `url`. The words under it in `text` are the title at the last write of the
line, and each app shows the title the note has now. A link to a note of another top category is
stored with the words "A note you cannot open", so its title never reaches someone who may not
have that note.

## Formatting (no migration)

Formatting needs nothing new in Supabase. A line's kind (`h1`, `h2`, `bullet`, `number`, as
well as `text` and `check`) goes in `note_blocks.kind`, which `0002` checks only for shape, so
any later kind is kept. Styles inside a line go in `note_blocks.marks`, a column since `0002`:
a JSON list of ranges, each with `kind` (`bold`, `italic`, `underline`, `strike`, `link`),
`start`, `end` (letters as they are seen, so an emoji or a joined Urdu letter counts once) and
`url` for a link. `text` stays plain, so search and older apps read the words as they are. An
app that does not know a kind or a style keeps it and shows the words plainly.

## Order (no migration)

Order needs nothing new in Supabase either. A card dragged by hand, and Move to top or to
bottom, write the note's `position` (a real number, as since `0002`): the dragged note takes
a number between its new neighbours, and only when two neighbours have no room between them
does a short run of notes beside it get new numbers. Moving a category writes its
`parent_id` and `position`. Choices made many at once (pin, colour, move, archive, delete)
are ordinary changes to each note, so they sync one note at a time.

What stays on the device: the order chosen for each category and for the Archive, grid or
list, compact cards, the edited time on cards, the colour filter, and the key that sorts by
title (`note_keys` in `keepflow.db`, built again from the notes when missing).

Two devices offline can make a loop (A under B on one, B under A on the other). Every device
breaks it the same way, at the category whose change is the later one (`updated_at`, then
`id`), which goes directly into its top category. A device that may edit that top category
writes this to its database, so it syncs like any change. A viewer shows the same tree at
once, but until that change reaches it, the notes in those categories are left out of search
and the Archive.

## Search

Nothing to run: search has no migration. Its table (`note_search`) and the recent searches are
on the device alone, built from the notes there, and never uploaded.

## Sharing

People sign in with Google, so they are found by the address Google verified. A top category
is what is shared, with everything in it. In its menu, **Share** lets the owner pick **Can
edit** or **View only**, then either:

* **Invite by email.** The Gmail address is saved as a pending `account_members` row (offline
  too; it uploads with everything else). When that person opens KeepFlow, `my_invitations()`
  finds it and the bell and the Sharing page show it with **Accept** and **Decline**. The
  owner can invite again someone who declined.
* **Show a QR code.** `account_invites` holds a code for one category and role, valid for a
  day or until the owner stops it. It encodes `https://abbas357.github.io/keepflow/join/<code>`:
  the Android app scans it under Sharing, Scan QR code; any phone camera opens it in the web
  app. `invite_code_details()` says what it is for, and `join_with_code()` joins on Accept.

Editors and the owner add, rename, reorder and delete sub-categories; a viewer opens
everything and changes nothing. Only the owner renames, shares or deletes the top category.
These rules are kept in the database (row level security), not only on screen.

## Notifications

**Android, by Firebase push.** After uploading changes to a category shared with others, the app
calls the `notify-changes` function with the top categories they were in, and those among them
where a note was changed: at most once in ten minutes for each. It checks that the caller owns
or edits each one, then pushes "Ali changed a note in Work", or "Ali made changes in Work" for
its name, look or sub-categories, to the phones (`push_devices`) of the other members who have
not turned its notices off. It never sends what was changed: no title and no word of a note is
given to it. The words are in `message.ts`, beside `index.ts`; deploying takes both. Each phone registers its
Firebase token after sign-in and removes it on sign-out or when Settings, Changes in shared
categories is turned off.

**Web:** the browser shows a notice when a sync brings someone else's change, while the page
is open.

### Turning on Firebase push

1. **Firebase project.** At https://console.firebase.google.com, add a project named KeepFlow
   (Google Analytics is not needed).
2. **Android apps.** Add app, Android, twice: `com.finance.keepflow` (KeepFlow) and
   `com.finance.keepflow.dev` (KeepFlow Dev). Download `google-services.json` (it covers both)
   into `android/app/`. Builds apply the Google services plugin only when that file is there.
   It is git-ignored, so keep a copy with the signing key.
3. **Service account key.** Project settings, Service accounts, Generate new private key.
4. **Give it to the function.** Supabase dashboard, Edge Functions, Secrets: add
   `FIREBASE_SERVICE_ACCOUNT` with the whole JSON file as the value. Then delete the file.
5. **Rebuild the APK** (`dart tool/build.dart`).

## Deleting an account

Google Play requires a way to delete an account from inside the app and a public web address
for it. Both are here.

* **In the app:** Settings, Delete account, or the menu at the bottom of the sidebar. It asks
  to type DELETE first.
* **On the web:** https://abbas357.github.io/keepflow/delete-account/ (plain HTML,
  `web/delete-account/index.html`). This is the address for Play Console, Data safety.

`delete_my_account()` runs in one transaction: it removes invitations addressed to the person,
then the person from `auth.users`, which takes their profile, phones, memberships, QR codes and
every category they own (with every note in it, for everyone it was shared with). Notes they
wrote in other people's categories stay there. Storage does not remove files with the rows, so
each category that goes leaves its id and owner in `files_to_clear`, and the app removes its files
right after the server agrees. If the connection drops at that moment they stay; look for them
now and then, and remove the folder named after the id (Storage, notes):

```sql
select distinct c.account_id from public.files_to_clear c
  join storage.objects o on o.bucket_id = 'notes' and split_part(o.name, '/', 1) = c.account_id::text;
```

Then the app removes everything on the device. If the server cannot be reached,
nothing is removed.

## Usage statistics

Each install, signed in or not, reports a random id, its country and its platform
(`report_install`) when the build has a Supabase address. No name, address or note. Nobody can
read `installs` through the API; count it in the SQL editor:

```sql
select country, count(*) as installs from public.installs group by country order by 2 desc;
```

Settings, Usage statistics shows what was sent and deletes it (`delete_install`).

## Web updates

GitHub Pages lets browsers keep files for 10 minutes. After each build,
`tool/web_cache_bust.dart` gives the scripts versioned addresses (`main.dart.js?v=<commit>`),
so a plain refresh loads the new version, and the parts fetched later go into
`parts-<commit>/`. A service worker (`web/sw.js`) keeps the app's files on the device, so a
visit opens from disk and works offline. The running app checks `build_id.txt` and offers
**Reload** when a newer build is live; Reload waits for the new worker first
(`keepFlowReload` in `index.html`).
