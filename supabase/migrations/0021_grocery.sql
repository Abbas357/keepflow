-- Cash Flow: Grocery and Ration (the month's ration list, bought against a
-- budget).
--
-- Run after 0020. Only creates things, so it is safe on the live project and
-- safe to run twice. Nothing that exists is changed.
--
--   * grocery_items: the household's list: name, unit (piece, kg, litre,
--     pack), the usual quantity for a month, a category and its place in the
--     list. price is a price typed by the person, dated by priced_at; the app
--     takes whichever is newer, that or the last price paid.
--   * grocery_months: a month (its 1st) and its budget. Its id is made from
--     the account and the month (grocery_month_id), so two devices starting
--     the same month offline write the same row and no other account can
--     take that id first.
--   * grocery_lines: what a month plans: an item of the list or a one-off
--     name, the planned quantity and the price it was planned at. An item's
--     line has an id made from its month and item (grocery_line_id), for the
--     same reason. A line planned at 0 holds something bought that was not
--     on the list.
--   * grocery_purchases: a quantity bought on a line, the price of one unit,
--     the day and an optional shop. Everything bought on one trip shares
--     trip_id. entry_id is the one Cash Out line a trip wrote in a cash
--     book, when the person asked for one. Two people buying the same thing
--     offline both keep their purchase.
--   * Members read; owners and editors write, as with entries, and every row
--     must name a month, item or line of its own account. Rows are only
--     soft-deleted (deleted_at), so deletions sync.
--   * An app older than this migration never asks for these tables. A newer
--     app run against a project without them keeps their rows on the device
--     and uploads them once this has been run.

-- uuid v5 (url namespace) of a name, as the app makes it. digest is from
-- pgcrypto (0001).
create or replace function public.grocery_uuid(p_name text)
returns uuid language sql immutable set search_path = '' as $$
  select encode(set_byte(set_byte(h, 6, (get_byte(h, 6) & 15) | 80), 8, (get_byte(h, 8) & 63) | 128), 'hex')::uuid
  from (
    select substring(
      extensions.digest(decode('6ba7b8119dad11d180b400c04fd430c8', 'hex') || convert_to(p_name, 'UTF8'), 'sha1')
      from 1 for 16
    ) as h
  ) s
$$;

create or replace function public.grocery_month_id(p_account uuid, p_month date)
returns uuid language sql immutable set search_path = '' as $$
  select public.grocery_uuid('cashflow:grocery:' || p_account::text || ':month:' || to_char(p_month, 'YYYY-MM'))
$$;

create or replace function public.grocery_line_id(p_month uuid, p_item uuid)
returns uuid language sql immutable set search_path = '' as $$
  select public.grocery_uuid('cashflow:grocery:' || p_month::text || ':item:' || p_item::text)
$$;

create table if not exists public.grocery_items (
  id          uuid primary key,
  account_id  uuid not null references public.accounts (id) on delete cascade,
  name        text not null,
  unit        text not null default 'piece',
  usual       numeric(16, 3) not null default 0 check (usual >= 0),
  category    text not null default 'other',
  sort_order  integer not null default 0,
  price       numeric(16, 2) not null default 0 check (price >= 0),
  priced_at   timestamptz,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  deleted_at  timestamptz
);

create table if not exists public.grocery_months (
  id          uuid primary key,
  account_id  uuid not null references public.accounts (id) on delete cascade,
  month       date not null check (extract(day from month) = 1),
  budget      numeric(16, 2) not null default 0 check (budget >= 0),
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  deleted_at  timestamptz,
  check (id = public.grocery_month_id(account_id, month))
);

create table if not exists public.grocery_lines (
  id          uuid primary key,
  account_id  uuid not null references public.accounts (id) on delete cascade,
  month_id    uuid not null,
  item_id     uuid,
  name        text not null default '',
  unit        text not null default 'piece',
  category    text not null default 'other',
  planned     numeric(16, 3) not null default 0 check (planned >= 0),
  price       numeric(16, 2) not null default 0 check (price >= 0),
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  deleted_at  timestamptz,
  -- An item's line has the one id made from its month and item.
  check (item_id is null or id = public.grocery_line_id(month_id, item_id))
);

create table if not exists public.grocery_purchases (
  id          uuid primary key,
  account_id  uuid not null references public.accounts (id) on delete cascade,
  line_id     uuid not null,
  trip_id     uuid not null,
  quantity    numeric(16, 3) not null check (quantity > 0),
  price       numeric(16, 2) not null check (price >= 0),
  bought_on   date not null,
  shop        text not null default '',
  entry_id    uuid,
  created_by  text not null,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  deleted_at  timestamptz
);

create index if not exists grocery_lines_month on public.grocery_lines (month_id);
create index if not exists grocery_purchases_line on public.grocery_purchases (line_id);

-- The same for every table: a sync index, the updated_at stamp, the
-- policies of entries (members read; owners and editors add and change)
-- and live updates.
do $$
declare
  t text;
begin
  foreach t in array array['grocery_items', 'grocery_months', 'grocery_lines', 'grocery_purchases'] loop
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

-- A line names a month, and an item when it has one, of the same account; a
-- purchase names a line of the same account.
create or replace function public.grocery_month_in_account(p_month uuid, p_account uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.grocery_months m where m.id = p_month and m.account_id = p_account)
$$;

create or replace function public.grocery_item_in_account(p_item uuid, p_account uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select p_item is null or exists (select 1 from public.grocery_items i where i.id = p_item and i.account_id = p_account)
$$;

create or replace function public.grocery_line_in_account(p_line uuid, p_account uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.grocery_lines l where l.id = p_line and l.account_id = p_account)
$$;

revoke execute on function public.grocery_month_in_account(uuid, uuid) from public, anon;
revoke execute on function public.grocery_item_in_account(uuid, uuid) from public, anon;
revoke execute on function public.grocery_line_in_account(uuid, uuid) from public, anon;
grant execute on function public.grocery_month_in_account(uuid, uuid) to authenticated;
grant execute on function public.grocery_item_in_account(uuid, uuid) to authenticated;
grant execute on function public.grocery_line_in_account(uuid, uuid) to authenticated;

drop policy if exists "editors add" on public.grocery_lines;
create policy "editors add" on public.grocery_lines
  for insert with check (
    public.account_role(account_id) in ('owner', 'editor')
    and public.grocery_month_in_account(month_id, account_id)
    and public.grocery_item_in_account(item_id, account_id)
  );

drop policy if exists "editors change" on public.grocery_lines;
create policy "editors change" on public.grocery_lines
  for update using (public.account_role(account_id) in ('owner', 'editor'))
  with check (
    public.account_role(account_id) in ('owner', 'editor')
    and public.grocery_month_in_account(month_id, account_id)
    and public.grocery_item_in_account(item_id, account_id)
  );

drop policy if exists "editors add" on public.grocery_purchases;
create policy "editors add" on public.grocery_purchases
  for insert with check (
    public.account_role(account_id) in ('owner', 'editor')
    and public.grocery_line_in_account(line_id, account_id)
  );

drop policy if exists "editors change" on public.grocery_purchases;
create policy "editors change" on public.grocery_purchases
  for update using (public.account_role(account_id) in ('owner', 'editor'))
  with check (
    public.account_role(account_id) in ('owner', 'editor')
    and public.grocery_line_in_account(line_id, account_id)
  );
