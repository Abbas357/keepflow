# KeepFlow

Notes and lists that open at once, work offline, and sync through Supabase after Sign in with
Google. For Android and the web, in Flutter.

**Where it stands:** nothing of KeepFlow is built yet. This repository is a copy of the Cash
Flow project (a cash book) with safe settings, and the code is still Cash Flow's until Phase 1
of the build prompt strips it to the shell. See `docs/prompt/CHANGELOG.md`, "Before Phase 1".

## Building it

The plan is in `docs/prompt/`:

- `Prompt.md`: the main file, the list of phases and how to start one.
- `rules.md`: the rules every phase follows.
- `decisions.md`: the choices the phases build on. Read and approve these first.
- `phases/`: one file per phase.

To start a phase, open a new conversation in this project and paste:

```
Implement the next phase in docs/prompt/Prompt.md
```

## Running what is here

| Command | What it does |
| --- | --- |
| `flutter pub get` | Fetches the packages. |
| `flutter analyze` | Checks the code. |
| `flutter test` | Runs the tests. |
| `flutter run -d web-server --web-port 8080 --no-web-resources-cdn` | Runs the web app on http://localhost:8080. |
| `flutter build web --release --no-web-resources-cdn` then `python tool/serve_web.py` | Builds the release web app and serves it on http://127.0.0.1:8080. |

The Flutter version is the one in `.github/workflows/pages.yml`. In a Claude Code cloud
session, `bash tool/cloud_setup.sh` installs it.

Nothing is published by a push: the Pages workflow runs only when started by hand.
