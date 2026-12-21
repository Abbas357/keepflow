-- Cash Flow: account types (Expense Tracker, Debt Tracker, Shop and so on).
--
-- Run after 0008. Only creates things, so it is safe on the live project and
-- safe to run twice. Nothing that exists is changed.
--
--   * account_types holds one row per account that is not an Expense Tracker:
--     the account's id and its type as a plain word ('debt', 'shop', ...).
--     An account with no row is an Expense Tracker, so every account made
--     before this migration, or by an app older than it, stays one.
--   * The type is part of the account: members read it and only the owner
--     writes it, as with the account itself. It never changes once set.
--   * An app older than this migration never asks for this table. A newer
--     app run against a project without it keeps its rows on the device and
--     uploads them once this has been run.

create table if not exists public.account_types (
  id         uuid primary key,
  account_id uuid not null unique references public.accounts (id) on delete cascade,
  type       text not null check (type ~ '^[a-z][a-z_]{0,31}$'),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  deleted_at timestamptz
);

create index if not exists account_types_sync on public.account_types (updated_at, id);

drop trigger if exists account_types_touch on public.account_types;
create trigger account_types_touch
  before insert or update on public.account_types
  for each row execute function public.touch_updated_at();

-- An upload may only mark the row deleted, with its account.
create or replace function public.keep_account_type()
returns trigger language plpgsql as $$
begin
  new.account_id := old.account_id;
  new.type := old.type;
  new.created_at := old.created_at;
  return new;
end $$;

drop trigger if exists account_types_keep on public.account_types;
create trigger account_types_keep
  before update on public.account_types
  for each row execute function public.keep_account_type();

alter table public.account_types enable row level security;

drop policy if exists "members read account types" on public.account_types;
create policy "members read account types" on public.account_types
  for select using (public.account_role(account_id) is not null);

drop policy if exists "owner sets the account type" on public.account_types;
create policy "owner sets the account type" on public.account_types
  for insert with check (public.account_role(account_id) = 'owner');

drop policy if exists "owner deletes with the account" on public.account_types;
create policy "owner deletes with the account" on public.account_types
  for update using (public.account_role(account_id) = 'owner');
-- No delete policy: rows are soft-deleted (deleted_at) so the change syncs.

do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    begin
      alter publication supabase_realtime add table public.account_types;
    exception when duplicate_object then null;
    end;
  end if;
end $$;
