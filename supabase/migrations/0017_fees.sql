-- Cash Flow: Fee Collection (an academy, tuition centre or gym with monthly
-- fees).
--
-- Run after 0016. Only creates things, so it is safe on the live project and
-- safe to run twice. Nothing that exists is changed.
--
--   * fee_groups: a class, batch or membership plan of an account, with its
--     monthly fee and the day of the month it is due (31 is the last day of a
--     shorter month; 0 is the day each member joined).
--   * fee_members: one member or student (a row of people, migration 0010)
--     in one group, from joined_on to left_on (they owe the whole month they
--     leave in and nothing after). fee is null while they pay the group's
--     fee.
--   * fee_changes: from from_month (the first day of a month) on, either a
--     group's new fee (no member_id; it counts for everyone on the group's
--     fee), or for one member: a fee of their own such as a discount, the
--     group's fee again (no amount), or a move to another group (group_id).
--   * fee_charges: a one-time charge on a member, such as admission or an
--     exam fee, owed from due_on.
--   * fee_payments: money received from a member, with when, a note and who
--     recorded it (created_by). A payment without charge_id names no month:
--     the app pays off the oldest month still owed first, so payments
--     recorded on two devices offline both count. With charge_id it pays
--     that charge. The rows written together share receipt_id.
--   * Members read; owners and editors write, as with entries, and every row
--     must name a group, member, person or charge of its own account. Rows
--     are only soft-deleted (deleted_at), so deletions sync.
--   * An app older than this migration never asks for these tables. A newer
--     app run against a project without them keeps their rows on the device
--     and uploads them once this has been run.

create table if not exists public.fee_groups (
  id          uuid primary key,
  account_id  uuid not null references public.accounts (id) on delete cascade,
  name        text not null check (name <> ''),
  fee         numeric(16, 2) not null default 0 check (fee >= 0),
  due_day     smallint not null default 10 check (due_day between 0 and 31),
  sort_order  integer not null default 0,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  deleted_at  timestamptz
);

create table if not exists public.fee_members (
  id          uuid primary key,
  account_id  uuid not null references public.accounts (id) on delete cascade,
  person_id   uuid not null,
  group_id    uuid not null,
  fee         numeric(16, 2) check (fee >= 0),
  joined_on   date not null,
  left_on     date,
  note        text not null default '',
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  deleted_at  timestamptz
);

create table if not exists public.fee_changes (
  id          uuid primary key,
  account_id  uuid not null references public.accounts (id) on delete cascade,
  member_id   uuid,
  group_id    uuid,
  amount      numeric(16, 2) check (amount >= 0),
  from_month  date not null check (extract(day from from_month) = 1),
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  deleted_at  timestamptz,
  check (member_id is not null or (group_id is not null and amount is not null))
);

create table if not exists public.fee_charges (
  id          uuid primary key,
  account_id  uuid not null references public.accounts (id) on delete cascade,
  member_id   uuid not null,
  what        text not null check (what <> ''),
  amount      numeric(16, 2) not null check (amount > 0),
  due_on      date not null,
  created_by  text not null,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  deleted_at  timestamptz
);

create table if not exists public.fee_payments (
  id          uuid primary key,
  account_id  uuid not null references public.accounts (id) on delete cascade,
  member_id   uuid not null,
  charge_id   uuid,
  receipt_id  uuid not null,
  amount      numeric(16, 2) not null check (amount > 0),
  occurred_at timestamptz not null,
  note        text not null default '',
  created_by  text not null,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  deleted_at  timestamptz
);

create index if not exists fee_members_group on public.fee_members (group_id);
create index if not exists fee_changes_member on public.fee_changes (member_id);
create index if not exists fee_charges_member on public.fee_charges (member_id);
create index if not exists fee_payments_member on public.fee_payments (member_id, occurred_at);

-- The same for every table: a sync index, the updated_at stamp, the
-- policies of entries (members read; owners and editors add and change)
-- and live updates.
do $$
declare
  t text;
