# Phase 1: The shell and categories

Goal: the project stops being a cash book. What is left is KeepFlow's shell with its home
screen: categories shown like apps, which can be made, nested as deep as wanted and shared.
It opens, signs in with Google, syncs, backs up, and has nowhere to write a note yet.

This phase removes far more than it adds. It runs before any note exists, so rule 1's
"never rewrite" does not apply yet: the database and the migrations start again from 1.
Decisions 1 to 5 in `decisions.md` apply, with 9 for deleting a category and 10 for the
colours of tiles.

Work in this order, and keep `flutter analyze` clean after each part: remove the account
types, remove the cash book, rename, start the database and migrations again, then Home and
categories, the docs and the pictures.

## 1.1 What goes

- **Every account type** and the machinery for types: `AccountType`, the type grid in New
  account, "Soon" tiles, the notice for a type this version cannot open, `lib/ui/parts.dart`'s
  type entries, `typeReports`, `dueSources`. Their folders under `lib/ui/` (bills, bookings,
  clinic, committee, debt, dues, fees, grocery, group, invoices, project, rent, savings, shop,
  staff), their models, repositories, state, PDF services, tests, pictures and the type icons
  in `assets/icons/types/`.
- **The cash book**: entries and their history, Cash In and Cash Out, the calculator, transfers,
  periods, the summary panel, insights, account summary, transactions, PDF and CSV, the
  activity log (history comes back for notes in Phase 9), every report page and the report
  framework (`ReportView`, `ReportDoc`, `PdfReport`, the PDF door), charts.
- **People**: the `people` table, the contact picker and its Android code in `MainActivity`,
  Send a reminder, receipts.
- **Money in settings**: currency, symbol, number grouping, decimals, "Tell the other person".
  `Fmt` keeps dates and times only. The device region lookup goes if nothing else uses it,
  with its Android code and `tool/make_zone_countries.py`.
- **Ads** (decision 2): `lib/services/ads/`, the `google_mobile_ads` package, the AdMob
  meta-data in `AndroidManifest.xml`, "Ad privacy choices" in Settings.
- **The barcode beep and scanner feedback** of the Shop. The QR scanner for invitations stays.
- **The account switcher and the Accounts page.** Home (1.5) does their work: it is where a
  category is made, opened, renamed, reordered and deleted.
- **Cloud**: every migration in `supabase/migrations/` and the function `notify-debts`.
- **Packages** no longer used after the above (expect `fl_chart`, `pdf`, `printing`,
  `google_mobile_ads`, perhaps `image_picker`): out of `pubspec.yaml`. `mobile_scanner` and
  `file_picker` stay if invitations and backup still use them.
