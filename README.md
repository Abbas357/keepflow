# KeepFlow

Notes and lists that keep up with you. For Android and the web, in Flutter. It works offline,
and syncs through Supabase after Sign in with Google.

**Where it stands:** Phase 1 of 14 is done: the shell and its home screen. Notes come with
Phase 2.

## What it does now

- **Home is a screen of category tiles**, like a phone's apps screen. Each category has a
  name, an icon and a colour. The plus makes one; a tile opens it.
- **Categories nest as deep as you like.** Inside a category the plus adds a sub-category.
  The path ("Work > Meetings > Weekly") is at the top, each part a link; back goes up one
  level.
- **A tile's menu** (long press on a phone, right click or the small button on a computer):
  Rename, Icon and colour, Share, Delete. Tiles are dragged to a new place. Deleting asks
  first when there are sub-categories, and Undo brings it all back.
- **Search** in the top bar finds categories by name, where you are and everything under it.
- **Sharing:** a top category is shared, with everything in it, by Gmail address or QR code,
  as Can edit or View only.
- **Backup and restore** to a file; **cloud sync** after Sign in with Google.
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

Nothing is published by a push: the Pages workflow runs only when started by hand.

## Building it

The plan is in `docs/prompt/`:

- `Prompt.md`: the main file, the list of phases and how to start one.
- `rules.md`: the rules every phase follows.
- `decisions.md`: the choices the phases build on.
- `CHANGELOG.md`: what each finished phase left for the next ones.
- `phases/`: one file per phase.

To start the next phase, open a new conversation in this project and paste:

```
Implement the next phase in docs/prompt/Prompt.md
```