begin
  foreach t in array array['fee_groups', 'fee_members', 'fee_changes', 'fee_charges', 'fee_payments'] loop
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

-- A member names a group of the same account, a change a member or group of
-- it, and a charge or payment a member (and a charge) of it.
create or replace function public.fee_group_in_account(p_group uuid, p_account uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.fee_groups g where g.id = p_group and g.account_id = p_account)
$$;

create or replace function public.fee_member_in_account(p_member uuid, p_account uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.fee_members m where m.id = p_member and m.account_id = p_account)
$$;

create or replace function public.fee_charge_in_account(p_charge uuid, p_account uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.fee_charges c where c.id = p_charge and c.account_id = p_account)
$$;

revoke execute on function public.fee_group_in_account(uuid, uuid) from public, anon;
grant execute on function public.fee_group_in_account(uuid, uuid) to authenticated;
revoke execute on function public.fee_member_in_account(uuid, uuid) from public, anon;
grant execute on function public.fee_member_in_account(uuid, uuid) to authenticated;
revoke execute on function public.fee_charge_in_account(uuid, uuid) from public, anon;
grant execute on function public.fee_charge_in_account(uuid, uuid) to authenticated;

-- A member names a group and a person of the same account (person_in_account
-- is from 0010).
drop policy if exists "editors add" on public.fee_members;
create policy "editors add" on public.fee_members
  for insert with check (
    public.account_role(account_id) in ('owner', 'editor')
    and public.fee_group_in_account(group_id, account_id)
    and public.person_in_account(person_id, account_id)
  );

drop policy if exists "editors change" on public.fee_members;
create policy "editors change" on public.fee_members
  for update using (public.account_role(account_id) in ('owner', 'editor'))
  with check (
    public.account_role(account_id) in ('owner', 'editor')
    and public.fee_group_in_account(group_id, account_id)
    and public.person_in_account(person_id, account_id)
  );

drop policy if exists "editors add" on public.fee_changes;
create policy "editors add" on public.fee_changes
  for insert with check (
    public.account_role(account_id) in ('owner', 'editor')
    and (member_id is null or public.fee_member_in_account(member_id, account_id))
    and (group_id is null or public.fee_group_in_account(group_id, account_id))
  );

drop policy if exists "editors change" on public.fee_changes;
create policy "editors change" on public.fee_changes
  for update using (public.account_role(account_id) in ('owner', 'editor'))
  with check (
    public.account_role(account_id) in ('owner', 'editor')
    and (member_id is null or public.fee_member_in_account(member_id, account_id))
    and (group_id is null or public.fee_group_in_account(group_id, account_id))
  );

drop policy if exists "editors add" on public.fee_charges;
create policy "editors add" on public.fee_charges
  for insert with check (
    public.account_role(account_id) in ('owner', 'editor')
    and public.fee_member_in_account(member_id, account_id)
  );

drop policy if exists "editors change" on public.fee_charges;
create policy "editors change" on public.fee_charges
  for update using (public.account_role(account_id) in ('owner', 'editor'))
  with check (
    public.account_role(account_id) in ('owner', 'editor')
    and public.fee_member_in_account(member_id, account_id)
  );

drop policy if exists "editors add" on public.fee_payments;
create policy "editors add" on public.fee_payments
  for insert with check (
    public.account_role(account_id) in ('owner', 'editor')
    and public.fee_member_in_account(member_id, account_id)
    and (charge_id is null or public.fee_charge_in_account(charge_id, account_id))
  );

drop policy if exists "editors change" on public.fee_payments;
create policy "editors change" on public.fee_payments
  for update using (public.account_role(account_id) in ('owner', 'editor'))
  with check (
    public.account_role(account_id) in ('owner', 'editor')
    and public.fee_member_in_account(member_id, account_id)
    and (charge_id is null or public.fee_charge_in_account(charge_id, account_id))
  );
