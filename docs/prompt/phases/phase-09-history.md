# Phase 9: History and undo

Goal: nothing written is ever really gone. A person can see what a note said before, who
changed it, and take it back.

Decisions 12 and 16 in `decisions.md` apply.

## 9.1 Table

- `note_versions`: `id`, `account_id`, `note_id`, `made_at`, `made_by`, `reason` (`edit`,
  `restore`, `conflict`, `import`), `title`, `content` (the blocks as JSON: kind, text,
  marks, checked, indent, and for a picture, a video or a file its file id), and the usual
  stamps.
- Local version up by one; one migration; synced; policies as on `notes`.

## 9.2 When a version is kept

- When a note that was changed is closed, or the app goes to the background. While one
  person keeps editing, at most one version every ten minutes.
- Before a version is put back, so putting back can itself be undone.
- When sync brings a change to a block this device had also changed and not yet uploaded:
  the words that lose are kept as a version marked "conflict" (decision 12). This closes the
  item Phase 2 left open.
- The version holds the note as it was before the change, so the first edit of an old note
  keeps what it said.

## 9.3 How long

Decision 16: everything from the last day; then one a day for a month; then one a week up to
a year; never more than 50 for a note. The thinning is a plain function. A version that is
thinned out, or older than a year, is gone for good as `rules.md` defines it. A note deleted
forever takes its versions with it.

## 9.4 Seeing and taking back

- "History" in the note's menu: the versions, newest first, each with the time and the
  person, and a mark on conflicts.
- A version opens read only, with what changed since: lines added, lines removed, and the
  words changed inside a line. "Show changes" can be turned off to read it plainly.
- "Put this version back" for editors, and "Copy" for anyone who can read it.
- A picture, a video or a file removed since then shows again if it is still kept, else a
  placeholder saying it is gone.

## 9.5 Undo while writing

- Ctrl+Z and Ctrl+Y (or Ctrl+Shift+Z), and two buttons on the phone's toolbar. One step is
  one thing the person did: a run of typing, a split, a join, a move, a tick, a format, a
  removed block, "Delete ticked".
- Undo only undoes this person's own steps in this sitting; a change that came by sync is
  never undone by it.
- After the note is closed, History is the way back.

## 9.6 Who did what

- An Activity page for a shared top category: who made, changed, moved, archived, deleted or
  restored which note or sub-category, and when. Titles and names only, never a note's text.
- Help: a topic. Pictures: History, a version with its changes, a conflict, Activity, phone
  and desktop, light and dark.

## Acceptance criteria

- [ ] A note changed on Monday and again on Tuesday shows both earlier versions, and Monday's
      can be put back; putting back can be undone from History.
- [ ] Two devices offline change the same line: after sync the later one shows, and the
      other is in History as a conflict with its words whole.
- [ ] A version shows its changes: a line added, a line removed, two words changed.
- [ ] Sixty versions over two years thin to the schedule, and never more than 50.
- [ ] Ctrl+Z after "Delete ticked" brings every item back in place; Ctrl+Y removes them
      again.
- [ ] Undo does not undo a change another person made in the meantime.
- [ ] A viewer can read History and copy from it, and cannot put a version back.
- [ ] Tests cover when a version is kept, the conflict, the thinning, the changes between
      two versions, the undo steps, and the database upgrade.
- [ ] Notes from earlier phases read exactly as before (rule 1).
