# KeepFlow: Master Build Prompt

Status: nothing is built yet. The project is a copy of Cash Flow with safe settings
(`CHANGELOG.md`, "Before Phase 1"). The decisions in `decisions.md` are proposals: none is
approved until the user says so.

The one main file. You use it to start a phase; the agent uses it to find the current phase and
to record progress. It never holds a phase's content: each phase is its own file, and the agent
reads only one.

## What is being built

KeepFlow: notes and lists that open at once, work offline, and sync through Supabase after
Sign in with Google. It keeps the app shell of Cash Flow (the menu, settings, light and dark,
shared accounts with roles, sync, backup) and replaces the money with notes. It is aimed at a
long-time Google Keep user, and fixes Keep's gaps one by one (`decisions.md`).

## Start a phase

Open a new conversation in the project (or type `/clear`) and paste one line:

```
Implement the next phase in docs/prompt/Prompt.md
```

The agent takes the first phase below that is not Done, reads only that phase's file, builds
it, looks at its screens, updates the table, commits and pushes `main`, and stops. Its last
message gives you the exact line to paste into a new conversation for the phase after it.

One phase per conversation. Try the phase yourself and run the acceptance list at the end of its
file before starting the next one.

## Before Phase 1

1. Read `decisions.md`. Tick what you agree with, change what you do not, and add your own
   list of Google Keep's problems at its end. Phase 1 needs decisions 1 to 5 only.
2. Nothing else. Supabase and Google sign-in are set up after Phase 1, from the steps it
   writes in `docs/SUPABASE_SYNC.md`; until then the app runs on the device alone.

## Running it in the cloud

A phase can run as a Claude Code cloud session, so it carries on with this computer off.

One-time setup:
1. Open claude.ai/code, sign in, connect GitHub, and choose the repository `Abbas357/keepflow`.
   The Claude GitHub App must be installed on that repository, or pushes are refused.
2. In the environment's settings, paste the contents of `tool/cloud_setup.sh` as the setup
   script. It installs Flutter, which the cloud does not have. Leave network access on Limited.

For each phase: choose the branch `main`, paste the start line above, and watch or steer it
from claude.ai/code or the Code tab of the Claude phone app.

A cloud session starts from what is on GitHub and remembers nothing from earlier
conversations: everything it needs is in this folder and in `CLAUDE.md`. It cannot show the
running app, so it checks screens as pictures and in a headless browser, and you try each
phase on your own computer (`rules.md`, "Looking at the app").

Everything is built on `main`. Nothing is published until the release phase.

## Phases

Files are in `docs/prompt/phases/`. Status is Not started, Next, In progress (with
the last finished part) or Done (with the date).

| Phase | File | Status | Open |
| --- | --- | --- | --- |
| 1 The shell | `phase-01-shell.md` | Next | Decisions 1 to 5 |
| 2 Notes | `phase-02-notes.md` | Not started | Decisions 6, 8, 9, 10, 12 |
| 3 Checklists | `phase-03-checklists.md` | Not started | Decisions 6, 11, 12 |
| 4 Formatting | `phase-04-formatting.md` | Not started | Decision 7 |
| 5 Labels and order | `phase-05-labels-order.md` | Not started | Decisions 13, 14 |
| 6 Search | `phase-06-search.md` | Not started | Decision 15 |
| 7 Reminders | `phase-07-reminders.md` | Not started | Decision 17 |
| 8 Images | `phase-08-images.md` | Not started | Decisions 5, 18 |
| 9 History and undo | `phase-09-history.md` | Not started | Decision 16 |
| 10 Working together | `phase-10-together.md` | Not started | Decisions 1, 12, 19 |
| 11 Lock | `phase-11-lock.md` | Not started | Decisions 5, 20 |
| 12 Import and export | `phase-12-import-export.md` | Not started | Decisions 5, 21 |
| 13 Links, templates, quick capture | `phase-13-links-templates.md` | Not started | Decisions 22, 23 |
| 14 Release | `phase-14-release.md` | Not started | Decision 4 |

Stages: the base (1), writing (2 to 4), finding (5 and 6), around a note (7 to 9), with other
people (10), keeping it safe and free to leave (11 and 12), speed-ups (13), release (14).

Phases 1 to 4 are built in their order. Phases 5 to 13 each need only 1 to 4 before them, so
their order can be changed by moving rows in this table. Phase 14 is last.

After Phase 2 the app is usable for plain notes; after Phase 4 for daily use by one person.

## Not in this round

Drawings, voice notes, place reminders, a public link to a note, a home screen widget, end to
end encryption, and typing by several people in the same block at the same moment. Each is
left out on purpose (`decisions.md`); ask for a new phase to add one.
