-- Cash Flow: the Committee (group savings: everyone pays each round, one
-- member takes the pot).
--
-- Run after 0012. Only creates things, so it is safe on the live project and
-- safe to run twice. Nothing that exists is changed.
--
--   * committees: one per account. Its id must be the account's id, so two
--     devices setting it up write the same row and no other account can
--     take that id first. The amount each share pays
--     a round, how often a round comes (weekly, monthly or every N days),
--     the first collection day, and how the order of taking the pot is
--     decided (by hand, drawn all at once, or drawn each round).
--   * committee_shares: a member's place in the committee. The member is a
--     row of people (migration 0010); a member with two shares has two rows.
--     position is the round the share takes the pot in, empty until drawn.
--   * committee_draws: every spin of the wheel: the round, the share picked,
--     when, by whom (created_by), and whether it redrew a round.
--   * committee_payments: money collected from a share for a round; a part
--     payment is one row of several.
--   * committee_payouts: the pot handed over for a round, with the day. Its
--     id must be committee_payout_id(account, round), the id the app makes,
--     so a round is paid out once and no other account can take that id.
--   * Members read; owners and editors write, as with entries, and every row
--     must name a person or share of its own account. Rows are only
--     soft-deleted (deleted_at), so deletions sync.
--   * An app older than this migration never asks for these tables. A newer
--     app run against a project without them keeps their rows on the device
--     and uploads them once this has been run.

create table if not exists public.committees (
  id          uuid primary key check (id = account_id),
  account_id  uuid not null references public.accounts (id) on delete cascade,
  amount      numeric(16, 2) not null check (amount > 0),
  every       text not null default 'monthly',
  every_days  integer not null default 30 check (every_days > 0),
  start_on    date not null,
  order_by    text not null default 'hand',
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  deleted_at  timestamptz
);

create table if not exists public.committee_shares (
  id          uuid primary key,
  account_id  uuid not null references public.accounts (id) on delete cascade,
  person_id   uuid not null,
  position    integer check (position > 0),
  sort_order  integer not null default 0,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  deleted_at  timestamptz
);

create table if not exists public.committee_draws (
  id          uuid primary key,
  account_id  uuid not null references public.accounts (id) on delete cascade,
  round       integer not null check (round > 0),
  share_id    uuid not null,
  redraw      smallint not null default 0,
  drawn_at    timestamptz not null,
  created_by  text not null,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  deleted_at  timestamptz
);

create table if not exists public.committee_payments (
  id          uuid primary key,
  account_id  uuid not null references public.accounts (id) on delete cascade,
  share_id    uuid not null,
  round       integer not null check (round > 0),
  amount      numeric(16, 2) not null check (amount > 0),
  occurred_at timestamptz not null,
  created_by  text not null,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  deleted_at  timestamptz
);

-- The id of a round's payout: uuid v5 (url namespace) of
-- 'cashflow:committee:<account>:payout:<round>', as the app makes it.
-- digest is from pgcrypto (0001).
create or replace function public.committee_payout_id(p_account uuid, p_round integer)
returns uuid language sql immutable set search_path = '' as $$
  select encode(set_byte(set_byte(h, 6, (get_byte(h, 6) & 15) | 80), 8, (get_byte(h, 8) & 63) | 128), 'hex')::uuid
  from (
    select substring(
      extensions.digest(
        decode('6ba7b8119dad11d180b400c04fd430c8', 'hex')
          || convert_to('cashflow:committee:' || p_account::text || ':payout:' || p_round::text, 'UTF8'),
        'sha1'
      ) from 1 for 16
    ) as h
  ) s
$$;

create table if not exists public.committee_payouts (
  id          uuid primary key,
  account_id  uuid not null references public.accounts (id) on delete cascade,
  round       integer not null check (round > 0),
  share_id    uuid not null,
  amount      numeric(16, 2) not null default 0,
  occurred_at timestamptz not null,
  created_by  text not null,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  deleted_at  timestamptz,
  check (id = public.committee_payout_id(account_id, round))
);

create index if not exists committee_payments_share on public.committee_payments (share_id, round);

-- The same for every table: a sync index, the updated_at stamp, the
-- policies of entries (members read; owners and editors add and change)
-- and live updates, so members watching see a spin as it happens.
do $$
declare
  t text;
begin
  foreach t in array array[
    'committees', 'committee_shares', 'committee_draws', 'committee_payments', 'committee_payouts'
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

-- A draw, payment or payout names a share of the same account.
create or replace function public.committee_share_in_account(p_share uuid, p_account uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.committee_shares s where s.id = p_share and s.account_id = p_account)
$$;

revoke execute on function public.committee_share_in_account(uuid, uuid) from public, anon;
grant execute on function public.committee_share_in_account(uuid, uuid) to authenticated;

-- A share names a person of the same account (person_in_account is from 0010).
drop policy if exists "editors add" on public.committee_shares;
create policy "editors add" on public.committee_shares
  for insert with check (
    public.account_role(account_id) in ('owner', 'editor')
    and public.person_in_account(person_id, account_id)
  );

drop policy if exists "editors change" on public.committee_shares;
create policy "editors change" on public.committee_shares
  for update using (public.account_role(account_id) in ('owner', 'editor'))
  with check (
    public.account_role(account_id) in ('owner', 'editor')
    and public.person_in_account(person_id, account_id)
  );

do $$
declare
  t text;
begin
  foreach t in array array['committee_draws', 'committee_payments', 'committee_payouts'] loop
    execute format('drop policy if exists "editors add" on public.%I', t);
    execute format(
      'create policy "editors add" on public.%I for insert with check ('
      'public.account_role(account_id) in (''owner'', ''editor'') '
      'and public.committee_share_in_account(share_id, account_id))', t);

    execute format('drop policy if exists "editors change" on public.%I', t);
    execute format(
      'create policy "editors change" on public.%I for update using (public.account_role(account_id) in (''owner'', ''editor'')) '
      'with check (public.account_role(account_id) in (''owner'', ''editor'') '
      'and public.committee_share_in_account(share_id, account_id))', t);
  end loop;
end $$;
