# Phase 1: The shell

Goal: the project stops being a cash book. What is left is KeepFlow's empty shell: it opens,
has notebooks that can be shared, signs in with Google, syncs, backs up, and has nowhere to
write a note yet.

This phase removes far more than it adds. It runs before any note exists, so rule 1's
"never rewrite" does not apply yet: the database and the migrations start again from 1.
Decisions 1 to 5 in `decisions.md` apply.

Work in this order, and keep `flutter analyze` clean after each part: remove the account
types, remove the cash book, rename, start the database and migrations again, then the home
screen, the docs and the pictures.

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
- Accounts as notebooks (decision 1): create, rename, reorder, delete, switch; members and
  roles; invite by email and by QR, join by link or scan; the sharing pages; the notifications
  page and bell. On screen every "account" becomes "notebook". A new person gets one
  notebook, "My notes", where Cash Flow made "Personal".
- `LedgerRepository` becomes `AppRepository` and `LedgerController` becomes `AppController`,
  each holding only what is left: notebooks, members, invitations, the profile, backup and
  restore, erase. `context.cash` becomes `context.tone` with only the colours still used.
- Sync (`cloud_sync.dart`), Sign in with Google and its popup, the profile, Delete my account
  (the page in the app and `web/delete-account/`), push (`push.dart`, the function
  `notify-changes`, both still optional without Firebase), local notices (`notifier.dart`),
  the reminder scheduler (`reminders.dart`) with no source yet, the update check, the
  anonymous install count, the welcome popup with new words.
- The menu: Home, then Manage (Notebooks, Sharing, Backup and restore), then App (Settings,
  Help). Menu search, the profile footer, Ctrl+K and Ctrl+B.
- Settings: name, theme, week starts on, notices for changes in shared notebooks, privacy
  policy, erase everything on this device, the install count switch.
- Backup and restore, Help and How to use (rewritten for what exists now), the privacy policy
  and its generator.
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

- Local database: file `keepflow.db`, version 1, with `accounts`, `account_members`,
  `sync_outbox`, `sync_meta` and what the shell's own features need. No upgrade steps.
- One migration, `supabase/migrations/0001_shell.sql`, written fresh from what Cash Flow's
  0001 to 0008 came to for the tables that stay: profiles, accounts, members with
  `account_role`, invitations by email and QR, push devices, installs, delete my account, the
  hardened functions, row level security, `touch_updated_at`, realtime. Nothing about entries.
  Try it as `rules.md`, "Trying a migration", says.
- `docs/SUPABASE_SYNC.md` rewritten for KeepFlow: how to make the new Supabase project
  (decision 3), run 0001, set up Google sign-in with its redirect addresses, deploy
  `notify-changes`, and give the build `SUPABASE_URL` and `SUPABASE_KEY` (as
  `--dart-define`, and where the Pages workflow reads them). The key is a publishable one
  and may be committed as the default once the user has made the project.

## 1.5 The home screen

The notebook switcher at the top as before, the menu, and an empty state in the middle:
"No notes yet" with one line saying notes arrive with the next update. No button that does
nothing. On a wide screen the same, centred. Phase 2 replaces it.

## 1.6 Tests, pictures, docs

- Tests: keep, renamed and trimmed, the ones that guard the shell: the outbox and sync against
  the fake cloud, a viewer cannot write, delete my account, the install count, the privacy
  policy and its web page being in step, backup and restore. Add one: a fresh database is
  version 1 with the shell's tables only. Delete every other test.
- `test/screenshots_test.dart`: the home screen, the menu, Notebooks, New notebook, Sharing,
  Settings, Backup, Help and the welcome popup, phone and desktop, light and dark.
- `README.md` rewritten for KeepFlow: what it is, how to run, build and test it. No feature
  that does not exist yet is described.
- `CLAUDE.md` checked against what is true after this phase.

## Acceptance criteria

- [ ] `grep -ril "cash" lib test web android ios linux macos windows tool supabase pubspec.yaml`
      finds nothing, and nothing of the app's own in `lib` is named for a ledger, an entry, an
      amount or a currency.
- [ ] No account type, report, PDF, chart, ad or people code is left, and `pubspec.yaml` has
      no package that nothing imports.
- [ ] The app opens to an empty home in a notebook called "My notes". A notebook can be made,
      renamed, reordered, switched and deleted, in light and dark, on phone and desktop.
- [ ] With no Supabase address in the build, Sign in is hidden and nothing tries the network.
- [ ] Against the fake cloud in the tests, a notebook and its members upload and download, a
      viewer cannot write, and an invitation joins a second person.
- [ ] `0001_shell.sql` runs on a clean Postgres with Supabase's parts stubbed, runs twice, and
      its rules refuse a stranger and a viewer's write.
- [ ] Backup then erase then restore gives the same notebooks back.
- [ ] The app's icon and logo are KeepFlow's own.
- [ ] `flutter analyze` is clean, `flutter test` passes, `flutter build web --release
      --no-web-resources-cdn` succeeds, and `main.dart.js` is smaller than before the phase
      (record both sizes).
- [ ] `docs/SUPABASE_SYNC.md` tells the user, step by step, how to set up the new project.
