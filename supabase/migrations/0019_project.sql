-- Cash Flow: Project (one job with a budget, costs and client payments).
--
-- Run after 0018. Only creates things, so it is safe on the live project and
-- safe to run twice. Nothing that exists is changed.
--
--   * projects: one per account. Its id must be the account's id, so two
--     devices setting it up write the same row and no other account can
--     take that id first. The client (a row of people, migration 0010), the
--     agreed price as first agreed, the start day, an optional end day, and
--     finished_on once the job is marked finished (nothing is added until it
--     is reopened; the app keeps to that).
--   * project_headings: the budget, one row per heading (materials, labour,
--     transport, other, or any added) with the amount planned. The four
--     headings a project starts with have ids made from the account
--     (project_heading_ids), so two devices setting it up write the same
--     rows; a heading added later has a random id.
--   * project_price_changes: the agreed price changing, with its day and
--     reason. amount is what it went up by (extra work), or down by when
--     below zero. The price now is projects.price plus every change, so
--     changes made on two devices both count.
--   * project_costs: money spent, under a heading, with its day, a note and
--     a photo of the bill (a file on the device that took it).
--   * project_receipts: money received from the client, with its day and a
--     note.
--   * Members read; owners and editors write, as with entries, and every row
--     must name a person or heading of its own account. Rows are only
--     soft-deleted (deleted_at), so deletions sync.
--   * An app older than this migration never asks for these tables. A newer
--     app run against a project without them keeps their rows on the device
--     and uploads them once this has been run.

-- The ids of the four headings a project starts with: uuid v5 (url
-- namespace) of 'cashflow:project:<account>:heading:<code>', as the app
-- makes them. digest is from pgcrypto (0001).
create or replace function public.project_heading_ids(p_account uuid)
returns uuid[] language sql immutable set search_path = '' as $$
  select array_agg(encode(set_byte(set_byte(h, 6, (get_byte(h, 6) & 15) | 80), 8, (get_byte(h, 8) & 63) | 128), 'hex')::uuid)
  from (
    select substring(
      extensions.digest(
        decode('6ba7b8119dad11d180b400c04fd430c8', 'hex')
          || convert_to('cashflow:project:' || p_account::text || ':heading:' || code, 'UTF8'),
        'sha1'
      ) from 1 for 16
    ) as h
    from unnest(array['materials', 'labour', 'transport', 'other']) as code
  ) s
$$;

create table if not exists public.projects (
  id          uuid primary key check (id = account_id),
  account_id  uuid not null references public.accounts (id) on delete cascade,
  client_id   uuid,
  price       numeric(16, 2) not null default 0 check (price >= 0),
  start_on    date not null,
  end_on      date,
  finished_on date,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  deleted_at  timestamptz
);

create table if not exists public.project_headings (
  id          uuid primary key,
  account_id  uuid not null references public.accounts (id) on delete cascade,
  name        text not null,
  planned     numeric(16, 2) not null default 0 check (planned >= 0),
  sort_order  integer not null default 0,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  deleted_at  timestamptz,
  -- A version 5 id is one made from an account: only its own.
  check (substr(id::text, 15, 1) <> '5' or id = any (public.project_heading_ids(account_id)))
);

create table if not exists public.project_price_changes (
  id          uuid primary key,
  account_id  uuid not null references public.accounts (id) on delete cascade,
  amount      numeric(16, 2) not null check (amount <> 0),
  reason      text not null default '',
  occurred_at timestamptz not null,
  created_by  text not null,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  deleted_at  timestamptz
);

create table if not exists public.project_costs (
  id          uuid primary key,
  account_id  uuid not null references public.accounts (id) on delete cascade,
  heading_id  uuid,
  amount      numeric(16, 2) not null check (amount > 0),
  occurred_at timestamptz not null,
  note        text not null default '',
  photo       text,
  created_by  text not null,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  deleted_at  timestamptz
);

create table if not exists public.project_receipts (
  id          uuid primary key,
  account_id  uuid not null references public.accounts (id) on delete cascade,
  amount      numeric(16, 2) not null check (amount > 0),
  occurred_at timestamptz not null,
  note        text not null default '',
  created_by  text not null,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  deleted_at  timestamptz
);

create index if not exists project_costs_heading on public.project_costs (heading_id);

-- The same for every table: a sync index, the updated_at stamp, the
-- policies of entries (members read; owners and editors add and change)
-- and live updates.
do $$
declare
  t text;
begin
  foreach t in array array['projects', 'project_headings', 'project_price_changes', 'project_costs', 'project_receipts'] loop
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

-- The client is a person of the same account (person_in_account is from
-- 0010).
drop policy if exists "editors add" on public.projects;
create policy "editors add" on public.projects
  for insert with check (
    public.account_role(account_id) in ('owner', 'editor')
    and (client_id is null or public.person_in_account(client_id, account_id))
  );

drop policy if exists "editors change" on public.projects;
create policy "editors change" on public.projects
  for update using (public.account_role(account_id) in ('owner', 'editor'))
  with check (
    public.account_role(account_id) in ('owner', 'editor')
    and (client_id is null or public.person_in_account(client_id, account_id))
  );

-- A cost names a heading of the same account, or none.
create or replace function public.project_heading_in_account(p_heading uuid, p_account uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.project_headings h where h.id = p_heading and h.account_id = p_account)
$$;

revoke execute on function public.project_heading_in_account(uuid, uuid) from public, anon;
grant execute on function public.project_heading_in_account(uuid, uuid) to authenticated;

drop policy if exists "editors add" on public.project_costs;
create policy "editors add" on public.project_costs
  for insert with check (
    public.account_role(account_id) in ('owner', 'editor')
    and (heading_id is null or public.project_heading_in_account(heading_id, account_id))
  );

drop policy if exists "editors change" on public.project_costs;
create policy "editors change" on public.project_costs
  for update using (public.account_role(account_id) in ('owner', 'editor'))
  with check (
    public.account_role(account_id) in ('owner', 'editor')
    and (heading_id is null or public.project_heading_in_account(heading_id, account_id))
  );
