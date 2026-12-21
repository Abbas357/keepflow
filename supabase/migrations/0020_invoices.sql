-- Cash Flow: Invoices (bills to customers, with payments and who is late).
--
-- Run after 0019. Only creates things, so it is safe on the live project and
-- safe to run twice. Nothing that exists is changed.
--
--   * invoice_settings: one per account. Its id must be the account's id, so
--     two devices setting it up write the same row and no other account can
--     take that id first. The business printed at the top of an invoice, the
--     prefix, the number to start from, the days until an invoice is due and
--     a tax percent for new invoices.
--   * invoice_items: things billed often, with a unit price, offered while a
--     line is typed.
--   * invoices: the customer (a row of people, migration 0010), the date, the
--     due date, a discount as an amount or a percent, one tax percent worked
--     out after the discount, and a note. issued_at is null for an estimate.
--     prefix and number are given when it is issued and kept when it is
--     cancelled. There is no counter row: the app takes the next number from
--     the numbers used, so two devices never write the same counter. Two
--     devices issuing offline can give the same number; both rows stay and
--     the app marks the later one.
--   * invoice_lines: what, quantity and unit price, in order. A line's id is
--     made from its invoice and its place (invoice_line_id), so two devices
--     changing one invoice offline write the same rows instead of two sets
--     of lines, and no other account can take those ids first.
--   * invoice_payments: money received on an invoice, with its day, how it
--     was paid and a note. One payment from a customer that pays several
--     invoices is several rows with one receipt_id. entry_id is the Cash In
--     line it also wrote in a cash book, when the person asked for one.
--   * Members read; owners and editors write, as with entries, and every row
--     must name a person or invoice of its own account. Rows are only
--     soft-deleted (deleted_at), so deletions sync.
--   * An app older than this migration never asks for these tables. A newer
--     app run against a project without them keeps their rows on the device
--     and uploads them once this has been run.

-- The id of line n of an invoice: uuid v5 (url namespace) of
-- 'cashflow:invoice:<invoice>:line:<n>', as the app makes it. digest is from
-- pgcrypto (0001).
create or replace function public.invoice_line_id(p_invoice uuid, p_index integer)
returns uuid language sql immutable set search_path = '' as $$
  select encode(set_byte(set_byte(h, 6, (get_byte(h, 6) & 15) | 80), 8, (get_byte(h, 8) & 63) | 128), 'hex')::uuid
  from (
    select substring(
      extensions.digest(
        decode('6ba7b8119dad11d180b400c04fd430c8', 'hex')
          || convert_to('cashflow:invoice:' || p_invoice::text || ':line:' || p_index::text, 'UTF8'),
        'sha1'
      ) from 1 for 16
    ) as h
  ) s
$$;

create table if not exists public.invoice_settings (
  id           uuid primary key check (id = account_id),
  account_id   uuid not null references public.accounts (id) on delete cascade,
  name         text not null default '',
  address      text not null default '',
  phone        text not null default '',
  tax_number   text not null default '',
  footer       text not null default '',
  prefix       text not null default '',
  start_number integer not null default 1 check (start_number >= 1),
  due_days     integer not null default 0 check (due_days >= 0),
  tax_percent  numeric(6, 3) not null default 0 check (tax_percent >= 0 and tax_percent <= 100),
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now(),
  deleted_at   timestamptz
);

create table if not exists public.invoice_items (
  id          uuid primary key,
  account_id  uuid not null references public.accounts (id) on delete cascade,
  name        text not null,
  price       numeric(16, 2) not null default 0 check (price >= 0),
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  deleted_at  timestamptz
);

create table if not exists public.invoices (
  id            uuid primary key,
  account_id    uuid not null references public.accounts (id) on delete cascade,
  person_id     uuid not null,
  prefix        text not null default '',
  number        integer check (number is null or number >= 1),
  issued_on     date not null,
  due_on        date not null,
  discount      numeric(16, 2) not null default 0 check (discount >= 0),
  discount_kind text not null default 'amount' check (discount_kind in ('amount', 'percent')),
  tax_percent   numeric(6, 3) not null default 0 check (tax_percent >= 0 and tax_percent <= 100),
  note          text not null default '',
  issued_at     timestamptz,
  cancelled_at  timestamptz,
  created_by    text not null,
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now(),
  deleted_at    timestamptz,
  -- An estimate has no number; an issued invoice has one.
  check ((issued_at is null) = (number is null))
);

create table if not exists public.invoice_lines (
  id          uuid primary key,
  account_id  uuid not null references public.accounts (id) on delete cascade,
  invoice_id  uuid not null,
  what        text not null,
  quantity    numeric(16, 3) not null check (quantity > 0),
  price       numeric(16, 2) not null check (price >= 0),
  sort_order  integer not null default 0,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  deleted_at  timestamptz,
  -- A version 5 id is one made from an invoice and a place: only its own.
  check (substr(id::text, 15, 1) <> '5' or id = public.invoice_line_id(invoice_id, sort_order))
);

create table if not exists public.invoice_payments (
  id          uuid primary key,
  account_id  uuid not null references public.accounts (id) on delete cascade,
  invoice_id  uuid not null,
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

create index if not exists invoice_lines_invoice on public.invoice_lines (invoice_id);
create index if not exists invoice_payments_invoice on public.invoice_payments (invoice_id);

-- The same for every table: a sync index, the updated_at stamp, the
-- policies of entries (members read; owners and editors add and change)
-- and live updates.
do $$
declare
  t text;
begin
  foreach t in array array['invoice_settings', 'invoice_items', 'invoices', 'invoice_lines', 'invoice_payments'] loop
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
drop policy if exists "editors add" on public.invoices;
create policy "editors add" on public.invoices
  for insert with check (
    public.account_role(account_id) in ('owner', 'editor')
    and public.person_in_account(person_id, account_id)
  );

drop policy if exists "editors change" on public.invoices;
create policy "editors change" on public.invoices
  for update using (public.account_role(account_id) in ('owner', 'editor'))
  with check (
    public.account_role(account_id) in ('owner', 'editor')
    and public.person_in_account(person_id, account_id)
  );

-- A line or a payment names an invoice of the same account.
create or replace function public.invoice_in_account(p_invoice uuid, p_account uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.invoices i where i.id = p_invoice and i.account_id = p_account)
$$;

revoke execute on function public.invoice_in_account(uuid, uuid) from public, anon;
grant execute on function public.invoice_in_account(uuid, uuid) to authenticated;

do $$
declare
  t text;
begin
  foreach t in array array['invoice_lines', 'invoice_payments'] loop
    execute format('drop policy if exists "editors add" on public.%I', t);
    execute format(
      'create policy "editors add" on public.%I for insert with check ('
      'public.account_role(account_id) in (''owner'', ''editor'') '
      'and public.invoice_in_account(invoice_id, account_id))', t);

    execute format('drop policy if exists "editors change" on public.%I', t);
    execute format(
      'create policy "editors change" on public.%I for update using (public.account_role(account_id) in (''owner'', ''editor'')) '
      'with check (public.account_role(account_id) in (''owner'', ''editor'') '
      'and public.invoice_in_account(invoice_id, account_id))', t);
  end loop;
end $$;
