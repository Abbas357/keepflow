-- KeepFlow: the cloud schema of the shell (Phase 1). The first migration of a new Supabase
-- project. Safe to run twice: it only creates, or replaces functions, triggers and policies.
--
-- It mirrors the device's tables (lib/data/db/app_database.dart) column for column. The app
-- uploads the rows changed on the device (upsert), then downloads every row whose updated_at
-- is newer than its last download (lib/services/cloud_sync.dart).
--
-- Rules kept here, not in the app:
--   * A top category (an `accounts` row) is seen only by its members. Its owner shares it by a
--     Gmail address or a QR code, as an editor or a viewer.
--   * Sub-categories (`categories`) are read by every member and written by owners and
--     editors. Viewers write nothing. A sub-category's parent is in the same top category.
--   * Nothing is deleted through the API but people removed from a category: rows are put in
--     the trash (trashed_at) or marked gone (deleted_at), so the change reaches every device.
--   * Nothing about a note's text is stored here yet; notes come in Phase 2.

create extension if not exists pgcrypto with schema extensions;

-- ------------------------------------------------------------------ profiles

create table if not exists public.profiles (
  id           uuid primary key references auth.users (id) on delete cascade,
  display_name text not null default '',
  email        text not null default '',
  avatar_url   text not null default '',
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now()
);

-- Google gives the name, address and photo; a name the person set is kept if Google sends none.
create or replace function public.handle_new_user()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  v_meta jsonb := coalesce(new.raw_user_meta_data, '{}'::jsonb);
begin
  insert into public.profiles (id, display_name, email, avatar_url)
  values (
    new.id,
    coalesce(v_meta ->> 'full_name', v_meta ->> 'name', v_meta ->> 'display_name', ''),
    coalesce(new.email, ''),
    coalesce(v_meta ->> 'avatar_url', v_meta ->> 'picture', '')
  )
  on conflict (id) do update
    set display_name = case when excluded.display_name = '' then public.profiles.display_name
                            else excluded.display_name end,
        email = excluded.email,
        avatar_url = excluded.avatar_url,
        updated_at = now();
  return new;
end $$;

drop trigger if exists on_auth_user_saved on auth.users;
create trigger on_auth_user_saved
  after insert or update of email, raw_user_meta_data on auth.users
  for each row execute function public.handle_new_user();

-- ---------------------------------------------------------- top categories

-- The device's own order of the tiles on Home (sort_order) and its role are not here.
create table if not exists public.accounts (
  id         uuid primary key,
  name       text not null,
  owner_id   uuid not null default auth.uid() references auth.users (id) on delete cascade,
  icon       text check (icon ~ '^[a-z0-9_]{1,32}$'),
  color      text check (color ~ '^[a-z0-9_]{1,32}$'),
  is_shared  boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  trashed_at timestamptz,
  deleted_at timestamptz
);

create index if not exists accounts_sync on public.accounts (updated_at, id);
create index if not exists accounts_owner on public.accounts (owner_id);

-- An invitation by email has no user until the person accepts it.
create table if not exists public.account_members (
  id           uuid primary key default gen_random_uuid(),
  account_id   uuid not null references public.accounts (id) on delete cascade,
  user_id      uuid references auth.users (id) on delete cascade,
  display_name text not null default '',
  email        text not null default '',
  role         text not null check (role in ('owner', 'editor', 'viewer')),
  status       text not null default 'pending' check (status in ('pending', 'active', 'declined')),
  responded_at timestamptz,
  invited_by   uuid default auth.uid() references auth.users (id) on delete set null,
  joined_at    timestamptz not null default now(),
  updated_at   timestamptz not null default now(),
  unique (account_id, user_id)
);

create index if not exists account_members_user on public.account_members (user_id);
create unique index if not exists account_members_email_once
  on public.account_members (account_id, lower(email)) where email <> '';
create index if not exists account_members_waiting
  on public.account_members (lower(email)) where status = 'pending';

