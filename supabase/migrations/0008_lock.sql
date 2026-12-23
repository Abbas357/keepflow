-- KeepFlow: private notes (Phase 11). Run after 0007_together.sql. Safe to run twice: it only adds
-- two columns that are not there yet, or replaces a function and a trigger.
--
-- What it adds: notes.private, 1 for a note whose words show only after a check (the phone's own,
-- or a PIN) on the device it is opened on. In a shared category it is so for every member.
-- notes.private_at is when that was last chosen. The two follow their own stamp: another device's
-- later change to the note, sent before it had heard of this one, never shows its words again.
--
-- It guards the screen. It is not encryption, and it changes nobody's rights: the row and its
-- blocks are stored and read as before, by the same people. The check itself, and the PIN, are
-- never here: they stay on each device.
--
-- Until this has run, an app from Phase 11 keeps syncing: a note that is not private goes up
-- without the column, and a private one waits on its device until it is here.

alter table public.notes
  add column if not exists private smallint not null default 0
  check (private in (0, 1));
alter table public.notes add column if not exists private_at timestamptz;

-- keep_later (0002_notes.sql), with whether the note is private judged on its own. An app from
-- before sends neither column, and leaves both as they are.
create or replace function public.keep_later_note()
returns trigger language plpgsql set search_path = '' as $$
declare
  is_private smallint := old.private;
  chosen_at timestamptz := old.private_at;
begin
  if new.private_at is not null and (old.private_at is null or new.private_at >= old.private_at) then
    is_private := new.private;
    chosen_at := new.private_at;
  end if;
  if new.changed_at < old.changed_at then
    new := old;
  end if;
  new.private := is_private;
  new.private_at := chosen_at;
  return new;
end $$;

drop trigger if exists notes_keep_later on public.notes;
create trigger notes_keep_later
  before update on public.notes
  for each row execute function public.keep_later_note();

revoke execute on function public.keep_later_note() from public, anon, authenticated;

-- PostgREST reads the new column at once, not at its next restart.
notify pgrst, 'reload schema';
