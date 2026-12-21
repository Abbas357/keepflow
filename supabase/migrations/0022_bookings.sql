-- Cash Flow: Bookings and Rentals (a hall, tents or a car hired out by date).
--
-- Run after 0021. Only creates things, so it is safe on the live project and
-- safe to run twice. Nothing that exists is changed.
--
--   * booking_items: each thing hired out, how it is charged (per day, per
--     hour, or a fixed price per booking), its rate, how many there are and
--     a security deposit asked for it.
--   * bookings: the customer (a row of people, migration 0010), from and to
--     (timed is 1 when the hours count, for things charged per hour; when 0
--     they are calendar days at midnight UTC, the same in every time zone), the
--     place of the event, a discount, the deposit asked for, a note, and when
--     it was handed over (out_at), returned or cancelled. The app refuses a
--     booking of more than is free on its dates; two devices booking the last
--     ones offline cannot be refused, so both rows stay and the app marks
--     both as overbooked until one is changed or cancelled.
--   * booking_lines: the things booked, each with its quantity, rate and how
--     it is charged, copied from the thing and changeable for this booking.
--     A line's id is made from its booking and its place (booking_part_id),
--     so two devices changing one booking offline write the same rows.
--   * booking_charges: extra charges (delivery, decoration), a late charge
--     and a damage charge. Their ids are made the same way.
--   * booking_payments: money in (kind payment), a security deposit taken
--     (deposit), a deposit given back (deposit_back) and money given back on
--     a cancelled booking (refund), with its day, how it was paid and a note.
--     A deposit is held apart from income. One payment and its deposit share
--     a receipt_id. entry_id is the Cash In line a payment also wrote in a
--     cash book, when the person asked for one.
--   * Members read; owners and editors write, as with entries, and every row
--     must name a person, booking or thing of its own account. Rows are only
--     soft-deleted (deleted_at), so deletions sync.
--   * An app older than this migration never asks for these tables. A newer
--     app run against a project without them keeps their rows on the device
--     and uploads them once this has been run.

-- The id of a part of a booking: uuid v5 (url namespace) of
-- 'cashflow:booking:<booking>:<part>', as the app makes it, where part is
-- 'line:<n>', 'extra:<n>', 'late:0' or 'damage:0'. digest is from pgcrypto
-- (0001).
create or replace function public.booking_part_id(p_booking uuid, p_part text)
returns uuid language sql immutable set search_path = '' as $$
  select encode(set_byte(set_byte(h, 6, (get_byte(h, 6) & 15) | 80), 8, (get_byte(h, 8) & 63) | 128), 'hex')::uuid
  from (
    select substring(
      extensions.digest(
        decode('6ba7b8119dad11d180b400c04fd430c8', 'hex')
          || convert_to('cashflow:booking:' || p_booking::text || ':' || p_part, 'UTF8'),
        'sha1'
      ) from 1 for 16
    ) as h
  ) s
$$;

create table if not exists public.booking_items (
  id          uuid primary key,
  account_id  uuid not null references public.accounts (id) on delete cascade,
  name        text not null,
  charge      text not null default 'day' check (charge in ('day', 'hour', 'booking')),
  rate        numeric(16, 2) not null default 0 check (rate >= 0),
  quantity    integer not null default 1 check (quantity >= 1),
  deposit     numeric(16, 2) not null default 0 check (deposit >= 0),
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  deleted_at  timestamptz
);

create table if not exists public.bookings (
  id           uuid primary key,
  account_id   uuid not null references public.accounts (id) on delete cascade,
  person_id    uuid not null,
  starts_at    timestamptz not null,
  ends_at      timestamptz not null,
  timed        smallint not null default 0 check (timed in (0, 1)),
  place        text not null default '',
  discount     numeric(16, 2) not null default 0 check (discount >= 0),
  deposit      numeric(16, 2) not null default 0 check (deposit >= 0),
  note         text not null default '',
  out_at       timestamptz,
  returned_at  timestamptz,
  cancelled_at timestamptz,
  created_by   text not null,
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now(),
  deleted_at   timestamptz,
  check (ends_at >= starts_at)
);

create table if not exists public.booking_lines (
  id          uuid primary key,
  account_id  uuid not null references public.accounts (id) on delete cascade,
  booking_id  uuid not null,
  item_id     uuid not null,
  name        text not null default '',
  quantity    integer not null check (quantity >= 1),
  rate        numeric(16, 2) not null check (rate >= 0),
  charge      text not null default 'day' check (charge in ('day', 'hour', 'booking')),
  sort_order  integer not null default 0,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  deleted_at  timestamptz,
  -- A version 5 id is one made from a booking and a place: only its own.
  check (substr(id::text, 15, 1) <> '5' or id = public.booking_part_id(booking_id, 'line:' || sort_order))
);

