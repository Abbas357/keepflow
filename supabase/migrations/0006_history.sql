-- KeepFlow: history and activity (Phase 9). Run after 0005_files.sql. Safe to run twice: it
-- only creates, or replaces functions, triggers and policies.
--
-- It mirrors the device's tables (lib/data/db/app_database.dart, version 8) column for column.
--
-- Rules kept here, not in the app:
--   * note_versions holds what a note said before a change: its title and its lines as JSON
--     text, written once. After that a version can only be thinned out: its words are blanked
--     and deleted_at is set, and nothing brings them back. Nothing else about it can change.
--   * activity says who did what to which note or sub-category of a shared category, and when.
--     It holds ids and a verb, never a title and never a note's words. It is written once too.
--   * made_by is the person signed in, whatever the device sent. An empty made_by is kept: the
--     device did not know whose words they were (a version kept after a conflict).
--   * A note gone for good takes its versions with it: their words are blanked when the note's
--     are, and a version that arrives for such a note afterwards is blanked as it comes in.
--   * Both are read by every member of the top category and written by owners and editors.
--   * A version or an entry is in the same top category as its note or its sub-category.

-- ------------------------------------------------------------------ versions

create table if not exists public.note_versions (
  id         uuid primary key,
  account_id uuid not null references public.accounts (id) on delete cascade,
  note_id    uuid not null,
  made_at    timestamptz not null default now(),
  made_by    text not null default '',
  -- Checked by the app, not by a list, so an older app keeps a reason a newer one added.
  reason     text not null default 'edit' check (reason ~ '^[a-z0-9_]{1,32}$'),
  title      text not null default '',
  -- Text, not jsonb: every device must get back the very letters it sent.
  content    text not null default '',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  deleted_at timestamptz
);

create index if not exists note_versions_sync on public.note_versions (updated_at, id);
create index if not exists note_versions_account on public.note_versions (account_id);
create index if not exists note_versions_note on public.note_versions (note_id);

-- ------------------------------------------------------------------ activity

create table if not exists public.activity (
  id          uuid primary key,
  account_id  uuid not null references public.accounts (id) on delete cascade,
  note_id     uuid,
  category_id uuid,
  verb        text not null check (verb ~ '^[a-z0-9_]{1,32}$'),
  made_at     timestamptz not null default now(),
  made_by     text not null default '',
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  deleted_at  timestamptz
);

create index if not exists activity_sync on public.activity (updated_at, id);
create index if not exists activity_account on public.activity (account_id, made_at desc);

-- ------------------------------------------------------------ same category

-- Not foreign keys: a device may upload a version before its note. Each looks at every row.
create or replace function public.check_version_note()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if exists (
    select 1 from public.notes n where n.id = new.note_id and n.account_id <> new.account_id
  ) then
    raise exception 'A version and its note must be in the same category'
      using errcode = '23514';
  end if;
  return new;
end $$;

create or replace function public.check_activity_place()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.note_id is not null and exists (
    select 1 from public.notes n where n.id = new.note_id and n.account_id <> new.account_id
  ) or new.category_id is not null and exists (
    select 1 from public.categories c where c.id = new.category_id and c.account_id <> new.account_id
  ) then
    raise exception 'An entry and what it is about must be in the same category'
      using errcode = '23514';
  end if;
  return new;
end $$;

drop trigger if exists note_versions_same_account on public.note_versions;
create trigger note_versions_same_account
  before insert on public.note_versions
  for each row execute function public.check_version_note();

drop trigger if exists activity_same_account on public.activity;
create trigger activity_same_account
  before insert on public.activity
  for each row execute function public.check_activity_place();

-- ------------------------------------------------------------ written once

