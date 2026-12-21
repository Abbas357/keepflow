-- Cash Flow: the Shop (a point of sale with products, barcodes and stock).
--
-- Run after 0010. Only creates things, so it is safe on the live project and
-- safe to run twice. Nothing that exists is changed.
--
--   * shop_settings: one row per shop (address, phone, receipt footer). Its
--     id is the account's id, so two devices saving it write the same row.
--   * shop_categories, shop_products: the catalogue. A product removed is
--     only marked deleted, so old sales still name it.
--   * shop_sales, shop_sale_lines: every sale and what was on it, with the
--     name, price and cost copied at the time of sale.
--   * shop_stock_moves: opening stock, restocks, corrections (with a
--     reason) and returns. Stock is never stored as one number: it is these
--     moves less the lines of sales not undone, so two devices selling at
--     once both count.
--   * shop_purchases: stock bought from a supplier, paid now or owed.
--   * shop_payments: money a customer paid on credit, or paid to a supplier.
--   * shop_shifts: the till opened and closed, with the cash counted.
--   * People (customers and suppliers) are the people table of 0010.
--   * Money paid or received also writes an ordinary row in entries, whose
--     id is kept as entry_id. entries itself is unchanged.
--   * Members read; owners and editors write, as with entries. Rows are only
--     soft-deleted (deleted_at), so deletions sync.
--   * An app older than this migration never asks for these tables. A newer
--     app run against a project without them keeps their rows on the device
--     and uploads them once this has been run.

create table if not exists public.shop_settings (
  id         uuid primary key,
  account_id uuid not null references public.accounts (id) on delete cascade,
  address    text not null default '',
  phone      text not null default '',
  footer     text not null default '',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  deleted_at timestamptz
);

create table if not exists public.shop_categories (
  id         uuid primary key,
  account_id uuid not null references public.accounts (id) on delete cascade,
  name       text not null check (name <> ''),
  color      bigint not null,
  sort_order integer not null default 0,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  deleted_at timestamptz
);

create table if not exists public.shop_products (
  id          uuid primary key,
  account_id  uuid not null references public.accounts (id) on delete cascade,
  category_id uuid,
  name        text not null check (name <> ''),
  barcode     text not null default '',
  unit        text not null default 'piece',
  price       numeric(16, 2) not null default 0 check (price >= 0),
  cost        numeric(16, 2) not null default 0 check (cost >= 0),
  wholesale   numeric(16, 2) not null default 0 check (wholesale >= 0),
  min_stock   numeric(16, 3) not null default 0,
  photo       text,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  deleted_at  timestamptz
);

create table if not exists public.shop_purchases (
  id          uuid primary key,
  account_id  uuid not null references public.accounts (id) on delete cascade,
  supplier_id uuid,
  total       numeric(16, 2) not null check (total >= 0),
  paid        numeric(16, 2) not null default 0 check (paid >= 0),
  method      text not null default 'cash',
  note        text not null default '',
  entry_id    uuid,
  occurred_at timestamptz not null,
  created_by  text not null,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  deleted_at  timestamptz
);

create table if not exists public.shop_sales (
  id          uuid primary key,
  account_id  uuid not null references public.accounts (id) on delete cascade,
  number      integer not null,
  customer_id uuid,
  subtotal    numeric(16, 2) not null,
  discount    numeric(16, 2) not null default 0 check (discount >= 0),
  total       numeric(16, 2) not null check (total >= 0),
  paid        numeric(16, 2) not null check (paid >= 0),
  received    numeric(16, 2) not null default 0,
  method      text not null default 'cash',
  due_on      date,
  note        text not null default '',
  entry_id    uuid,
  occurred_at timestamptz not null,
  created_by  text not null,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  deleted_at  timestamptz
);

create table if not exists public.shop_sale_lines (
  id          uuid primary key,
  account_id  uuid not null references public.accounts (id) on delete cascade,
  sale_id     uuid not null,
  product_id  uuid,
  category_id uuid,
  name        text not null,
  unit        text not null default 'piece',
  quantity    numeric(16, 3) not null check (quantity > 0),
  price       numeric(16, 2) not null,
  cost        numeric(16, 2) not null default 0,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  deleted_at  timestamptz
);

create table if not exists public.shop_stock_moves (
  id          uuid primary key,
  account_id  uuid not null references public.accounts (id) on delete cascade,
  product_id  uuid not null,
  kind        text not null check (kind in ('opening', 'restock', 'correction', 'return')),
  quantity    numeric(16, 3) not null,
  cost        numeric(16, 2) not null default 0,
  purchase_id uuid,
  sale_id     uuid,
  line_id     uuid,
  refund      numeric(16, 2) not null default 0,
  credited    numeric(16, 2) not null default 0,
  entry_id    uuid,
  reason      text not null default '',
  expiry_on   date,
  occurred_at timestamptz not null,
  created_by  text not null,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  deleted_at  timestamptz
);

create table if not exists public.shop_payments (
  id          uuid primary key,
  account_id  uuid not null references public.accounts (id) on delete cascade,
  person_id   uuid not null,
  type        text not null check (type in ('in', 'out')),
  method      text not null default 'cash',
  amount      numeric(16, 2) not null check (amount > 0),
  note        text not null default '',
  entry_id    uuid,
  occurred_at timestamptz not null,
  created_by  text not null,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  deleted_at  timestamptz
);

create table if not exists public.shop_shifts (
  id         uuid primary key,
  account_id uuid not null references public.accounts (id) on delete cascade,
  opened_at  timestamptz not null,
  opening    numeric(16, 2) not null default 0,
  closed_at  timestamptz,
  counted    numeric(16, 2),
  expected   numeric(16, 2),
  note       text not null default '',
  created_by text not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  deleted_at timestamptz
);

create index if not exists shop_sales_time on public.shop_sales (account_id, occurred_at);
create index if not exists shop_sale_lines_sale on public.shop_sale_lines (sale_id);
create index if not exists shop_stock_moves_product on public.shop_stock_moves (product_id);

-- The same for every shop table: a sync index, the updated_at stamp, and
-- the policies of entries (members read; owners and editors add and change).
do $$
declare
  t text;
begin
  foreach t in array array[
    'shop_settings', 'shop_categories', 'shop_products', 'shop_purchases', 'shop_sales',
    'shop_sale_lines', 'shop_stock_moves', 'shop_payments', 'shop_shifts'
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
