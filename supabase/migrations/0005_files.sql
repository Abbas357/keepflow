-- KeepFlow: pictures, videos and files (Phase 8). Run after 0004_reminders.sql. Safe to run
-- twice: it only creates, or replaces functions, triggers and policies.
--
-- It mirrors the device's table (lib/data/db/app_database.dart, version 7) column for column,
-- with changed_at, as notes have (0002_notes.sql), and makes the private storage bucket the
-- files themselves are in.
--
-- Rules kept here, not in the app:
--   * note_files holds the facts about a file, never its bytes. They are in the bucket "notes" at
--     <top category>/<note>/<file>.
--   * The storage rules read the top category from the first part of that path: its members read,
--     its owner and editors add and remove. Anyone else, and any other shape of path, gets nothing.
--   * A stored file is never changed: there is no rule for update, so a second upload to the same
--     path is refused.
--   * A file is at most 50 MB: the same number as FileRules.maxBytes in the app.
--   * A file, its note and its block are in the same top category.
--   * The later change wins, judged by changed_at (keep_later, from 0002).
--
-- When the top category itself is deleted for good its rows go, but storage files do not go by
-- themselves: the app removes them first (the sweep, and Delete account).

create table if not exists public.note_files (
  id          uuid primary key,
  account_id  uuid not null references public.accounts (id) on delete cascade,
  note_id     uuid not null,
  block_id    uuid not null,
  -- Checked by the app, not by a list, so an older app keeps a kind a newer one added.
  kind        text not null check (kind ~ '^[a-z0-9_]{1,32}$'),
  name        text not null default '' check (length(name) <= 1000),
  path        text not null default '',
  mime        text not null default '' check (length(mime) <= 255),
  bytes       bigint not null default 0 check (bytes >= 0),
  width       integer,
  height      integer,
  duration_ms bigint,
  uploaded_at timestamptz,
  created_at  timestamptz not null default now(),
  changed_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  deleted_at  timestamptz,
  -- So no row can point at another category's file.
  constraint note_files_path check (
    path = '' or path = account_id::text || '/' || note_id::text || '/' || id::text
  )
);

create index if not exists note_files_sync on public.note_files (updated_at, id);
create index if not exists note_files_account on public.note_files (account_id);
create index if not exists note_files_note on public.note_files (note_id);

-- Not foreign keys: a device may upload a file's facts before the line it is in.
create or replace function public.check_file_note()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if exists (
    select 1 from public.notes n where n.id = new.note_id and n.account_id <> new.account_id
  ) or exists (
    select 1 from public.note_blocks b where b.id = new.block_id and b.account_id <> new.account_id
  ) then
    raise exception 'A file and its note must be in the same category'
      using errcode = '23514';
  end if;
  return new;
end $$;

drop trigger if exists note_files_same_account on public.note_files;
create trigger note_files_same_account
  before insert or update of note_id, block_id, account_id on public.note_files
  for each row execute function public.check_file_note();

drop trigger if exists note_files_keep_later on public.note_files;
create trigger note_files_keep_later
  before update on public.note_files
  for each row execute function public.keep_later();

drop trigger if exists note_files_touch on public.note_files;
create trigger note_files_touch
  before insert or update on public.note_files
  for each row execute function public.touch_updated_at();

alter table public.note_files enable row level security;

drop policy if exists "members read files" on public.note_files;
create policy "members read files" on public.note_files
  for select using (public.account_role(account_id) is not null);
drop policy if exists "editors add files" on public.note_files;
create policy "editors add files" on public.note_files
  for insert with check (public.account_role(account_id) in ('owner', 'editor'));
drop policy if exists "editors change files" on public.note_files;
create policy "editors change files" on public.note_files
  for update using (public.account_role(account_id) in ('owner', 'editor'))
  with check (public.account_role(account_id) in ('owner', 'editor'));

revoke execute on function public.check_file_note() from public, anon, authenticated;

-- ------------------------------------------------------------------ storage

-- 52428800 is 50 MB, and FileRules.maxBytes in lib/state/file_rules.dart.
insert into storage.buckets (id, name, public, file_size_limit)
values ('notes', 'notes', false, 52428800)
on conflict (id) do update
  set public = excluded.public, file_size_limit = excluded.file_size_limit;

-- The top category of a stored file, or null for a path of any other shape.
create or replace function public.file_account(p_path text)
returns uuid language sql immutable set search_path = '' as $$
  select case
    when p_path ~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}(/[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}){2}$'
    then split_part(p_path, '/', 1)::uuid
  end
$$;

revoke execute on function public.file_account(text) from public, anon;
grant execute on function public.file_account(text) to authenticated;

drop policy if exists "keepflow members read note files" on storage.objects;
create policy "keepflow members read note files" on storage.objects
  for select to authenticated using (
    bucket_id = 'notes' and public.account_role(public.file_account(name)) is not null
  );
drop policy if exists "keepflow editors add note files" on storage.objects;
create policy "keepflow editors add note files" on storage.objects
  for insert to authenticated with check (
    bucket_id = 'notes' and public.account_role(public.file_account(name)) in ('owner', 'editor')
  );
drop policy if exists "keepflow editors remove note files" on storage.objects;
create policy "keepflow editors remove note files" on storage.objects
  for delete to authenticated using (
    bucket_id = 'notes' and public.account_role(public.file_account(name)) in ('owner', 'editor')
  );

-- ------------------------------------------------------------------ files of a deleted account

-- Storage keeps files when the rows that name them go, and rows must not be removed after the files: a deletion
-- that failed would leave notes without them. So a top category that is really deleted leaves its id and its owner
-- here, and the owner's app, still signed in, removes the files. A row whose files are still there is a deletion
-- that lost its connection: remove its folder in the dashboard (Storage, notes).
create table if not exists public.files_to_clear (
  account_id uuid primary key,
  owner_id   uuid not null,
  created_at timestamptz not null default now()
);
alter table public.files_to_clear enable row level security;
revoke all on public.files_to_clear from anon, authenticated;

create or replace function public.leave_files_to_clear()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  insert into public.files_to_clear (account_id, owner_id) values (old.id, old.owner_id)
  on conflict (account_id) do nothing;
  return old;
end $$;
revoke execute on function public.leave_files_to_clear() from public, anon, authenticated;

drop trigger if exists accounts_files_to_clear on public.accounts;
create trigger accounts_files_to_clear
  before delete on public.accounts
  for each row execute function public.leave_files_to_clear();

create or replace function public.may_clear_files(p_account uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.files_to_clear c where c.account_id = p_account and c.owner_id = auth.uid()
  )
$$;
revoke execute on function public.may_clear_files(uuid) from public, anon;
grant execute on function public.may_clear_files(uuid) to authenticated;

-- Removing a file asks to see it too.
drop policy if exists "keepflow owners see files to clear" on storage.objects;
create policy "keepflow owners see files to clear" on storage.objects
  for select to authenticated using (
    bucket_id = 'notes' and public.may_clear_files(public.file_account(name))
  );
drop policy if exists "keepflow owners clear files" on storage.objects;
create policy "keepflow owners clear files" on storage.objects
  for delete to authenticated using (
    bucket_id = 'notes' and public.may_clear_files(public.file_account(name))
  );

do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') and not exists (
    select 1 from pg_publication_tables
    where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'note_files'
  ) then
    alter publication supabase_realtime add table public.note_files;
  end if;
end $$;

-- PostgREST sees the new table at once, not at its next restart.
notify pgrst, 'reload schema';
