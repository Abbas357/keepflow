# KeepFlow

An offline-first notes app in Flutter for Android and the web, synced to Supabase. It began
as a copy of the Cash Flow project and is its own app.

- **Work follows the build prompt in `docs/prompt/`.** Start at `docs/prompt/Prompt.md`.
  The rules for every phase are in `docs/prompt/rules.md`: read that file before building.
  One phase per conversation, on the branch `main`.
- **Shape.** Home is a screen of category tiles, like a phone's apps screen. Categories nest
  as deep as wanted, a note lives in exactly one, and a top category is what is shared
  (`docs/prompt/decisions.md`, 1 and 13).
- **A large new request gets a written prompt first.** Add it to `docs/prompt/` and wait for
  the user's approval before building anything.
- **Push only to `main`.** Never work on or push to another branch, a cloud session's own
  `claude/` branch included, and open no pull request (`docs/prompt/rules.md`, rule 13).
- **Every push to `main` is published** to https://abbas357.github.io/keepflow/ (since
  2026-12-23). Run `flutter analyze` and `flutter test` before pushing: the Pages workflow does not.
- **Never touch Cash Flow.** Not its repository, its Supabase project, its package id
  (`com.finance.cash_flow`), its AdMob ids or its Play listing.
- **Commit messages are plain.** No `Co-Authored-By` line and no other attribution line.
- **Look:** green palette, no gradients, light and dark themes, phone and desktop layouts. No
  em dashes in any text, in the app or in the docs. Its own look, never Google Keep's.
- **Flutter version:** the one in `.github/workflows/pages.yml`. If `flutter` is not installed
  (a cloud session), run `bash tool/cloud_setup.sh`.
