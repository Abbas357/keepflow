-- KeepFlow: notes (Phase 2). Run after 0001_shell.sql. Safe to run twice: it only creates, or
-- replaces functions, triggers and policies.
--
-- It mirrors the device's tables (lib/data/db/app_database.dart, version 2) column for column,
-- with one more: changed_at, the device's stamp of the change (the device's updated_at).
-- A note is a title and an ordered list of blocks, one row each, so two people changing
-- different lines of one note while offline both keep their work.
--
-- Rules kept here, not in the app:
--   * Notes and their blocks are read by every member of the top category and written by
--     owners and editors. Viewers write nothing.
--   * A note's category and a block's note are in the same top category as the row itself.
--   * When one row is changed on two devices, the later change is kept, judged by changed_at:
--     an upload of an older change does not replace a newer one.
--   * Nothing is deleted through the API: a note goes to the trash (trashed_at), and when it is
--     gone for good its words are blanked and deleted_at is set, so every device hears of it.

-- ------------------------------------------------------------------ notes

create table if not exists public.notes (
  id          uuid primary key,
  account_id  uuid not null references public.accounts (id) on delete cascade,
  category_id uuid,
  title       text not null default '',
  color       text check (color ~ '^[a-z0-9_]{1,32}$'),
  pinned      smallint not null default 0 check (pinned in (0, 1)),
  position    double precision not null default 0,
  edited_at   timestamptz not null default now(),
  archived_at timestamptz,
  trashed_at  timestamptz,
  created_by  text not null default '',
  created_at  timestamptz not null default now(),
  changed_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  deleted_at  timestamptz
);

create index if not exists notes_sync on public.notes (updated_at, id);
create index if not exists notes_account on public.notes (account_id);
create index if not exists notes_category on public.notes (category_id) where category_id is not null;

-- ------------------------------------------------------------------ blocks

-- kind is checked by the app, not here: an older app keeps a kind a newer one added.
create table if not exists public.note_blocks (
  id         uuid primary key,
  account_id uuid not null references public.accounts (id) on delete cascade,
  note_id    uuid not null,
  kind       text not null default 'text' check (kind ~ '^[a-z0-9_]{1,32}$'),
  text       text not null default '',
  marks      text,
  checked    smallint not null default 0 check (checked in (0, 1)),
  indent     smallint not null default 0 check (indent between 0 and 8),
  position   double precision not null default 0,
  created_at timestamptz not null default now(),
  changed_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  deleted_at timestamptz
);

create index if not exists note_blocks_sync on public.note_blocks (updated_at, id);
create index if not exists note_blocks_account on public.note_blocks (account_id);
create index if not exists note_blocks_note on public.note_blocks (note_id);

-- ------------------------------------------------------------ same category

-- Checked by triggers, not foreign keys: a device may upload a note before its category, or a
-- block before its note. Each looks at every row, so a row elsewhere cannot hide.
create or replace function public.check_note_category()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.category_id is not null and exists (
    select 1 from public.categories c where c.id = new.category_id and c.account_id <> new.account_id
  ) then
    raise exception 'A note and its category must be in the same category'
      using errcode = '23514';
  end if;
  return new;
end $$;

drop trigger if exists notes_same_account on public.notes;
create trigger notes_same_account
  before insert or update of category_id, account_id on public.notes
  for each row execute function public.check_note_category();

create or replace function public.check_block_note()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if exists (
    select 1 from public.notes n where n.id = new.note_id and n.account_id <> new.account_id
  ) then
    raise exception 'A block and its note must be in the same category'
      using errcode = '23514';
  end if;
  return new;
end $$;

drop trigger if exists note_blocks_same_account on public.note_blocks;
create trigger note_blocks_same_account
  before insert or update of note_id, account_id on public.note_blocks
  for each row execute function public.check_block_note();

-- ------------------------------------------------------------- later wins

-- Two clocks, each for one thing. changed_at is the device's stamp of a change, always after the
-- version that device last had, and it decides which change wins. updated_at is the cloud's
-- clock (touch_updated_at, run after this), and downloads page by it. An upload whose change is
-- older than the stored one keeps the stored row, stamped again so the device that lost
-- downloads it. Judging by the device's stamps only, a device whose clock is behind the cloud's
-- never loses its own next change.
create or replace function public.keep_later()
returns trigger language plpgsql set search_path = '' as $$
begin
  if new.changed_at < old.changed_at then
    new := old;
  end if;
  return new;
end $$;

drop trigger if exists notes_keep_later on public.notes;
create trigger notes_keep_later
  before update on public.notes
  for each row execute function public.keep_later();

drop trigger if exists note_blocks_keep_later on public.note_blocks;
create trigger note_blocks_keep_later
  before update on public.note_blocks
  for each row execute function public.keep_later();

drop trigger if exists notes_touch on public.notes;
create trigger notes_touch
  before insert or update on public.notes
  for each row execute function public.touch_updated_at();

drop trigger if exists note_blocks_touch on public.note_blocks;
create trigger note_blocks_touch
  before insert or update on public.note_blocks
  for each row execute function public.touch_updated_at();

-- ------------------------------------------------------------------ rules

alter table public.notes       enable row level security;
alter table public.note_blocks enable row level security;

drop policy if exists "members read notes" on public.notes;
create policy "members read notes" on public.notes
  for select using (public.account_role(account_id) is not null);
drop policy if exists "editors add notes" on public.notes;
create policy "editors add notes" on public.notes
  for insert with check (public.account_role(account_id) in ('owner', 'editor'));
drop policy if exists "editors change notes" on public.notes;
create policy "editors change notes" on public.notes
  for update using (public.account_role(account_id) in ('owner', 'editor'))
  with check (public.account_role(account_id) in ('owner', 'editor'));
-- No delete policy: notes are trashed or marked gone, so the change syncs.

drop policy if exists "members read blocks" on public.note_blocks;
create policy "members read blocks" on public.note_blocks
  for select using (public.account_role(account_id) is not null);
drop policy if exists "editors add blocks" on public.note_blocks;
create policy "editors add blocks" on public.note_blocks
  for insert with check (public.account_role(account_id) in ('owner', 'editor'));
drop policy if exists "editors change blocks" on public.note_blocks;
create policy "editors change blocks" on public.note_blocks
  for update using (public.account_role(account_id) in ('owner', 'editor'))
  with check (public.account_role(account_id) in ('owner', 'editor'));

-- ------------------------------------------------------------ who may call

revoke execute on function
  public.check_note_category(),
  public.check_block_note(),
  public.keep_later()
from public, anon, authenticated;

-- ------------------------------------------------------------------ realtime

do $$
declare
  t text;
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    foreach t in array array['notes', 'note_blocks'] loop
      if not exists (
        select 1 from pg_publication_tables
        where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = t
      ) then
        execute format('alter publication supabase_realtime add table public.%I', t);
      end if;
    end loop;
  end if;
end $$;
