-- Cash Flow: Rent and Tenants (properties rented out, month by month).
--
-- Run after 0015. Only creates things, so it is safe on the live project and
-- safe to run twice. Nothing that exists is changed.
--
--   * rent_units: a house, flat or shop of an account, with a name and an
--     optional address.
--   * rent_tenancies: one tenant (a row of people, migration 0010) in one
--     unit: the monthly rent, the day of the month it is due (31 is the last
--     day of a shorter month), the advance or security held, start_on, and
--     end_on, the day they left (they owe the whole of that month and
--     nothing after). advance_back is '' while the advance is held, then
--     'returned' or 'kept'.
--   * rent_changes: a new rent for a tenancy from from_month (the first day
--     of a month) on; earlier months keep the old amount.
--   * rent_payments: rent collected from a tenancy, with when, a note and
--     who recorded it (created_by). A payment names no month: the app pays
--     off the oldest month still owed first, so payments recorded on two
--     devices offline both count.
--   * rent_costs: a cost on a unit, such as a repair or tax.
--   * Members read; owners and editors write, as with entries, and every row
--     must name a unit, tenancy or person of its own account. Rows are only
--     soft-deleted (deleted_at), so deletions sync.
--   * An app older than this migration never asks for these tables. A newer
--     app run against a project without them keeps their rows on the device
--     and uploads them once this has been run.

create table if not exists public.rent_units (
  id          uuid primary key,
  account_id  uuid not null references public.accounts (id) on delete cascade,
  name        text not null check (name <> ''),
  address     text not null default '',
  sort_order  integer not null default 0,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  deleted_at  timestamptz
);

create table if not exists public.rent_tenancies (
  id           uuid primary key,
  account_id   uuid not null references public.accounts (id) on delete cascade,
  unit_id      uuid not null,
  person_id    uuid not null,
  rent         numeric(16, 2) not null check (rent >= 0),
  due_day      smallint not null default 1 check (due_day between 1 and 31),
  advance      numeric(16, 2) not null default 0 check (advance >= 0),
  start_on     date not null,
  end_on       date,
  advance_back text not null default '',
  note         text not null default '',
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now(),
  deleted_at   timestamptz
);

create table if not exists public.rent_changes (
  id          uuid primary key,
  account_id  uuid not null references public.accounts (id) on delete cascade,
  tenancy_id  uuid not null,
  amount      numeric(16, 2) not null check (amount >= 0),
  from_month  date not null check (extract(day from from_month) = 1),
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  deleted_at  timestamptz
);

create table if not exists public.rent_payments (
  id          uuid primary key,
  account_id  uuid not null references public.accounts (id) on delete cascade,
  tenancy_id  uuid not null,
  amount      numeric(16, 2) not null check (amount > 0),
  occurred_at timestamptz not null,
  note        text not null default '',
  created_by  text not null,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  deleted_at  timestamptz
);

create table if not exists public.rent_costs (
  id          uuid primary key,
  account_id  uuid not null references public.accounts (id) on delete cascade,
  unit_id     uuid not null,
  what        text not null check (what <> ''),
  amount      numeric(16, 2) not null check (amount > 0),
  occurred_at timestamptz not null,
  created_by  text not null,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  deleted_at  timestamptz
);

create index if not exists rent_tenancies_unit on public.rent_tenancies (unit_id);
create index if not exists rent_payments_tenancy on public.rent_payments (tenancy_id, occurred_at);

-- The same for every table: a sync index, the updated_at stamp, the
-- policies of entries (members read; owners and editors add and change)
-- and live updates.
do $$
declare
  t text;
begin
  foreach t in array array['rent_units', 'rent_tenancies', 'rent_changes', 'rent_payments', 'rent_costs'] loop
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

-- A tenancy or cost names a unit of the same account; a change or payment
-- names a tenancy of the same account.
create or replace function public.rent_unit_in_account(p_unit uuid, p_account uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.rent_units u where u.id = p_unit and u.account_id = p_account)
$$;

create or replace function public.rent_tenancy_in_account(p_tenancy uuid, p_account uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.rent_tenancies t where t.id = p_tenancy and t.account_id = p_account)
$$;

revoke execute on function public.rent_unit_in_account(uuid, uuid) from public, anon;
grant execute on function public.rent_unit_in_account(uuid, uuid) to authenticated;
revoke execute on function public.rent_tenancy_in_account(uuid, uuid) from public, anon;
grant execute on function public.rent_tenancy_in_account(uuid, uuid) to authenticated;

-- A tenancy names a unit and a person of the same account (person_in_account
-- is from 0010).
drop policy if exists "editors add" on public.rent_tenancies;
create policy "editors add" on public.rent_tenancies
  for insert with check (
    public.account_role(account_id) in ('owner', 'editor')
    and public.rent_unit_in_account(unit_id, account_id)
    and public.person_in_account(person_id, account_id)
  );

drop policy if exists "editors change" on public.rent_tenancies;
create policy "editors change" on public.rent_tenancies
  for update using (public.account_role(account_id) in ('owner', 'editor'))
  with check (
    public.account_role(account_id) in ('owner', 'editor')
    and public.rent_unit_in_account(unit_id, account_id)
    and public.person_in_account(person_id, account_id)
  );

drop policy if exists "editors add" on public.rent_costs;
create policy "editors add" on public.rent_costs
  for insert with check (
    public.account_role(account_id) in ('owner', 'editor')
    and public.rent_unit_in_account(unit_id, account_id)
  );

drop policy if exists "editors change" on public.rent_costs;
create policy "editors change" on public.rent_costs
  for update using (public.account_role(account_id) in ('owner', 'editor'))
  with check (
    public.account_role(account_id) in ('owner', 'editor')
    and public.rent_unit_in_account(unit_id, account_id)
  );

do $$
declare
  t text;
begin
  foreach t in array array['rent_changes', 'rent_payments'] loop
    execute format('drop policy if exists "editors add" on public.%I', t);
    execute format(
      'create policy "editors add" on public.%I for insert with check ('
      'public.account_role(account_id) in (''owner'', ''editor'') '
      'and public.rent_tenancy_in_account(tenancy_id, account_id))', t);

    execute format('drop policy if exists "editors change" on public.%I', t);
    execute format(
      'create policy "editors change" on public.%I for update using (public.account_role(account_id) in (''owner'', ''editor'')) '
      'with check (public.account_role(account_id) in (''owner'', ''editor'') '
      'and public.rent_tenancy_in_account(tenancy_id, account_id))', t);
  end loop;
end $$;
