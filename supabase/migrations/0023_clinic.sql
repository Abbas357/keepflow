-- Cash Flow: Clinic (patients by day, fees collected and each doctor's share).
--
-- Run after 0022. Only creates things, so it is safe on the live project and
-- safe to run twice. Nothing that exists is changed.
--
-- Money only: no table has a place for a diagnosis, a prescription or a test
-- result.
--
--   * clinic_details: one per account. Its id must be the account's id, so
--     two devices setting it up write the same row. The clinic's name,
--     address and phone for the top of a receipt, and the follow up days: a
--     patient seen again within them is offered the follow up fee.
--   * clinic_doctors: each doctor and how their share is worked out: a
--     percent of what their patients are charged, a fixed amount per patient,
--     or none (the owner). left_at is set for one no longer here.
--   * clinic_services: consultation, follow up, dressing and so on, each with
--     its fee and whether the doctor's share applies to it. kind marks the
--     one consultation and the one follow up.
--   * clinic_visits: the patient (a row of people, migration 0010), the
--     doctor, when they came, an optional age, a discount or a free visit
--     with its reason, the doctor's share rule when it was taken, when they
--     were seen and the day of the next visit. The token number is not
--     stored: the app works it out from the order of each day's visits, so
--     two devices taking visits offline never give the same token twice.
--   * clinic_visit_lines: the services of a visit with the fee charged for
--     each. A line's id is made from its visit and its place
--     (clinic_part_id), so two devices changing one visit offline write the
--     same rows.
--   * clinic_payments: money from a patient for a visit. One payment that
--     covers several visits, oldest first, writes one row per visit with the
--     same receipt_id. entry_id is the Cash In line it also wrote in a cash
--     book, when the person asked for one.
--   * clinic_costs: rent, staff, supplies, and whether it was paid from the
--     cash drawer.
--   * clinic_payouts: money paid to a doctor towards their share.
--   * Members read; owners and editors write, as with entries, and every row
--     must name a person, doctor or visit of its own account. Rows are only
--     soft-deleted (deleted_at), so deletions sync.
--   * An app older than this migration never asks for these tables. A newer
--     app run against a project without them keeps their rows on the device
--     and uploads them once this has been run.

-- The id of a part of a visit: uuid v5 (url namespace) of
-- 'cashflow:clinic:<visit>:<part>', as the app makes it, where part is
-- 'line:<n>'. digest is from pgcrypto (0001).
create or replace function public.clinic_part_id(p_visit uuid, p_part text)
returns uuid language sql immutable set search_path = '' as $$
  select encode(set_byte(set_byte(h, 6, (get_byte(h, 6) & 15) | 80), 8, (get_byte(h, 8) & 63) | 128), 'hex')::uuid
  from (
    select substring(
      extensions.digest(
        decode('6ba7b8119dad11d180b400c04fd430c8', 'hex')
          || convert_to('cashflow:clinic:' || p_visit::text || ':' || p_part, 'UTF8'),
        'sha1'
      ) from 1 for 16
    ) as h
  ) s
$$;

create table if not exists public.clinic_details (
  id             uuid primary key check (id = account_id),
  account_id     uuid not null references public.accounts (id) on delete cascade,
  name           text not null default '',
  address        text not null default '',
  phone          text not null default '',
  follow_up_days integer not null default 7 check (follow_up_days >= 0),
  created_at     timestamptz not null default now(),
  updated_at     timestamptz not null default now(),
  deleted_at     timestamptz
);

create table if not exists public.clinic_doctors (
  id          uuid primary key,
  account_id  uuid not null references public.accounts (id) on delete cascade,
  name        text not null,
  share_kind  text not null default 'none' check (share_kind in ('percent', 'fixed', 'none')),
  share_value numeric(16, 2) not null default 0 check (share_value >= 0),
  left_at     timestamptz,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  deleted_at  timestamptz
);

create table if not exists public.clinic_services (
  id            uuid primary key,
  account_id    uuid not null references public.accounts (id) on delete cascade,
  name          text not null,
  fee           numeric(16, 2) not null default 0 check (fee >= 0),
  share_applies smallint not null default 1 check (share_applies in (0, 1)),
  kind          text not null default 'other' check (kind in ('consultation', 'follow_up', 'other')),
  sort_order    integer not null default 0,
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now(),
  deleted_at    timestamptz
);

create table if not exists public.clinic_visits (
  id          uuid primary key,
  account_id  uuid not null references public.accounts (id) on delete cascade,
  person_id   uuid not null,
  doctor_id   uuid not null,
  occurred_at timestamptz not null,
  age         integer check (age >= 0),
  discount    numeric(16, 2) not null default 0 check (discount >= 0),
  free        smallint not null default 0 check (free in (0, 1)),
  reason      text not null default '',
  share_kind  text not null default 'none' check (share_kind in ('percent', 'fixed', 'none')),
  share_value numeric(16, 2) not null default 0 check (share_value >= 0),
  seen_at     timestamptz,
  next_on     date,
  created_by  text not null,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  deleted_at  timestamptz
);

create table if not exists public.clinic_visit_lines (
  id            uuid primary key,
  account_id    uuid not null references public.accounts (id) on delete cascade,
  visit_id      uuid not null,
  service_id    uuid not null,
  name          text not null default '',
  fee           numeric(16, 2) not null default 0 check (fee >= 0),
  share_applies smallint not null default 1 check (share_applies in (0, 1)),
  sort_order    integer not null default 0,
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now(),
  deleted_at    timestamptz,
  -- A version 5 id is one made from a visit and a place: only its own.
  check (substr(id::text, 15, 1) <> '5' or id = public.clinic_part_id(visit_id, 'line:' || sort_order))
);

create table if not exists public.clinic_payments (
  id          uuid primary key,
  account_id  uuid not null references public.accounts (id) on delete cascade,
  visit_id    uuid not null,
  receipt_id  uuid not null,
  amount      numeric(16, 2) not null check (amount > 0),
  occurred_at timestamptz not null,
  method      text not null default 'cash',
  note        text not null default '',
  entry_id    uuid,
  created_by  text not null,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  deleted_at  timestamptz
);

create table if not exists public.clinic_costs (
  id          uuid primary key,
  account_id  uuid not null references public.accounts (id) on delete cascade,
  what        text not null default '',
  amount      numeric(16, 2) not null check (amount > 0),
  occurred_at timestamptz not null,
  from_cash   smallint not null default 1 check (from_cash in (0, 1)),
  created_by  text not null,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  deleted_at  timestamptz
);

create table if not exists public.clinic_payouts (
  id          uuid primary key,
  account_id  uuid not null references public.accounts (id) on delete cascade,
  doctor_id   uuid not null,
  amount      numeric(16, 2) not null check (amount > 0),
  occurred_at timestamptz not null,
  from_cash   smallint not null default 1 check (from_cash in (0, 1)),
  note        text not null default '',
  created_by  text not null,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  deleted_at  timestamptz
);

create index if not exists clinic_visits_person on public.clinic_visits (person_id);
create index if not exists clinic_visit_lines_visit on public.clinic_visit_lines (visit_id);
create index if not exists clinic_payments_visit on public.clinic_payments (visit_id);

-- The same for every table: a sync index, the updated_at stamp, the
-- policies of entries (members read; owners and editors add and change)
-- and live updates.
do $$
declare
  t text;
begin
  foreach t in array array['clinic_details', 'clinic_doctors', 'clinic_services', 'clinic_visits',
                           'clinic_visit_lines', 'clinic_payments', 'clinic_costs', 'clinic_payouts'] loop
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

-- A visit, line, payment or payout names a doctor or visit of the same
-- account.
create or replace function public.clinic_doctor_in_account(p_doctor uuid, p_account uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.clinic_doctors d where d.id = p_doctor and d.account_id = p_account)
$$;

create or replace function public.clinic_visit_in_account(p_visit uuid, p_account uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.clinic_visits v where v.id = p_visit and v.account_id = p_account)
$$;

revoke execute on function public.clinic_doctor_in_account(uuid, uuid) from public, anon;
grant execute on function public.clinic_doctor_in_account(uuid, uuid) to authenticated;
revoke execute on function public.clinic_visit_in_account(uuid, uuid) from public, anon;
grant execute on function public.clinic_visit_in_account(uuid, uuid) to authenticated;

-- The patient is a person, and the doctor a doctor, of the same account
-- (person_in_account is from 0010).
drop policy if exists "editors add" on public.clinic_visits;
create policy "editors add" on public.clinic_visits
  for insert with check (
    public.account_role(account_id) in ('owner', 'editor')
    and public.person_in_account(person_id, account_id)
    and public.clinic_doctor_in_account(doctor_id, account_id)
  );

drop policy if exists "editors change" on public.clinic_visits;
create policy "editors change" on public.clinic_visits
  for update using (public.account_role(account_id) in ('owner', 'editor'))
  with check (
    public.account_role(account_id) in ('owner', 'editor')
    and public.person_in_account(person_id, account_id)
    and public.clinic_doctor_in_account(doctor_id, account_id)
  );

do $$
declare
  t text;
begin
  foreach t in array array['clinic_visit_lines', 'clinic_payments'] loop
    execute format('drop policy if exists "editors add" on public.%I', t);
    execute format(
      'create policy "editors add" on public.%I for insert with check ('
      'public.account_role(account_id) in (''owner'', ''editor'') '
      'and public.clinic_visit_in_account(visit_id, account_id))', t);

    execute format('drop policy if exists "editors change" on public.%I', t);
    execute format(
      'create policy "editors change" on public.%I for update using (public.account_role(account_id) in (''owner'', ''editor'')) '
      'with check (public.account_role(account_id) in (''owner'', ''editor'') '
      'and public.clinic_visit_in_account(visit_id, account_id))', t);
  end loop;
end $$;

drop policy if exists "editors add" on public.clinic_payouts;
create policy "editors add" on public.clinic_payouts
  for insert with check (
    public.account_role(account_id) in ('owner', 'editor')
    and public.clinic_doctor_in_account(doctor_id, account_id)
  );

drop policy if exists "editors change" on public.clinic_payouts;
create policy "editors change" on public.clinic_payouts
  for update using (public.account_role(account_id) in ('owner', 'editor'))
  with check (
    public.account_role(account_id) in ('owner', 'editor')
    and public.clinic_doctor_in_account(doctor_id, account_id)
  );