- Words: no "Cash Flow", `cash_flow` or `cashflow` is left in a name, a string, a comment, a
  file name or a platform folder, except where `CLAUDE.md`, `rules.md` and `CHANGELOG.md` name
  Cash Flow as the other app. None of the app's own classes, files, tables, columns or
  addresses is named for a ledger, cash, an entry, an amount or a currency (Dart's own
  `MapEntry` and the like are not the app's).

## 1.2 What stays, renamed where it carries a money word

- Start-up (`main.dart`, `boot.dart`, `app.dart`), the router, the theme (light and dark),
  responsive helpers, date helpers, the split download (`Part`, `PartView`) for later screens.
- The database layer: `AppDatabase` with `sync_outbox`, `sync_meta` and the outbox triggers;
  the web and device database factories.
- Accounts as top categories (decision 1): create, rename, reorder, delete; members and
  roles; invite by email and by QR, join by link or scan; the sharing pages; the
  notifications page and bell. On screen every "account" becomes "category". A new person
  gets one category, "My notes", where Cash Flow made "Personal".
- `LedgerRepository` becomes `AppRepository` and `LedgerController` becomes `AppController`,
  each holding only what is left: categories at both levels, members, invitations, the
  profile, backup and restore, erase. `context.cash` becomes `context.tone` with only the
  colours still used, and the ten colours of decision 10.
- Sync (`cloud_sync.dart`), Sign in with Google and its popup, the profile, Delete my account
  (the page in the app and `web/delete-account/`), push (`push.dart`, the function
  `notify-changes`, both still optional without Firebase), local notices (`notifier.dart`),
  the reminder scheduler (`reminders.dart`) with no source yet, the update check, the
  anonymous install count, the welcome popup with new words.
- The menu: Home, then Manage (Sharing, Backup and restore), then App (Settings, Help). Menu
  search, the profile footer, Ctrl+K and Ctrl+B.
- Settings: name, theme, week starts on, notices for changes in shared categories, privacy
  policy, erase everything on this device, the install count switch.
- Backup and restore (now with sub-categories), Help and How to use (rewritten for what
  exists now), the privacy policy and its generator.
- Tools: `cloud_setup.sh`, `serve_web.py`, `web_cache_bust.dart`, `build.dart`, `dev.dart`,
  `make_icons.dart`, `inline_logo.dart`, `make_privacy_html.dart`, `measure_start.mjs`.

## 1.3 The name

- "KeepFlow" everywhere a person reads the app's name: web title, manifest, `sw.js` cache
  names, the auth callback page, Windows, macOS, Linux and iOS project files and bundle ids
  (`com.finance.keepflow`), the method channels that remain.
- Tagline: "Notes and lists that keep up with you".
- **A mark of its own.** Cash Flow's wallet icon must not ship. Draw a simple KeepFlow mark as
  SVG in the green palette (`assets/brand/logo.svg`): a note sheet with a folded corner and a
  flowing line, readable at 24 px. Make the app icons from it with `tool/make_icons.dart`.
  It is not Google Keep's light bulb, shape or yellow.

## 1.4 Database and cloud, from 1

- Local database: file `keepflow.db`, version 1, with `accounts` (now with `icon`, `color`
  and `trashed_at`), `account_members`, `categories` (`rules.md`, "The data model"),
  `sync_outbox`, `sync_meta` and what the shell's own features need. No upgrade steps.
  `categories` is synced like `accounts`.
- One migration, `supabase/migrations/0001_shell.sql`, written fresh from what Cash Flow's
  0001 to 0008 came to for the tables that stay: profiles, accounts, members with
  `account_role`, invitations by email and QR, push devices, installs, delete my account, the
  hardened functions, row level security, `touch_updated_at`, realtime. To these it adds
  `categories`: members read, editors and owners write, and a `parent_id`, when set, must be
  a category of the same account. Nothing about entries. Try it as `rules.md`, "Trying a
  migration", says.
- `docs/SUPABASE_SYNC.md` rewritten for KeepFlow: how to make the new Supabase project
  (decision 3), run 0001, set up Google sign-in with its redirect addresses, deploy
  `notify-changes`, and give the build `SUPABASE_URL` and `SUPABASE_KEY` (as
  `--dart-define`, and where the Pages workflow reads them). The key is a publishable one
  and may be committed as the default once the user has made the project.

## 1.5 Home and categories

Decision 1. One screen shows any place (`rules.md`, "The data model"): Home, a top category,
or a sub-category at any depth. It is written once and takes the place it shows.

- **Home**: the top categories as tiles in a grid, like a phone's apps screen: four across
  on a phone, more as the screen widens, never stretched. A tile is a rounded square in the
  category's colour with its icon, and the name under it on up to two lines. A shared
  category carries a small people mark. (The count of notes on a tile comes with Phase 2.)
- **The top bar**: the menu button, the title, the search box and the plus. On Home the
  title is "KeepFlow". Inside a category it is a back arrow and the path ("Work > Meetings"),
  each part a link; on a phone, the category's name with the path above it in small.
- **The plus** adds a category where the person is: a top category on Home, a sub-category
  inside one. A small sheet asks for the name, an icon from the set and a colour, with the
  cursor in the name. Nothing else is asked.
- **Opening a tile** shows that category: its sub-categories as the same tiles, then the
  place where its notes will be. Sub-categories are optional and have no limit of depth.
  Back, Esc and the phone's back button go up one level.
- **A tile's menu** (a long press on a phone; a right click or a small button on desktop):
  Rename, Icon and colour, Share (a top category only: it opens the shell's sharing page),
  Delete. A tile is dragged to reorder it among its siblings. The order of sub-categories
  syncs (`position`); the order of the tiles on Home is the person's own on that device, as
  the shell keeps it for accounts.
- **Roles**: the owner alone renames, shares or deletes a top category, as in the shell.
  Editors and the owner add, rename, reorder and delete sub-categories. A viewer sees the
  tiles and opens them, and sees no plus and no menu entry that would fail (rule 4). Inside
  a sub-category, Share says it is shared through its top category, by name.
- **Deleting** (decision 9) puts the category in the trash, with every sub-category in it:
  `trashed_at` is set and it shows nowhere. It asks first when there are sub-categories, and
  says how many go with it. Undo shows for a few seconds. The Trash page, where it can be
  brought back later, comes with Phase 2 and will list what was deleted in this phase.
- **Names**: unique among siblings, whatever the capitals; up to 60 characters; any script
  (rule 6).
- **Icons**: about 60 of Flutter's own rounded Material icons for everyday subjects (home,
  work, shopping, money, travel, health, study, ideas, food, family and the like), listed in
  `lib/core/category_icons.dart` and stored by a name of the app's own, not by a code
  number. A name this version does not know shows a plain folder.
- **Colours**: the ten of decision 10, stored by name and tuned for light and dark. Notes
  use the same ten from Phase 2.
- **Addresses**: `/` is Home, `/c/<account id>` a top category, `/c/<account id>/<category
  id>` a sub-category. A refresh on the web, and a link, open the same place.
- **Search** (decision 25): in this phase the box in the top bar finds categories by name,
  in the place the person is and everything under it, each shown with its path. On Home it
  looks in every category. Phase 2 adds notes to it.
- **Empty states**: inside a category with nothing in it, "Nothing here yet" and one line:
  the plus adds a sub-category, and notes arrive with the next update. No button that does
  nothing: the button for a new note comes with Phase 2. If every top category was deleted,
  Home says so and points to the plus.
- **The tree** is plain code apart from the screens, in `lib/state/`: the children of a
  place in order, the path of a place, everything under a place, and the position for a
  tile dropped between two others.

## 1.6 Tests, pictures, docs

- Tests: keep, renamed and trimmed, the ones that guard the shell: the outbox and sync against
  the fake cloud (now with sub-categories), a viewer cannot write, delete my account, the
  install count, the privacy policy and its web page being in step, backup and restore. Add
  two: a fresh database is version 1 with the shell's tables only; and the tree (children in
  order, the path, everything under a place, a tile dropped between two others, deleting
  with what is under it). Delete every other test.
