-- KeepFlow: working together (Phase 10). Run after 0006_history.sql. Safe to run twice: it only
-- adds a column and a table, or replaces a function, triggers and policies.
--
-- It adds what the device's database has from version 9 (lib/data/db/app_database.dart).
--
-- Rules kept here, not in the app:
--   * notes.edited_by is who changed the note last: the person signed in, whatever the device
--     sent. It changes only when edited_at does, so moving or pinning a note names nobody. Empty
--     means not known, as for every note from before this migration.
--   * notice_mutes holds the top categories a person wants no notices about. Only that person
--     reads and writes their rows; the notify-changes function reads them to know whom to skip.
--
-- Moving a note between two top categories needs nothing here. The app writes it as new rows in
-- the one and marks the old rows gone, in one statement, so it is never in both or in neither.

-- ------------------------------------------------------------------ who edited last

alter table public.notes add column if not exists edited_by text not null default '';

create or replace function public.say_who_edited()
returns trigger language plpgsql set search_path = '' as $$
begin
  if tg_op = 'UPDATE' and new.edited_at is not distinct from old.edited_at then
    new.edited_by := old.edited_by;
  elsif auth.uid() is not null and (tg_op = 'UPDATE' or new.edited_by <> '') then
    new.edited_by := auth.uid()::text;
  end if;
  return new;
end $$;

-- After notes_keep_later and before notes_touch (triggers run in the order of their names), so
-- an upload that lost to a later change names nobody.
drop trigger if exists notes_say_who on public.notes;
create trigger notes_say_who
  before insert or update on public.notes
  for each row execute function public.say_who_edited();

-- ------------------------------------------------------------------ notices off

create table if not exists public.notice_mutes (
  user_id    uuid not null references auth.users (id) on delete cascade,
  account_id uuid not null references public.accounts (id) on delete cascade,
  muted      boolean not null default true,
  primary key (user_id, account_id)
);

create index if not exists notice_mutes_account on public.notice_mutes (account_id);

alter table public.notice_mutes enable row level security;

drop policy if exists "own choices" on public.notice_mutes;
create policy "own choices" on public.notice_mutes
  for select using (user_id = auth.uid());
drop policy if exists "members choose" on public.notice_mutes;
create policy "members choose" on public.notice_mutes
  for insert with check (user_id = auth.uid() and public.account_role(account_id) is not null);
drop policy if exists "members change their choice" on public.notice_mutes;
create policy "members change their choice" on public.notice_mutes
  for update using (user_id = auth.uid())
  with check (user_id = auth.uid() and public.account_role(account_id) is not null);

revoke execute on function public.say_who_edited() from public, anon, authenticated;

notify pgrst, 'reload schema';