create table if not exists public.booking_charges (
  id          uuid primary key,
  account_id  uuid not null references public.accounts (id) on delete cascade,
  booking_id  uuid not null,
  what        text not null default '',
  amount      numeric(16, 2) not null check (amount >= 0),
  kind        text not null default 'extra' check (kind in ('extra', 'late', 'damage')),
  sort_order  integer not null default 0,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  deleted_at  timestamptz,
  check (substr(id::text, 15, 1) <> '5' or id = public.booking_part_id(booking_id, kind || ':' || sort_order))
);

create table if not exists public.booking_payments (
  id          uuid primary key,
  account_id  uuid not null references public.accounts (id) on delete cascade,
  booking_id  uuid not null,
  receipt_id  uuid not null,
  amount      numeric(16, 2) not null check (amount > 0),
  kind        text not null default 'payment' check (kind in ('payment', 'deposit', 'deposit_back', 'refund')),
  occurred_at timestamptz not null,
  method      text not null default 'cash',
  note        text not null default '',
  entry_id    uuid,
  created_by  text not null,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  deleted_at  timestamptz
);

create index if not exists booking_lines_booking on public.booking_lines (booking_id);
create index if not exists booking_charges_booking on public.booking_charges (booking_id);
create index if not exists booking_payments_booking on public.booking_payments (booking_id);

-- The same for every table: a sync index, the updated_at stamp, the
-- policies of entries (members read; owners and editors add and change)
-- and live updates.
do $$
declare
  t text;
begin
  foreach t in array array['booking_items', 'bookings', 'booking_lines', 'booking_charges', 'booking_payments'] loop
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

-- The customer is a person of the same account (person_in_account is from
-- 0010).
drop policy if exists "editors add" on public.bookings;
create policy "editors add" on public.bookings
  for insert with check (
    public.account_role(account_id) in ('owner', 'editor')
    and public.person_in_account(person_id, account_id)
  );

drop policy if exists "editors change" on public.bookings;
create policy "editors change" on public.bookings
  for update using (public.account_role(account_id) in ('owner', 'editor'))
  with check (
    public.account_role(account_id) in ('owner', 'editor')
    and public.person_in_account(person_id, account_id)
  );

-- A line, charge or payment names a booking of the same account, and a line
-- a thing of the same account.
create or replace function public.booking_in_account(p_booking uuid, p_account uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.bookings b where b.id = p_booking and b.account_id = p_account)
$$;

create or replace function public.booking_item_in_account(p_item uuid, p_account uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.booking_items i where i.id = p_item and i.account_id = p_account)
$$;

revoke execute on function public.booking_in_account(uuid, uuid) from public, anon;
grant execute on function public.booking_in_account(uuid, uuid) to authenticated;
revoke execute on function public.booking_item_in_account(uuid, uuid) from public, anon;
grant execute on function public.booking_item_in_account(uuid, uuid) to authenticated;

do $$
declare
  t text;
begin
  foreach t in array array['booking_charges', 'booking_payments'] loop
    execute format('drop policy if exists "editors add" on public.%I', t);
    execute format(
      'create policy "editors add" on public.%I for insert with check ('
      'public.account_role(account_id) in (''owner'', ''editor'') '
      'and public.booking_in_account(booking_id, account_id))', t);

    execute format('drop policy if exists "editors change" on public.%I', t);
    execute format(
      'create policy "editors change" on public.%I for update using (public.account_role(account_id) in (''owner'', ''editor'')) '
      'with check (public.account_role(account_id) in (''owner'', ''editor'') '
      'and public.booking_in_account(booking_id, account_id))', t);
  end loop;
end $$;

drop policy if exists "editors add" on public.booking_lines;
create policy "editors add" on public.booking_lines
  for insert with check (
    public.account_role(account_id) in ('owner', 'editor')
    and public.booking_in_account(booking_id, account_id)
    and public.booking_item_in_account(item_id, account_id)
  );

drop policy if exists "editors change" on public.booking_lines;
create policy "editors change" on public.booking_lines
  for update using (public.account_role(account_id) in ('owner', 'editor'))
  with check (
    public.account_role(account_id) in ('owner', 'editor')
    and public.booking_in_account(booking_id, account_id)
    and public.booking_item_in_account(item_id, account_id)
  );
