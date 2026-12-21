-- Cash Flow: Group Expenses (a trip, shared flat or dinner split between
-- people, and who owes whom).
--
-- Run after 0014. Only creates things, so it is safe on the live project and
-- safe to run twice. Nothing that exists is changed.
--
--   * group_members: the people in a group, one row per person (people,
--     migration 0010). Its id must be the person's id, so a person is in the
--     group once and no other account can take that id. user_id is the Cash
--     Flow user that person is, so each member sees the group from their own
--     side; left_on is the day they left (someone with expenses is never
--     removed, only marked as left).
--   * group_expenses: what, the amount, how it was split (equal, exact,
--     shares or percent), a note, the day and who recorded it. rev names the
--     set of payers and shares that belongs to it: an edit writes a new set
--     under a new rev, so two edits made offline never mix.
--   * group_expense_payers: who paid how much of an expense.
--   * group_expense_shares: each person's part of an expense, and the shares
--     or percentage typed for it (weight).
--   * group_settlements: money paid from one person to another to settle up.
--   * Members read; owners and editors write, as with entries, and every row
--     must name people and an expense of its own account. Rows are only
--     soft-deleted (deleted_at), so deletions sync.
--   * An app older than this migration never asks for these tables. A newer
--     app run against a project without them keeps their rows on the device
--     and uploads them once this has been run.

create table if not exists public.group_members (
  id          uuid primary key check (id = person_id),
  account_id  uuid not null references public.accounts (id) on delete cascade,
  person_id   uuid not null,
  user_id     text,
  left_on     date,
  sort_order  integer not null default 0,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  deleted_at  timestamptz
);

create table if not exists public.group_expenses (
  id          uuid primary key,
  account_id  uuid not null references public.accounts (id) on delete cascade,
  what        text not null,
  amount      numeric(16, 2) not null check (amount > 0),
  split       text not null default 'equal',
  rev         uuid not null,
  note        text not null default '',
  photo       text,
  occurred_at timestamptz not null,
  created_by  text not null,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  deleted_at  timestamptz
);

create table if not exists public.group_expense_payers (
  id          uuid primary key,
  account_id  uuid not null references public.accounts (id) on delete cascade,
  expense_id  uuid not null,
  rev         uuid not null,
  person_id   uuid not null,
  amount      numeric(16, 2) not null check (amount > 0),
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  deleted_at  timestamptz
);

create table if not exists public.group_expense_shares (
  id          uuid primary key,
  account_id  uuid not null references public.accounts (id) on delete cascade,
  expense_id  uuid not null,
  rev         uuid not null,
  person_id   uuid not null,
  amount      numeric(16, 2) not null check (amount >= 0),
  weight      numeric(12, 2),
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  deleted_at  timestamptz
);

create table if not exists public.group_settlements (
  id          uuid primary key,
  account_id  uuid not null references public.accounts (id) on delete cascade,
  from_person uuid not null,
  to_person   uuid not null,
  amount      numeric(16, 2) not null check (amount > 0),
  note        text not null default '',
  occurred_at timestamptz not null,
  created_by  text not null,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  deleted_at  timestamptz,
  check (from_person <> to_person)
);

create index if not exists group_expense_payers_expense on public.group_expense_payers (expense_id);
create index if not exists group_expense_shares_expense on public.group_expense_shares (expense_id);

-- The same for every table: a sync index, the updated_at stamp, the
-- policies of entries (members read; owners and editors add and change)
-- and live updates.
do $$
declare
  t text;
begin
  foreach t in array array[
    'group_members', 'group_expenses', 'group_expense_payers', 'group_expense_shares', 'group_settlements'
  ] loop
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

-- A payer or share names an expense of the same account.
create or replace function public.group_expense_in_account(p_expense uuid, p_account uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.group_expenses e where e.id = p_expense and e.account_id = p_account)
$$;

revoke execute on function public.group_expense_in_account(uuid, uuid) from public, anon;
grant execute on function public.group_expense_in_account(uuid, uuid) to authenticated;

-- A member names a person of the same account (person_in_account is from 0010).
drop policy if exists "editors add" on public.group_members;
create policy "editors add" on public.group_members
  for insert with check (
    public.account_role(account_id) in ('owner', 'editor')
    and public.person_in_account(person_id, account_id)
  );

drop policy if exists "editors change" on public.group_members;
create policy "editors change" on public.group_members
  for update using (public.account_role(account_id) in ('owner', 'editor'))
  with check (
    public.account_role(account_id) in ('owner', 'editor')
    and public.person_in_account(person_id, account_id)
  );

-- Payers and shares name an expense and a person of the same account.
do $$
declare
  t text;
begin
  foreach t in array array['group_expense_payers', 'group_expense_shares'] loop
    execute format('drop policy if exists "editors add" on public.%I', t);
    execute format(
      'create policy "editors add" on public.%I for insert with check ('
      'public.account_role(account_id) in (''owner'', ''editor'') '
      'and public.group_expense_in_account(expense_id, account_id) '
      'and public.person_in_account(person_id, account_id))', t);

    execute format('drop policy if exists "editors change" on public.%I', t);
    execute format(
      'create policy "editors change" on public.%I for update using (public.account_role(account_id) in (''owner'', ''editor'')) '
      'with check (public.account_role(account_id) in (''owner'', ''editor'') '
      'and public.group_expense_in_account(expense_id, account_id) '
      'and public.person_in_account(person_id, account_id))', t);
  end loop;
end $$;

-- A settlement goes between two people of the same account.
drop policy if exists "editors add" on public.group_settlements;
create policy "editors add" on public.group_settlements
  for insert with check (
    public.account_role(account_id) in ('owner', 'editor')
    and public.person_in_account(from_person, account_id)
    and public.person_in_account(to_person, account_id)
  );

drop policy if exists "editors change" on public.group_settlements;
create policy "editors change" on public.group_settlements
  for update using (public.account_role(account_id) in ('owner', 'editor'))
  with check (
    public.account_role(account_id) in ('owner', 'editor')
    and public.person_in_account(from_person, account_id)
    and public.person_in_account(to_person, account_id)
  );
