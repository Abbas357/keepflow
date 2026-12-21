-- Cash Flow: the Debt Tracker (money lent and borrowed, person by person).
--
-- Run after 0009. Only creates things, so it is safe on the live project and
-- safe to run twice. Nothing that exists is changed.
--
--   * people: the people of an account (name, phone, email). The Debt
--     Tracker is the first to use it; later account types share it.
--   * debt_entries: money given to, taken from and settled with a person.
--     type is the way the money moved, as in entries: give is out, take is
--     in, a settle goes whichever way the money came back. due_on is a
--     calendar day.
--   * debt_notices: cloud only. What the notify-debts Edge Function has
--     already pushed to the other person, so each push goes once, and how
--     many went to someone in a day, so nobody can be pestered with them.
--   * Members read; owners and editors write, as with entries. Rows are only
--     soft-deleted (deleted_at), so deletions sync.
--   * An app older than this migration never asks for these tables. A newer
--     app run against a project without them keeps their rows on the device
--     and uploads them once this has been run.

-- -------------------------------------------------------------------- people

create table if not exists public.people (
  id         uuid primary key,
  account_id uuid not null references public.accounts (id) on delete cascade,
  name       text not null check (name <> ''),
  phone      text not null default '',
  email      text not null default '',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  deleted_at timestamptz
);

create index if not exists people_sync on public.people (updated_at, id);
create index if not exists people_account on public.people (account_id);

drop trigger if exists people_touch on public.people;
create trigger people_touch
  before insert or update on public.people
  for each row execute function public.touch_updated_at();

alter table public.people enable row level security;

drop policy if exists "members read people" on public.people;
create policy "members read people" on public.people
  for select using (public.account_role(account_id) is not null);

drop policy if exists "editors add people" on public.people;
create policy "editors add people" on public.people
  for insert with check (public.account_role(account_id) in ('owner', 'editor'));

drop policy if exists "editors change people" on public.people;
create policy "editors change people" on public.people
  for update using (public.account_role(account_id) in ('owner', 'editor'))
  with check (public.account_role(account_id) in ('owner', 'editor'));

-- -------------------------------------------------------------- debt entries

create table if not exists public.debt_entries (
  id          uuid primary key,
  account_id  uuid not null references public.accounts (id) on delete cascade,
  person_id   uuid not null references public.people (id) on delete cascade,
  kind        text not null check (kind in ('give', 'take', 'settle')),
  type        text not null check (type in ('in', 'out')),
  amount      numeric(16, 2) not null check (amount > 0),
  note        text not null default '',
  occurred_at timestamptz not null,
  due_on      date,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  deleted_at  timestamptz,
  check ((kind = 'give' and type = 'out') or (kind = 'take' and type = 'in') or kind = 'settle')
);

create index if not exists debt_entries_sync on public.debt_entries (updated_at, id);
create index if not exists debt_entries_account on public.debt_entries (account_id);
create index if not exists debt_entries_person on public.debt_entries (person_id, occurred_at);

drop trigger if exists debt_entries_touch on public.debt_entries;
create trigger debt_entries_touch
  before insert or update on public.debt_entries
  for each row execute function public.touch_updated_at();

-- A line belongs to a person of the same account.
create or replace function public.person_in_account(p_person uuid, p_account uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.people p where p.id = p_person and p.account_id = p_account)
$$;

revoke execute on function public.person_in_account(uuid, uuid) from public, anon;
grant execute on function public.person_in_account(uuid, uuid) to authenticated;

alter table public.debt_entries enable row level security;

drop policy if exists "members read debts" on public.debt_entries;
create policy "members read debts" on public.debt_entries
  for select using (public.account_role(account_id) is not null);

drop policy if exists "editors add debts" on public.debt_entries;
create policy "editors add debts" on public.debt_entries
  for insert with check (
    public.account_role(account_id) in ('owner', 'editor')
    and public.person_in_account(person_id, account_id)
  );

drop policy if exists "editors change debts" on public.debt_entries;
create policy "editors change debts" on public.debt_entries
  for update using (public.account_role(account_id) in ('owner', 'editor'))
  with check (
    public.account_role(account_id) in ('owner', 'editor')
    and public.person_in_account(person_id, account_id)
  );
-- No delete policies: people and debts are soft-deleted so the change syncs.

-- ------------------------------------------------------------- debt notices

-- Written and read only by the notify-debts Edge Function (service role):
-- row level security is on and no policy lets anyone else in.
create table if not exists public.debt_notices (
  id         uuid primary key default gen_random_uuid(),
  account_id uuid not null references public.accounts (id) on delete cascade,
  entry_id   uuid not null references public.debt_entries (id) on delete cascade,
  stage      text not null,
  recipient  uuid not null references auth.users (id) on delete cascade,
  sender     uuid references auth.users (id) on delete set null,
  sent_at    timestamptz not null default now(),
  unique (entry_id, stage)
);

create index if not exists debt_notices_recipient on public.debt_notices (recipient, sent_at);

alter table public.debt_notices enable row level security;

-- Which of these addresses belong to Cash Flow users. For the Edge Function
-- only: an app could otherwise use it to find out who has an account.
create or replace function public.users_by_email(p_emails text[])
returns table (id uuid, email text) language sql stable security definer set search_path = '' as $$
  select p.id, lower(p.email) from public.profiles p
   where p.email <> '' and lower(p.email) = any (p_emails)
$$;

revoke execute on function public.users_by_email(text[]) from public, anon, authenticated;
grant execute on function public.users_by_email(text[]) to service_role;

-- ------------------------------------------------------------------ realtime

do $$
declare
  t text;
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    foreach t in array array['people', 'debt_entries'] loop
      begin
        execute format('alter publication supabase_realtime add table public.%I', t);
      exception when duplicate_object then null;
      end;
    end loop;
  end if;
end $$;