-- The signed-in person's role in a top category, or null. Used by every rule below.
create or replace function public.account_role(p_account uuid)
returns text language sql stable security definer set search_path = '' as $$
  select role from public.account_members
  where account_id = p_account and user_id = auth.uid() and status = 'active'
$$;

-- The owner is the first member. Added even before a profile exists, or the owner could not see it.
create or replace function public.add_owner_member()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  insert into public.account_members (account_id, user_id, role, status, display_name, invited_by)
  values (
    new.id, new.owner_id, 'owner', 'active',
    coalesce((select p.display_name from public.profiles p where p.id = new.owner_id), ''),
    new.owner_id
  )
  on conflict (account_id, user_id) do nothing;
  return new;
end $$;

drop trigger if exists accounts_add_owner on public.accounts;
create trigger accounts_add_owner
  after insert on public.accounts
  for each row execute function public.add_owner_member();

-- Through the API an owner changes a member's role, or invites again someone who declined.
-- Accepting, declining and joining go through the functions below, so a stale copy uploaded by
-- a device cannot undo them.
create or replace function public.keep_member()
returns trigger language plpgsql set search_path = '' as $$
begin
  if current_user in ('authenticated', 'anon') then
    if old.status = 'declined' and new.status = 'pending' and old.user_id is null then
      new.responded_at := null;
      new.joined_at := now();
    else
      new.status := old.status;
      new.responded_at := old.responded_at;
      new.joined_at := old.joined_at;
    end if;
    new.account_id := old.account_id;
    new.user_id := old.user_id;
    new.display_name := old.display_name;
    new.email := old.email;
    new.invited_by := old.invited_by;
  end if;
  return new;
end $$;

drop trigger if exists account_members_keep on public.account_members;
create trigger account_members_keep
  before update on public.account_members
  for each row execute function public.keep_member();

-- ----------------------------------------------------------- sub-categories

-- parent_id is empty for one directly in the top category. It is checked by a trigger, not a
-- foreign key: a device may upload a sub-category before its parent.
create table if not exists public.categories (
  id         uuid primary key,
  account_id uuid not null references public.accounts (id) on delete cascade,
  parent_id  uuid check (parent_id <> id),
  name       text not null,
  icon       text check (icon ~ '^[a-z0-9_]{1,32}$'),
  color      text check (color ~ '^[a-z0-9_]{1,32}$'),
  position   double precision not null default 0,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  trashed_at timestamptz,
  deleted_at timestamptz
);

create index if not exists categories_sync on public.categories (updated_at, id);
create index if not exists categories_account on public.categories (account_id);
create index if not exists categories_parent on public.categories (parent_id) where parent_id is not null;

-- Looks at every row, not only those the writer may read, so a parent elsewhere cannot hide.
create or replace function public.check_category_parent()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if exists (
    select 1 from public.categories c
    where (c.id = new.parent_id or c.parent_id = new.id) and c.account_id <> new.account_id
  ) then
    raise exception 'A sub-category and its parent must be in the same category'
      using errcode = '23514';
  end if;
  return new;
end $$;

drop trigger if exists categories_same_account on public.categories;
create trigger categories_same_account
  before insert or update of parent_id, account_id on public.categories
  for each row execute function public.check_category_parent();

-- ------------------------------------------------------------ invitations

-- The address Google verified, from the sign-in itself: a profile is no proof of it.
create or replace function public.my_email()
returns text language sql stable security definer set search_path = '' as $$
  select lower(email) from auth.users where id = auth.uid()
$$;

create or replace function public.invite_is_mine(p_email text)
returns boolean language sql stable security definer set search_path = '' as $$
  select p_email <> '' and lower(p_email) = public.my_email()
$$;

-- Invitations waiting for me, with enough to decide: which category, who shared it, and the role.
create or replace function public.my_invitations()
returns table (
  member_id uuid, account_id uuid, account_name text,
  role text, invited_by_name text, invited_at timestamptz
)
language sql stable security definer set search_path = '' as $$
  select m.id, a.id, a.name, m.role, coalesce(p.display_name, ''), m.joined_at
  from public.account_members m
  join public.accounts a on a.id = m.account_id and a.deleted_at is null and a.trashed_at is null
  left join public.profiles p on p.id = m.invited_by
  where m.status = 'pending' and public.invite_is_mine(m.email)
  order by m.joined_at desc
