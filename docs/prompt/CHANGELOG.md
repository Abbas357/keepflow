# Changelog

One short section per finished phase: what later phases can rely on, and what was left open. It
records only what still stands; the full story is in `git log`. Phase status is in `Prompt.md`.

## Before Phase 1 (2026-12-21)

The project is Cash Flow's files at its commit `df87b43` (branch `account-types`, all 22 of its
phases done), with no history, and these changes only:

- Supabase: `CloudConfig.url` and `publishableKey` default to empty, so `CloudConfig.enabled`
  is false: the app runs on the device alone and never reaches Cash Flow's project. The web
  address for invitations is `https://abbas357.github.io/keepflow/`, the sign-in return
  scheme `com.finance.keepflow` (`.dev` for debug builds).
- Android: package and namespace `com.finance.keepflow`, label "KeepFlow" ("KeepFlow Dev" for
  debug), `MainActivity` moved to that package. Its two method channels still carry the old
  name (`com.finance.cash_flow/region`, `/contacts`) on both sides.
- Ads: Google's public test ids in place of Cash Flow's AdMob app and banner ids.
- The Pages workflow runs only by hand and builds with `--base-href /keepflow/`.
- The Dart package is `keepflow` (`package:keepflow/...`), version `0.1.0+1`.
- Cash Flow's build prompt (`docs/prompt/` there) was not brought over; this folder replaces
  it. `docs/SUPABASE_SYNC.md` and `README.md`'s body still describe Cash Flow until Phase 1.

The plan was changed the same day, before any phase ran: Home is a screen of category tiles
with sub-categories to any depth in place of notebooks and labels, notes also hold video and
files, long lists come in numbered pages, and search knows which category it is in
(decisions 1, 13, 18, 24 and 25). No code was changed for it.

Everything else is still Cash Flow: its 14 account types, its 23 cloud migrations, its tests
(`flutter analyze` clean, `flutter test` passing on 2026-12-21) and its words on screen. Not
brought over because they were never in git: `android/key.properties`, the release keystore
and `android/app/google-services.json`. KeepFlow needs its own.
