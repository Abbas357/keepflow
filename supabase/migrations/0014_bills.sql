-- Cash Flow: Bills and Subscriptions (repeating bills with due dates).
--
-- Run after 0013. Only creates things, so it is safe on the live project and
-- safe to run twice. Nothing that exists is changed.
--
--   * bills: the bills of an account: name, amount (or an amount that
--     varies, such as electricity), how often it repeats (weekly, monthly,
--     every_n months, yearly or once), starts_on (the first due day of its
--     schedule), due_day (the day of the month it falls on; 31 is the last
--     day of a shorter month), how many days before to remind, an optional
--     category and note, and when it was paused or ended. Every due day is
--     worked out from starts_on, so a schedule never drifts; changing it
--     moves starts_on past what is already paid.
--   * bill_payments: a due day paid or skipped (period), with the amount,
--     when, a note, who recorded it (created_by) and the id of the Cash Out
--     line it wrote in a cash book (entry_id), if any. That line is an
--     ordinary row of entries; entries itself is unchanged.
--   * Members read; owners and editors write, as with entries, and a payment
--     must belong to a bill of its own account. Rows are only soft-deleted
--     (deleted_at), so deletions sync.
--   * An app older than this migration never asks for these tables. A newer
--     app run against a project without them keeps their rows on the device
--     and uploads them once this has been run.

create table if not exists public.bills (
  id          uuid primary key,
  account_id  uuid not null references public.accounts (id) on delete cascade,
  name        text not null check (name <> ''),
  amount      numeric(16, 2) not null default 0 check (amount >= 0),
  varies      smallint not null default 0,
  every       text not null default 'monthly',
  every_n     smallint not null default 1 check (every_n > 0),
  starts_on   date not null,
  due_day     smallint not null default 1 check (due_day between 1 and 31),
  remind_days smallint not null default 3 check (remind_days >= 0),
  category    text not null default '',
  note        text not null default '',
  paused_on   date,
  ended_on    date,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  deleted_at  timestamptz
);

create table if not exists public.bill_payments (
  id          uuid primary key,
  account_id  uuid not null references public.accounts (id) on delete cascade,
  bill_id     uuid not null,
  kind        text not null default 'paid' check (kind in ('paid', 'skipped')),
  period      date not null,
  amount      numeric(16, 2) not null default 0 check (amount >= 0),
  occurred_at timestamptz not null,
  note        text not null default '',
  entry_id    uuid,
  created_by  text not null,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  deleted_at  timestamptz
);

create index if not exists bill_payments_bill on public.bill_payments (bill_id, period);

-- The same for both tables: a sync index, the updated_at stamp, the
-- policies of entries (members read; owners and editors add and change)
-- and live updates.
do $$
declare
  t text;
begin
  foreach t in array array['bills', 'bill_payments'] loop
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

-- A payment belongs to a bill of the same account.
create or replace function public.bill_in_account(p_bill uuid, p_account uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.bills b where b.id = p_bill and b.account_id = p_account)
$$;

revoke execute on function public.bill_in_account(uuid, uuid) from public, anon;
grant execute on function public.bill_in_account(uuid, uuid) to authenticated;

drop policy if exists "editors add" on public.bill_payments;
create policy "editors add" on public.bill_payments
  for insert with check (
    public.account_role(account_id) in ('owner', 'editor')
    and public.bill_in_account(bill_id, account_id)
  );

drop policy if exists "editors change" on public.bill_payments;
create policy "editors change" on public.bill_payments
  for update using (public.account_role(account_id) in ('owner', 'editor'))
  with check (
    public.account_role(account_id) in ('owner', 'editor')
    and public.bill_in_account(bill_id, account_id)
  );