$$;

-- Accepting makes me an active member: from then on the category and all in it reach my devices.
create or replace function public.accept_invitation(p_member uuid)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  v_account uuid;
begin
  select m.account_id into v_account from public.account_members m
   where m.id = p_member and m.status = 'pending' and public.invite_is_mine(m.email);
  if v_account is null then
    raise exception 'invitation not found';
  end if;
  -- Already in (by a QR code, say): the invitation is simply used up.
  if public.account_role(v_account) is not null then
    delete from public.account_members where id = p_member;
    return v_account;
  end if;
  update public.account_members m
     set user_id = auth.uid(),
         status = 'active',
         responded_at = now(),
         display_name = coalesce(
           nullif((select p.display_name from public.profiles p where p.id = auth.uid()), ''),
           m.display_name)
   where m.id = p_member;
  return v_account;
end $$;

create or replace function public.decline_invitation(p_member uuid)
returns void language plpgsql security definer set search_path = '' as $$
begin
  update public.account_members m
     set status = 'declined', responded_at = now()
   where m.id = p_member and m.status = 'pending' and public.invite_is_mine(m.email);
end $$;

-- A QR code for one category and role. It works for a day, or until the owner stops it.
create table if not exists public.account_invites (
  id         uuid primary key default gen_random_uuid(),
  account_id uuid not null references public.accounts (id) on delete cascade,
  role       text not null check (role in ('editor', 'viewer')),
  created_by uuid not null default auth.uid() references auth.users (id) on delete cascade,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null default now() + interval '1 day',
  stopped_at timestamptz
);

create index if not exists account_invites_account on public.account_invites (account_id);

-- What a scanned code is for, so the app can ask before joining.
create or replace function public.invite_code_details(p_code uuid)
returns table (
  account_id uuid, account_name text, role text, invited_by_name text,
  expires_at timestamptz, usable boolean, already_member boolean
)
language sql stable security definer set search_path = '' as $$
  select a.id, a.name, i.role, coalesce(p.display_name, ''), i.expires_at,
         i.stopped_at is null and i.expires_at > now() and a.deleted_at is null and a.trashed_at is null,
         public.account_role(a.id) is not null
  from public.account_invites i
  join public.accounts a on a.id = i.account_id
  left join public.profiles p on p.id = i.created_by
  where i.id = p_code
$$;

create or replace function public.join_with_code(p_code uuid)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  v public.account_invites%rowtype;
  v_name text;
  v_email text;
begin
  select * into v from public.account_invites where id = p_code;
  if v.id is null or v.stopped_at is not null or v.expires_at <= now() then
    raise exception 'This invitation has expired or was stopped';
  end if;
  if public.account_role(v.account_id) is not null then
    return v.account_id;
  end if;
  select p.display_name into v_name from public.profiles p where p.id = auth.uid();
  v_email := public.my_email();
  -- An invitation by email to the same person is used up by joining.
  delete from public.account_members m
   where m.account_id = v.account_id and m.status <> 'active'
     and m.email <> '' and lower(m.email) = lower(coalesce(v_email, ''));
  insert into public.account_members
    (account_id, user_id, role, status, display_name, email, invited_by, responded_at)
  values
    (v.account_id, auth.uid(), v.role, 'active', coalesce(v_name, ''), coalesce(v_email, ''),
     v.created_by, now())
  on conflict (account_id, user_id) do update
    set status = 'active', role = excluded.role, responded_at = now();
  return v.account_id;
end $$;

-- ------------------------------------------------------------ push devices

-- Each signed-in phone's Firebase token. The notify-changes function pushes to the others in a
-- shared category when someone changes something there.
create table if not exists public.push_devices (
  token      text primary key,
  user_id    uuid not null references auth.users (id) on delete cascade,
  platform   text not null default 'android',
  updated_at timestamptz not null default now()
);