- `test/screenshots_test.dart`: Home with one tile and with many, a category with
  sub-categories, a category three levels deep, the new category sheet, a tile's menu, the
  menu, Sharing, Settings, Backup, Help and the welcome popup, phone and desktop, light and
  dark.
- `README.md` rewritten for KeepFlow: what it is, how to run, build and test it. No feature
  that does not exist yet is described.
- `CLAUDE.md` checked against what is true after this phase.

## Acceptance criteria

- [ ] `grep -ril "cash" lib test web android ios linux macos windows tool supabase pubspec.yaml`
      finds nothing, and nothing of the app's own in `lib` is named for a ledger, an entry, an
      amount or a currency.
- [ ] No account type, report, PDF, chart, ad or people code is left, and `pubspec.yaml` has
      no package that nothing imports.
- [ ] The app opens on Home with one tile, "My notes". The plus adds a category with a name,
      an icon and a colour; it can be renamed, given another icon and colour, dragged to a
      new position and deleted, in light and dark, on phone and desktop.
- [ ] Inside "Work" the plus adds "Meetings", inside that "Weekly", inside that "2026": four
      levels open, the path names each, and back goes up one at a time. A refresh on the web
      stays in the same place.
- [ ] Two categories of one name under the same parent are refused; the same name under two
      parents is allowed.
- [ ] Typing "meet" in the search box on Home finds "Meetings" and shows "Work > Meetings";
      inside "My notes" it is not found.
- [ ] Deleting "Work" asks, names how many sub-categories go with it, and Undo brings all of
      it back in place.
- [ ] With no Supabase address in the build, Sign in is hidden and nothing tries the network.
- [ ] Against the fake cloud in the tests, a top category, its members and its sub-categories
      upload and download, a viewer cannot write, and an invitation joins a second person,
      who then sees the sub-categories.
- [ ] `0001_shell.sql` runs on a clean Postgres with Supabase's parts stubbed, runs twice, and
      its rules refuse a stranger, a viewer's write, and a sub-category whose parent is in
      another account.
- [ ] Backup then erase then restore gives the same categories back, at every depth.
- [ ] The app's icon and logo are KeepFlow's own.
- [ ] `flutter analyze` is clean, `flutter test` passes, `flutter build web --release
      --no-web-resources-cdn` succeeds, and `main.dart.js` is smaller than before the phase
      (record both sizes).
- [ ] `docs/SUPABASE_SYNC.md` tells the user, step by step, how to set up the new project.