-- A row is written once, by the person signed in. After that only deleted_at can be set, and
-- setting it takes a version's words with it. An upload of an old copy changes nothing.
-- security definer: it reads the note whoever writes. A viewer never gets this far: the policies
-- below stop the write first.
create or replace function public.keep_history()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  gone timestamptz;
begin
  if tg_op = 'INSERT' then
    if new.made_by <> '' and auth.uid() is not null then
      new.made_by := auth.uid()::text;
    end if;
    if tg_table_name = 'note_versions' and (new.deleted_at is not null or exists (
      select 1 from public.notes n where n.id = new.note_id and n.deleted_at is not null
    )) then
      new.title := '';
      new.content := '';
      new.deleted_at := coalesce(new.deleted_at, now());
    end if;
    return new;
  end if;
  gone := coalesce(old.deleted_at, new.deleted_at);
  new := old;
  new.deleted_at := gone;
  if gone is not null and tg_table_name = 'note_versions' then
    new.title := '';
    new.content := '';
  end if;
  return new;
end $$;

drop trigger if exists note_versions_keep on public.note_versions;
create trigger note_versions_keep
  before insert or update on public.note_versions
  for each row execute function public.keep_history();

drop trigger if exists activity_keep on public.activity;
create trigger activity_keep
  before insert or update on public.activity
  for each row execute function public.keep_history();

-- A note gone for good (0002_notes.sql blanks its words and sets deleted_at) takes its versions
-- with it, whichever device still held some.
create or replace function public.purge_versions()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.deleted_at is not null then
    update public.note_versions set deleted_at = new.deleted_at
    where note_id = new.id and deleted_at is null;
  end if;
  return new;
end $$;

drop trigger if exists notes_purge_versions on public.notes;
create trigger notes_purge_versions
  after insert or update of deleted_at on public.notes
  for each row execute function public.purge_versions();

-- After keep_history (triggers run in the order of their names), so the stamp is the last word.
drop trigger if exists note_versions_touch on public.note_versions;
create trigger note_versions_touch
  before insert or update on public.note_versions
  for each row execute function public.touch_updated_at();

drop trigger if exists activity_touch on public.activity;
create trigger activity_touch
  before insert or update on public.activity
  for each row execute function public.touch_updated_at();

-- ------------------------------------------------------------------ rules

alter table public.note_versions enable row level security;
alter table public.activity      enable row level security;

drop policy if exists "members read versions" on public.note_versions;
create policy "members read versions" on public.note_versions
  for select using (public.account_role(account_id) is not null);
drop policy if exists "editors add versions" on public.note_versions;
create policy "editors add versions" on public.note_versions
  for insert with check (public.account_role(account_id) in ('owner', 'editor'));
drop policy if exists "editors change versions" on public.note_versions;
create policy "editors change versions" on public.note_versions
  for update using (public.account_role(account_id) in ('owner', 'editor'))
  with check (public.account_role(account_id) in ('owner', 'editor'));
-- No delete policy: a version is thinned out by blanking it, so the change syncs.

drop policy if exists "members read activity" on public.activity;
create policy "members read activity" on public.activity
  for select using (public.account_role(account_id) is not null);
drop policy if exists "editors add activity" on public.activity;
create policy "editors add activity" on public.activity
  for insert with check (public.account_role(account_id) in ('owner', 'editor'));
drop policy if exists "editors change activity" on public.activity;
create policy "editors change activity" on public.activity
  for update using (public.account_role(account_id) in ('owner', 'editor'))
  with check (public.account_role(account_id) in ('owner', 'editor'));

revoke execute on function
  public.check_version_note(),
  public.check_activity_place(),
  public.keep_history(),
  public.purge_versions()
from public, anon, authenticated;

-- ------------------------------------------------------------------ realtime

do $$
declare
  t text;
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    foreach t in array array['note_versions', 'activity'] loop
      if not exists (
        select 1 from pg_publication_tables
        where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = t
      ) then
        execute format('alter publication supabase_realtime add table public.%I', t);
      end if;
    end loop;
  end if;
end $$;

notify pgrst, 'reload schema';
