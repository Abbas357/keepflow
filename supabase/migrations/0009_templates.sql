-- KeepFlow: templates (Phase 13). Run after 0008_lock.sql. Safe to run twice: it only adds one
-- column that is not there yet.
--
-- What it adds: notes.template, 1 for a note kept to make new notes from. It stays in its
-- category, so everyone who shares that category has it, and shows on the Templates page and not
-- among the notes. A link from one note to another needs nothing here: it is one of the marks of
-- a line (note_blocks.marks), which this project keeps as it is written.
--
-- It changes nobody's rights: the row is read and written as before, by the same people. An app
-- from before Phase 13 does not send the column and so leaves it as it is; it lists a template
-- among the other notes.
--
-- Until this has run, an app from Phase 13 keeps syncing: a note that is not a template goes up
-- without the column, and a template waits on its device until it is here.

alter table public.notes
  add column if not exists template smallint not null default 0
  check (template in (0, 1));

-- PostgREST reads the new column at once, not at its next restart.
notify pgrst, 'reload schema';
