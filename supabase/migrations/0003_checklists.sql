-- KeepFlow: checklists (Phase 3). Run after 0002_notes.sql. Safe to run twice: it only adds a
-- column that is not there yet.
--
-- A checklist item is a block of kind 'check', with the columns checked and indent that
-- note_blocks has had since 0002: nothing changes there. Each tick is a change to that block's
-- row only, so ticks made on two devices at once are all kept.
--
-- What it adds: notes.checked_mode, where a note's ticked items show: 'stay' (in place),
-- 'bottom' (at the bottom of their list, under "Ticked") or 'hide'. It changes only how the list
-- is shown. Checked by its form, not by a list, so an older app keeps a mode a newer one added.
--
-- Until this has run, an app from Phase 3 keeps syncing: a note whose mode is 'stay' goes up
-- without the column, and one with another mode waits on its device until it is here.

alter table public.notes
  add column if not exists checked_mode text not null default 'stay'
  check (checked_mode ~ '^[a-z0-9_]{1,32}$');

-- PostgREST reads the new column at once, not at its next restart.
notify pgrst, 'reload schema';
