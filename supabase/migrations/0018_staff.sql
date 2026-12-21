-- Cash Flow: Staff and Salary (employees, advances and monthly pay).
--
-- Run after 0017. Only creates things, so it is safe on the live project and
-- safe to run twice. Nothing that exists is changed.
--
--   * staff_settings: one row per account. Its id must be the account's id,
--     so two devices saving it write the same row. pay_day 0 is the last day
--     of the month; 1 to 28 is that day of the next month.
--   * staff_members: one employee (a row of people, migration 0010) from
--     joined_on to left_on, with a role, and salary a month or, with per
--     'day', that much for each day worked. The first and last month are
--     paid for the days worked in them. pay_from (the first day of a later
--     month) starts the pay later than joined_on, for someone who worked
--     there before the account was kept.
--   * staff_changes: a new salary (or daily rate) from from_month (the first
--     day of a month) on; earlier months keep the old one.
--   * staff_adjustments: something that counts in one month (month, the
--     first day): an advance (amount given on occurred_at, taken off pay
--     per_month at a time from that month, or all at once with none), a
--     deduction or a bonus (amount), days absent or, for daily wages, days
--     worked (days), each with a reason and who recorded it.
--   * staff_payments: salary paid for a month, with when, a note and who
--     recorded it. What is left of a month carries into the next, so a part
--     payment stays owed.
--   * An advance or a payment can also be an ordinary Cash Out line in a
--     cash book; entry_id keeps its id. entries itself is unchanged.
--   * Members read; owners and editors write, as with entries, and every row
--     must name an employee or person of its own account. Rows are only
--     soft-deleted (deleted_at), so deletions sync.
--   * An app older than this migration never asks for these tables. A newer
--     app run against a project without them keeps their rows on the device
--     and uploads them once this has been run.

create table if not exists public.staff_settings (
  id          uuid primary key check (id = account_id),
  account_id  uuid not null references public.accounts (id) on delete cascade,
  pay_day     smallint not null default 0 check (pay_day between 0 and 28),
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  deleted_at  timestamptz
);

create table if not exists public.staff_members (
  id          uuid primary key,
  account_id  uuid not null references public.accounts (id) on delete cascade,
  person_id   uuid not null,
  role        text not null default '',
  per         text not null default 'month',
  salary      numeric(16, 2) not null default 0 check (salary >= 0),
  joined_on   date not null,
  pay_from    date check (extract(day from pay_from) = 1),
  left_on     date,
  note        text not null default '',
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  deleted_at  timestamptz
);

create table if not exists public.staff_changes (
  id          uuid primary key,
  account_id  uuid not null references public.accounts (id) on delete cascade,
  member_id   uuid not null,
  salary      numeric(16, 2) not null check (salary >= 0),
  from_month  date not null check (extract(day from from_month) = 1),
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  deleted_at  timestamptz
);

create table if not exists public.staff_adjustments (
  id          uuid primary key,
  account_id  uuid not null references public.accounts (id) on delete cascade,
  member_id   uuid not null,
  kind        text not null,
  month       date not null check (extract(day from month) = 1),
  amount      numeric(16, 2) not null default 0 check (amount >= 0),
  days        numeric(6, 2) not null default 0 check (days >= 0),
  per_month   numeric(16, 2) check (per_month > 0),
  reason      text not null default '',
  occurred_at timestamptz not null,
  entry_id    uuid,
  created_by  text not null,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  deleted_at  timestamptz
);

create table if not exists public.staff_payments (
  id          uuid primary key,
  account_id  uuid not null references public.accounts (id) on delete cascade,
  member_id   uuid not null,
  month       date not null check (extract(day from month) = 1),
  amount      numeric(16, 2) not null check (amount > 0),
  occurred_at timestamptz not null,
  note        text not null default '',
  entry_id    uuid,
  created_by  text not null,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  deleted_at  timestamptz
);

create index if not exists staff_changes_member on public.staff_changes (member_id);
create index if not exists staff_adjustments_member on public.staff_adjustments (member_id, month);
create index if not exists staff_payments_member on public.staff_payments (member_id, month);

-- The same for every table: a sync index, the updated_at stamp, the
-- policies of entries (members read; owners and editors add and change)
-- and live updates.
do $$
declare
  t text;
begin
  foreach t in array array['staff_settings', 'staff_members', 'staff_changes', 'staff_adjustments', 'staff_payments'] loop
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

-- A change, adjustment or payment names an employee of the same account.
create or replace function public.staff_member_in_account(p_member uuid, p_account uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.staff_members m where m.id = p_member and m.account_id = p_account)
$$;

revoke execute on function public.staff_member_in_account(uuid, uuid) from public, anon;
grant execute on function public.staff_member_in_account(uuid, uuid) to authenticated;

-- An employee names a person of the same account (person_in_account is from
-- 0010).
drop policy if exists "editors add" on public.staff_members;
create policy "editors add" on public.staff_members
  for insert with check (
    public.account_role(account_id) in ('owner', 'editor')
    and public.person_in_account(person_id, account_id)
  );

drop policy if exists "editors change" on public.staff_members;
create policy "editors change" on public.staff_members
  for update using (public.account_role(account_id) in ('owner', 'editor'))
  with check (
    public.account_role(account_id) in ('owner', 'editor')
    and public.person_in_account(person_id, account_id)
  );

do $$
declare
  t text;
begin
  foreach t in array array['staff_changes', 'staff_adjustments', 'staff_payments'] loop
    execute format('drop policy if exists "editors add" on public.%I', t);
    execute format(
      'create policy "editors add" on public.%I for insert with check ('
      'public.account_role(account_id) in (''owner'', ''editor'') '
      'and public.staff_member_in_account(member_id, account_id))', t);

    execute format('drop policy if exists "editors change" on public.%I', t);
    execute format(
      'create policy "editors change" on public.%I for update using (public.account_role(account_id) in (''owner'', ''editor'')) '
      'with check (public.account_role(account_id) in (''owner'', ''editor'') '
      'and public.staff_member_in_account(member_id, account_id))', t);
  end loop;
end $$;