create index if not exists push_devices_user on public.push_devices (user_id);

-- A phone signed in to another account before passes to whoever signs in on it now.
create or replace function public.register_push_device(p_token text, p_platform text default 'android')
returns void language sql security definer set search_path = '' as $$
  insert into public.push_devices (token, user_id, platform, updated_at)
  values (p_token, auth.uid(), p_platform, now())
  on conflict (token) do update
    set user_id = auth.uid(), platform = excluded.platform, updated_at = now()
$$;

create or replace function public.unregister_push_device(p_token text)
returns void language sql security definer set search_path = '' as $$
  delete from public.push_devices where token = p_token and user_id = auth.uid()
$$;

-- -------------------------------------------------------- deleting oneself

-- In one transaction: invitations to them, then the user, which takes with it their profile,
-- push devices, memberships, codes, and every category they own with all in it.
create or replace function public.delete_my_account()
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_me uuid := auth.uid();
  v_email text;
begin
  if v_me is null then
    raise exception 'Sign in first' using errcode = '42501';
  end if;
  v_email := public.my_email();
  delete from public.account_members m
   where m.user_id is null and coalesce(v_email, '') <> '' and lower(m.email) = v_email;
  delete from auth.users where id = v_me;
end $$;

-- ------------------------------------------------------------------ installs

