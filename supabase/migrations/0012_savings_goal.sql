-- Cash Flow: the Savings Goal (saving towards a target amount by a date).
--
-- Run after 0011. Only creates things, so it is safe on the live project and
-- safe to run twice. Nothing that exists is changed.
--
--   * savings_goals: the goals of an account: name, target, an optional
--     target day, icon and colour, an optional regular reminder (weekly or
--     monthly on a chosen day), and when it was marked finished.
--   * savings_entries: money added to or withdrawn from a goal, with the day,
--     a note and who recorded it (created_by), so a shared goal shows who
--     added what.
--   * Members read; owners and editors write, as with entries, and a line
--     must belong to a goal of its own account. Rows are only soft-deleted
--     (deleted_at), so deletions sync.
--   * An app older than this migration never asks for these tables. A newer
--     app run against a project without them keeps their rows on the device
--     and uploads them once this has been run.

create table if not exists public.savings_goals (
  id          uuid primary key,
  account_id  uuid not null references public.accounts (id) on delete cascade,
  name        text not null check (name <> ''),
  target      numeric(16, 2) not null check (target > 0),
  target_on   date,
  icon        text not null default 'savings',
  color       bigint not null,
  remind      text not null default '',
  remind_day  smallint not null default 1,
  sort_order  integer not null default 0,
  finished_at timestamptz,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  deleted_at  timestamptz
);

create table if not exists public.savings_entries (
  id          uuid primary key,
  account_id  uuid not null references public.accounts (id) on delete cascade,
  goal_id     uuid not null,
  kind        text not null check (kind in ('add', 'withdraw')),
  amount      numeric(16, 2) not null check (amount > 0),
  note        text not null default '',
  occurred_at timestamptz not null,
  created_by  text not null,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  deleted_at  timestamptz
);

create index if not exists savings_entries_goal on public.savings_entries (goal_id, occurred_at);

-- The same for both tables: a sync index, the updated_at stamp, the
-- policies of entries (members read; owners and editors add and change)
-- and live updates.
do $$
declare
  t text;
begin
  foreach t in array array['savings_goals', 'savings_entries'] loop
    execute format('create index if not exists %I on public.%I (updated_at, id)', t || '_sync', t);
    execute format('create index if not exists %I on public.%I (account_id)', t || '_account', t);

    execute format('drop trigger if exists %I on public.%I', t || '_touch', t);
    execute format(
      'create trigger %I before insert or update on public.%I for each row execute function public.touch_updated_at()',
      t || '_touch', t);

    execute format('alter table public.%I enable row level security', t);

    execute format('drop policy if exists "members read" on public.%I', t);
    execute format(
      'create policy "members read" on public.%I for select using (public.account_role(account_id) is not null)', t);

    execute format('drop policy if exists "editors add" on public.%I', t);
    execute format(
      'create policy "editors add" on public.%I for insert with check (public.account_role(account_id) in (''owner'', ''editor''))',
      t);

    execute format('drop policy if exists "editors change" on public.%I', t);
    execute format(
      'create policy "editors change" on public.%I for update using (public.account_role(account_id) in (''owner'', ''editor'')) '
      'with check (public.account_role(account_id) in (''owner'', ''editor''))', t);
    -- No delete policy: rows are soft-deleted so the change syncs.

    if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
      begin
        execute format('alter publication supabase_realtime add table public.%I', t);
      exception when duplicate_object then null;
      end;
    end if;
  end loop;
end $$;

-- A line belongs to a goal of the same account.
create or replace function public.savings_goal_in_account(p_goal uuid, p_account uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.savings_goals g where g.id = p_goal and g.account_id = p_account)
$$;

revoke execute on function public.savings_goal_in_account(uuid, uuid) from public, anon;
grant execute on function public.savings_goal_in_account(uuid, uuid) to authenticated;

drop policy if exists "editors add" on public.savings_entries;
create policy "editors add" on public.savings_entries
  for insert with check (
    public.account_role(account_id) in ('owner', 'editor')
    and public.savings_goal_in_account(goal_id, account_id)
  );

drop policy if exists "editors change" on public.savings_entries;
create policy "editors change" on public.savings_entries
  for update using (public.account_role(account_id) in ('owner', 'editor'))
  with check (
    public.account_role(account_id) in ('owner', 'editor')
    and public.savings_goal_in_account(goal_id, account_id)
  );
