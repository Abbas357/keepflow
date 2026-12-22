-- KeepFlow: reminders (Phase 7). Run after 0003_checklists.sql. Safe to run twice: it only
-- creates, or replaces functions, triggers and policies.
--
-- It mirrors the device's table (lib/data/db/app_database.dart, version 6) column for column,
-- with changed_at, as notes have (0002_notes.sql). A reminder holds a time and what it is about,
-- and no words of the note: each device makes the notice itself, from the note it has.
--
-- Rules kept here, not in the app:
--   * user_id is whose it is. A person's own is read and written by them alone, and any member
--     of the top category may have one, a viewer too.
--   * An empty user_id is one for everyone who shares the category: every member reads it, and
--     only owners and editors write it.
--   * A reminder, its note and its line are in the same top category.
--   * The later change wins, judged by changed_at (keep_later, from 0002).
--   * Nothing is deleted through the API: deleted_at is set, so every device hears of it. A
--     person's own go with their account.
--
-- A snooze of one for everyone is that person's own, so it stays on their device and is never
-- in snoozed_until here.

create table if not exists public.reminders (
  id            uuid primary key,
  account_id    uuid not null references public.accounts (id) on delete cascade,
  note_id       uuid not null,
  block_id      uuid,
  user_id       uuid references auth.users (id) on delete cascade,
  at            timestamptz not null,
  -- Checked by its form, not by a list, so an older app keeps a repeat a newer one added.
  repeat        text check (repeat ~ '^[a-z0-9:,_-]{1,64}$'),
  until         date,
  -- A repeat's time of day and the time zone it is read in, so every member's device works out
  -- the same next time.
  clock         text check (clock ~ '^[0-2][0-9]:[0-5][0-9]$'),
  zone          text check (length(zone) <= 64),
  done_at       timestamptz,
  snoozed_until timestamptz,
  created_by    text not null default '',
  created_at    timestamptz not null default now(),
  changed_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now(),
  deleted_at    timestamptz
);

create index if not exists reminders_sync on public.reminders (updated_at, id);
create index if not exists reminders_account on public.reminders (account_id);
create index if not exists reminders_note on public.reminders (note_id);
create index if not exists reminders_user on public.reminders (user_id) where user_id is not null;

-- Not foreign keys: a device may upload a reminder before the line it is about.
create or replace function public.check_reminder_note()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if exists (
    select 1 from public.notes n where n.id = new.note_id and n.account_id <> new.account_id
  ) or exists (
    select 1 from public.note_blocks b where b.id = new.block_id and b.account_id <> new.account_id
  ) then
    raise exception 'A reminder and its note must be in the same category'
      using errcode = '23514';
  end if;
  return new;
end $$;

drop trigger if exists reminders_same_account on public.reminders;
create trigger reminders_same_account
  before insert or update of note_id, block_id, account_id on public.reminders
  for each row execute function public.check_reminder_note();

drop trigger if exists reminders_keep_later on public.reminders;
create trigger reminders_keep_later
  before update on public.reminders
  for each row execute function public.keep_later();

drop trigger if exists reminders_touch on public.reminders;
create trigger reminders_touch
  before insert or update on public.reminders
  for each row execute function public.touch_updated_at();

alter table public.reminders enable row level security;

drop policy if exists "members read their reminders" on public.reminders;
create policy "members read their reminders" on public.reminders
  for select using (
    public.account_role(account_id) is not null and (user_id is null or user_id = auth.uid())
  );
drop policy if exists "members add their reminders" on public.reminders;
create policy "members add their reminders" on public.reminders
  for insert with check (
    case when user_id is null then public.account_role(account_id) in ('owner', 'editor')
         else user_id = auth.uid() and public.account_role(account_id) is not null end
  );
drop policy if exists "members change their reminders" on public.reminders;
create policy "members change their reminders" on public.reminders
  for update using (
    case when user_id is null then public.account_role(account_id) in ('owner', 'editor')
         else user_id = auth.uid() and public.account_role(account_id) is not null end
  ) with check (
    case when user_id is null then public.account_role(account_id) in ('owner', 'editor')
         else user_id = auth.uid() and public.account_role(account_id) is not null end
  );

revoke execute on function public.check_reminder_note() from public, anon, authenticated;

do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') and not exists (
    select 1 from pg_publication_tables
    where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'reminders'
  ) then
    alter publication supabase_realtime add table public.reminders;
  end if;
end $$;

-- PostgREST sees the new table at once, not at its next restart.
notify pgrst, 'reload schema';