-- One row per install, signed in or not: a random id tied to no account, the country and the
-- platform. Nobody reads it through the API (no policies); count it in the SQL editor:
--   select country, count(*) as installs from public.installs group by country order by 2 desc;
create table if not exists public.installs (
  id         uuid primary key,
  country    text check (country ~ '^[A-Z]{2}$'),
  platform   text not null check (platform ~ '^[a-z]{2,16}$'),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists installs_country on public.installs (country);

-- Signed out too: it touches only the one row whose random id that install holds.
create or replace function public.report_install(p_id uuid, p_country text, p_platform text)
returns void language sql security definer set search_path = '' as $$
  insert into public.installs (id, country, platform)
  values (p_id, p_country, p_platform)
  on conflict (id) do update
    set country = excluded.country, platform = excluded.platform, updated_at = now()
$$;

create or replace function public.delete_install(p_id uuid)
returns void language sql security definer set search_path = '' as $$
  delete from public.installs where id = p_id
$$;

-- ---------------------------------------------------------- server stamps

-- clock_timestamp, not now(): rows written in one statement get distinct, increasing stamps,
-- so downloads can page through them in order.
create or replace function public.touch_updated_at()
returns trigger language plpgsql set search_path = '' as $$
begin
  new.updated_at := clock_timestamp();
  return new;
end $$;

drop trigger if exists accounts_touch on public.accounts;
create trigger accounts_touch
  before insert or update on public.accounts
  for each row execute function public.touch_updated_at();

drop trigger if exists account_members_touch on public.account_members;
create trigger account_members_touch
  before insert or update on public.account_members
  for each row execute function public.touch_updated_at();

drop trigger if exists categories_touch on public.categories;
create trigger categories_touch
  before insert or update on public.categories
  for each row execute function public.touch_updated_at();

-- ------------------------------------------------------------------ rules

alter table public.profiles        enable row level security;
alter table public.accounts        enable row level security;
alter table public.account_members enable row level security;
alter table public.categories      enable row level security;
alter table public.account_invites enable row level security;
alter table public.push_devices    enable row level security;
alter table public.installs        enable row level security;

revoke all on public.installs from public, anon, authenticated;

-- Read only: profiles are written from the sign-in (handle_new_user), never by the app.
drop policy if exists "own profile" on public.profiles;
create policy "own profile" on public.profiles
  for select using (id = auth.uid());

-- By owner_id as well: an upload of a new category is read back before its owner's member row exists.
drop policy if exists "members see the category" on public.accounts;
create policy "members see the category" on public.accounts
  for select using (owner_id = auth.uid() or public.account_role(id) is not null);
drop policy if exists "anyone makes their own" on public.accounts;
create policy "anyone makes their own" on public.accounts
  for insert with check (owner_id = auth.uid());
drop policy if exists "owner changes it" on public.accounts;
create policy "owner changes it" on public.accounts
  for update using (public.account_role(id) = 'owner') with check (owner_id = auth.uid());

drop policy if exists "members see each other" on public.account_members;
create policy "members see each other" on public.account_members
  for select using (public.account_role(account_id) is not null);
drop policy if exists "owner invites by email" on public.account_members;
create policy "owner invites by email" on public.account_members
  for insert with check (
    public.account_role(account_id) = 'owner'
    and role <> 'owner' and status = 'pending' and user_id is null
    and email ~* '^[^@\s]+@[^@\s]+\.[^@\s]+$'
  );
drop policy if exists "owner changes roles" on public.account_members;
create policy "owner changes roles" on public.account_members
  for update using (public.account_role(account_id) = 'owner' and role <> 'owner')
  with check (role <> 'owner');
drop policy if exists "owner removes, members leave" on public.account_members;
create policy "owner removes, members leave" on public.account_members
  for delete using (
    role <> 'owner' and (public.account_role(account_id) = 'owner' or user_id = auth.uid())
  );

drop policy if exists "members read sub-categories" on public.categories;
create policy "members read sub-categories" on public.categories
  for select using (public.account_role(account_id) is not null);
drop policy if exists "editors add sub-categories" on public.categories;
create policy "editors add sub-categories" on public.categories
  for insert with check (public.account_role(account_id) in ('owner', 'editor'));
drop policy if exists "editors change sub-categories" on public.categories;
create policy "editors change sub-categories" on public.categories
  for update using (public.account_role(account_id) in ('owner', 'editor'))
  with check (public.account_role(account_id) in ('owner', 'editor'));
-- No delete policy: sub-categories are trashed or marked gone, so the change syncs.

drop policy if exists "owner makes and stops codes" on public.account_invites;
create policy "owner makes and stops codes" on public.account_invites
  for all using (public.account_role(account_id) = 'owner')
  with check (public.account_role(account_id) = 'owner' and created_by = auth.uid());

drop policy if exists "own devices" on public.push_devices;
create policy "own devices" on public.push_devices
  for select using (user_id = auth.uid());

-- ------------------------------------------------------------ who may call

-- Trigger functions are not callable through the API at all.
revoke execute on function
  public.handle_new_user(),
  public.add_owner_member(),
  public.keep_member(),
  public.check_category_parent(),
  public.touch_updated_at(),
  public.my_email(),
  public.invite_is_mine(text)
from public, anon, authenticated;

revoke execute on function
  public.account_role(uuid),
  public.my_invitations(),
  public.accept_invitation(uuid),
  public.decline_invitation(uuid),
  public.invite_code_details(uuid),
  public.join_with_code(uuid),
  public.register_push_device(text, text),
  public.unregister_push_device(text),
  public.delete_my_account(),
  public.report_install(uuid, text, text),
  public.delete_install(uuid)
from public, anon;

-- account_role() runs inside the rules as the signed-in person, so they must be able to call it.
grant execute on function
  public.account_role(uuid),
  public.my_invitations(),
  public.accept_invitation(uuid),
  public.decline_invitation(uuid),
  public.invite_code_details(uuid),
  public.join_with_code(uuid),
  public.register_push_device(text, text),
  public.unregister_push_device(text),
  public.delete_my_account()
to authenticated;

grant execute on function public.report_install(uuid, text, text), public.delete_install(uuid)
  to anon, authenticated;

-- ------------------------------------------------------------------ realtime

-- Signed-in devices hear of a change and download it straight away.
do $$
declare
  t text;
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    foreach t in array array['accounts', 'account_members', 'categories'] loop
      if not exists (
        select 1 from pg_publication_tables
        where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = t
      ) then
        execute format('alter publication supabase_realtime add table public.%I', t);
      end if;
    end loop;
  end if;
end $$;
