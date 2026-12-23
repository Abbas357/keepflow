# KeepFlow: Master Build Prompt

Status: all 14 phases are built, and version 1.0.0 is ready. Publishing it is the user's to do:
`docs/RELEASE.md`. The project began as a copy of Cash Flow (`CHANGELOG.md`, "Before Phase 1").
On 2026-12-21 the user set the shape of the app and approved decisions 1, 13, 18, 24 and 25 in
`decisions.md`. The other decisions are proposals until the user says so.

The one main file. You use it to start a phase; the agent uses it to find the current phase and
to record progress. It never holds a phase's content: each phase is its own file, and the agent
reads only one.

## What is being built

KeepFlow: notes and lists that open at once, work offline, and sync through Supabase after
Sign in with Google. Home is a screen of category tiles, like a phone's apps screen. A
category holds sub-categories, as deep as the person wants, and notes. A note holds text,
lists, pictures, video and files. A long list of notes is shown in numbered pages, and the
search box knows which category it is in.

It keeps the app shell of Cash Flow (the menu, settings, light and dark, shared accounts with
roles, sync, backup) and replaces the money with notes. It is aimed at a long-time Google
Keep user, and fixes Keep's gaps one by one (`decisions.md`).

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
   list of Google Keep's problems at its end. Phase 1 needs decisions 1 to 5, 9 and 10. Of
   these, 1 is approved; Phase 1 asks about the others that are not ticked by then.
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

Everything is built on `main` and pushed only to `main` (`rules.md`, 13), whatever branch the
cloud session was given. Every push to `main` is published as the web app.

## Phases

Files are in `docs/prompt/phases/`. Status is Not started, Next, In progress (with
the last finished part) or Done (with the date). Open lists the decisions a phase builds on
that the user has not approved yet.

| Phase | File | Status | Open |
| --- | --- | --- | --- |
| 1 The shell and categories | `phase-01-shell.md` | Done (2026-12-21) | |
| 2 Notes | `phase-02-notes.md` | Done (2026-12-21) | |
| 3 Checklists | `phase-03-checklists.md` | Done (2026-12-21) | |
| 4 Formatting | `phase-04-formatting.md` | Done (2026-12-21) | |
| 5 Order and many at once | `phase-05-order.md` | Done (2026-12-21) | |
| 6 Search | `phase-06-search.md` | Done (2026-12-22) | |
| 7 Reminders | `phase-07-reminders.md` | Done (2026-12-22) | |
| 8 Images, video and files | `phase-08-files.md` | Done (2026-12-22) | |
| 9 History and undo | `phase-09-history.md` | Done (2026-12-22) | |
| 10 Working together | `phase-10-together.md` | Done (2026-12-22) | |
| 11 Lock | `phase-11-lock.md` | Done (2026-12-23) | |
| 12 Import and export | `phase-12-import-export.md` | Done (2026-12-23) | |
| 13 Links, templates, quick capture | `phase-13-links-templates.md` | Done (2026-12-23) | |
| 14 Release | `phase-14-release.md` | Done (2026-12-23) | |

Stages: the base (1), writing (2 to 4), finding (5 and 6), around a note (7 to 9), with other
people (10), keeping it safe and free to leave (11 and 12), speed-ups (13), release (14).

Phases 1 to 4 are built in their order. Phases 5 to 13 each need only 1 to 4 before them, so
their order can be changed by moving rows in this table. Phase 14 is last.

After Phase 1 the home screen and its categories can be tried. After Phase 2 the app is
usable for plain notes; after Phase 4 for daily use by one person.

## Not in this round

Labels (a note in several categories at once), sharing one sub-category alone, drawings,
recording sound in the app, a still picture made from a video, place reminders, a public link
to a note, a home screen widget, end to end encryption, and typing by several people in the
same block at the same moment. Each is left out on purpose (`decisions.md`); ask for a new
phase to add one.
