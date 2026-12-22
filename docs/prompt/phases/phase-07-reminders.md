# Phase 7: Reminders

Goal: a note, or one line of a list, comes back at the right time, as often as needed.

Decision 17 in `decisions.md` applies. The shell has the scheduler (`reminders.dart`) and the
local notices (`notifier.dart`): on Android they are set on the phone, so they arrive with the
app closed and offline; on the web they show while the app is open.

## 7.1 Table

- `reminders`: `id`, `account_id`, `note_id`, `block_id` (empty for the whole note),
  `user_id` (whose it is; empty when it is for everyone who shares the category), `at` (the
  next time), `repeat` (the rule as text, empty for once), `until` (a day, optional),
  `done_at`, `snoozed_until`, `created_by`, and the usual stamps.
- Local version up by one; one migration; synced.
- Policies: any member, a viewer too, may write reminders that are their own (`user_id` is
  theirs). Only editors and owners may write one for everyone.

## 7.2 Times

Plain functions, apart from the screens:

- Repeats: daily, weekdays, weekly on chosen days, monthly, yearly, every N days or weeks.
- "Monthly" on the 31st falls on the last day of shorter months. A time of 9:00 stays 9:00
  on the clock when the clocks change.
- Done on a repeating reminder moves it to its next time; on a single one it ends it.
- Snooze: 10 minutes, 1 hour, this evening, tomorrow morning, or a time picked.
- "Morning", "afternoon" and "evening" are times set in Settings (8:00, 13:00, 18:00 to
  start with).

## 7.3 Setting one

- A bell in the note: quick choices (later today, tomorrow morning, next week), a date and
  time, a repeat, and "for everyone who shares this category" when the note's top category
  is shared and the person may edit. The note lists its reminders; each can be changed or
  removed.
- A checklist item has a small bell of its own: the notice names the item.
- A note or an item can hold several reminders.

## 7.4 When it rings

- The notice shows the note's title (or the item's text) and its category. It is made on the
  device; no note text passes through a server (rule 10).
- From the notice: Done, Snooze, and a tap opens the note at that line.
- Missed while the phone was off: shown when it starts again, once.
- A reminder for everyone rings for each member on their own devices; Done by one person is
  done for all, a snooze is that person's own.

## 7.5 Seeing them

- A Reminders page in the menu: overdue, today, coming up, done, from every category, each
  with its path.
- A reminder on a note that is in the trash, or in a trashed category, does not ring.
- A small chip with the time on the card and in the note; red when overdue.
- Search gets its "has a reminder" filter (Phase 6 left the place).
- Help: a topic, saying how notices behave on Android and on the web. Pictures: the bell
  sheet, the Reminders page, chips on cards, phone and desktop, light and dark.

## Acceptance criteria

- [x] One note has three reminders, and one of its checklist items has its own.
- [x] "Weekly on Monday and Thursday at 9:00", marked done on a Monday, next rings on
      Thursday at 9:00.
- [x] "Monthly on the 31st" rings on the 30th of April and the 28th or 29th of February.
- [x] Snooze for an hour rings once more an hour later and leaves the repeat as it was.
- [x] My own reminder never rings for another member; one for everyone rings for all, and
      Done by one ends it for all.
- [x] A viewer can set a reminder of their own on a note they cannot edit.
- [x] On Android a reminder rings with the app closed and the phone offline (the scheduler
      is given the right times in a test; a real phone is the user's to try).
- [x] Tests cover every repeat's next time, the clock change, snooze, done, mine and
      everyone's, and the database upgrade.
- [x] Notes from earlier phases read exactly as before (rule 1).
