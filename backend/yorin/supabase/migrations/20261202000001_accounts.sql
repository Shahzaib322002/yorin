-- Yorin accounts: profiles, devices, cloud library sync, QR device login, friends.
-- Contract: docs/ACCOUNTS_PLAN.md and contracts/fixtures/sync/README.md. RLS on every table.

-- ── Profiles ────────────────────────────────────────────────────────────────────────────────
create table public.profiles (
  user_id uuid primary key references auth.users (id) on delete cascade,
  display_name text not null default '' check (char_length(display_name) <= 40),
  avatar_url text,
  -- Short code friends type to add you (8 chars, no look-alike letters).
  friend_code text not null unique,
  share_activity boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create or replace function public.new_friend_code() returns text
language plpgsql volatile as $$
declare
  alphabet constant text := 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';
  code text;
begin
  loop
    code := '';
    for i in 1..8 loop
      code := code || substr(alphabet, 1 + floor(random() * length(alphabet))::int, 1);
    end loop;
    exit when not exists (select 1 from public.profiles where friend_code = code);
  end loop;
  return code;
end $$;

-- A profile for every new auth user, named from Google/Discord.
create or replace function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into public.profiles (user_id, display_name, avatar_url, friend_code)
  values (
    new.id,
    left(coalesce(new.raw_user_meta_data ->> 'full_name', new.raw_user_meta_data ->> 'name',
                  new.raw_user_meta_data ->> 'user_name', split_part(new.email, '@', 1), ''), 40),
    new.raw_user_meta_data ->> 'avatar_url',
    public.new_friend_code()
  );
  return new;
end $$;

create trigger on_auth_user_created after insert on auth.users
  for each row execute function public.handle_new_user();

alter table public.profiles enable row level security;
create policy "own profile" on public.profiles for select using (user_id = auth.uid());
create policy "update own profile" on public.profiles for update using (user_id = auth.uid())
  with check (user_id = auth.uid());

-- ── Devices ─────────────────────────────────────────────────────────────────────────────────
create table public.devices (
  id uuid primary key,
  user_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
  name text not null default '',
  platform text not null check (platform in ('ios', 'android', 'tv', 'desktop')),
  app_version text not null default '',
  created_at timestamptz not null default now(),
  last_seen timestamptz not null default now()
);
alter table public.devices enable row level security;
create policy "own devices" on public.devices for all using (user_id = auth.uid())
  with check (user_id = auth.uid());

-- ── Sync tables ─────────────────────────────────────────────────────────────────────────────
-- Each row: the client's data as JSON, the client's `updated_at` (decides who wins), a tombstone flag and `rev`,
-- a server sequence number the pull cursor uses. Writes go only through sync_push (per-user lock), so a user's
-- revs are assigned in commit order and `rev > cursor` never misses a row.
create sequence public.sync_rev;

create table public.library_items (
  user_id uuid not null references auth.users (id) on delete cascade,
  item_key text not null check (char_length(item_key) <= 1024),
  kind text not null check (kind in ('manga', 'anime', 'movie', 'tv')),
  data jsonb not null default '{}',
  updated_at timestamptz not null,
  deleted boolean not null default false,
  rev bigint not null default nextval('public.sync_rev'),
  primary key (user_id, item_key)
);
create index library_items_rev on public.library_items (user_id, rev);

create table public.progress (
  user_id uuid not null references auth.users (id) on delete cascade,
  item_key text not null check (char_length(item_key) <= 1024),
  unit_key text not null check (char_length(unit_key) <= 1024),
  data jsonb not null default '{}',
  updated_at timestamptz not null,
  deleted boolean not null default false,
  rev bigint not null default nextval('public.sync_rev'),
  primary key (user_id, item_key, unit_key)
);
create index progress_rev on public.progress (user_id, rev);

create table public.categories (
  user_id uuid not null references auth.users (id) on delete cascade,
  category_key text not null check (char_length(category_key) <= 200),
  data jsonb not null default '{}',
  updated_at timestamptz not null,
  deleted boolean not null default false,
  rev bigint not null default nextval('public.sync_rev'),
  primary key (user_id, category_key)
);
create index categories_rev on public.categories (user_id, rev);

alter table public.library_items enable row level security;
alter table public.progress enable row level security;
alter table public.categories enable row level security;
-- Read-only through REST; writes only via sync_push.
create policy "read own library" on public.library_items for select using (user_id = auth.uid());
create policy "read own progress" on public.progress for select using (user_id = auth.uid());
create policy "read own categories" on public.categories for select using (user_id = auth.uid());

-- Push: { library: [...], progress: [...], categories: [...] }, each row with its keys, data, updated_at, deleted.
-- A row replaces the stored one only when it is newer; for progress on a tie, the further position wins.
-- Returns the number of rows that changed.
create or replace function public.sync_push(p_changes jsonb) returns integer
language plpgsql security definer set search_path = public as $$
declare
  uid uuid := auth.uid();
  n integer := 0;
  c integer;
begin
  if uid is null then raise exception 'not signed in'; end if;
  if jsonb_array_length(coalesce(p_changes -> 'library', '[]')) + jsonb_array_length(coalesce(p_changes -> 'progress', '[]'))
     + jsonb_array_length(coalesce(p_changes -> 'categories', '[]')) > 2000 then
    raise exception 'too many rows (max 2000 per push)';
  end if;
  perform pg_advisory_xact_lock(hashtextextended(uid::text, 0));

  insert into library_items as t (user_id, item_key, kind, data, updated_at, deleted)
  select uid, r ->> 'item_key', r ->> 'kind', coalesce(r -> 'data', '{}'), (r ->> 'updated_at')::timestamptz,
         coalesce((r ->> 'deleted')::boolean, false)
  from jsonb_array_elements(coalesce(p_changes -> 'library', '[]')) r
  on conflict (user_id, item_key) do update
    set kind = excluded.kind, data = excluded.data, updated_at = excluded.updated_at,
        deleted = excluded.deleted, rev = nextval('public.sync_rev')
    where excluded.updated_at > t.updated_at;
  get diagnostics c = row_count; n := n + c;

  insert into progress as t (user_id, item_key, unit_key, data, updated_at, deleted)
  select uid, r ->> 'item_key', r ->> 'unit_key', coalesce(r -> 'data', '{}'), (r ->> 'updated_at')::timestamptz,
         coalesce((r ->> 'deleted')::boolean, false)
  from jsonb_array_elements(coalesce(p_changes -> 'progress', '[]')) r
  on conflict (user_id, item_key, unit_key) do update
    set data = excluded.data, updated_at = excluded.updated_at, deleted = excluded.deleted,
        rev = nextval('public.sync_rev')
    where excluded.updated_at > t.updated_at
       or (excluded.updated_at = t.updated_at
           and coalesce((excluded.data ->> 'position_ms')::bigint, 0) > coalesce((t.data ->> 'position_ms')::bigint, 0));
  get diagnostics c = row_count; n := n + c;

  insert into categories as t (user_id, category_key, data, updated_at, deleted)
  select uid, r ->> 'category_key', coalesce(r -> 'data', '{}'), (r ->> 'updated_at')::timestamptz,
         coalesce((r ->> 'deleted')::boolean, false)
  from jsonb_array_elements(coalesce(p_changes -> 'categories', '[]')) r
  on conflict (user_id, category_key) do update
    set data = excluded.data, updated_at = excluded.updated_at, deleted = excluded.deleted,
        rev = nextval('public.sync_rev')
    where excluded.updated_at > t.updated_at;
  get diagnostics c = row_count; n := n + c;

  return n;
end $$;

-- Pull everything after `p_cursor` (0 on first sync), at most p_limit rows per table. Returns
-- { library, progress, categories, cursor, more, server_time }. Call again while `more` is true.
create or replace function public.sync_pull(p_cursor bigint, p_limit integer default 1000) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  uid uuid := auth.uid();
  lim integer := least(greatest(p_limit, 1), 2000);
  lib jsonb; prog jsonb; cats jsonb;
  top bigint;
  more boolean;
begin
  if uid is null then raise exception 'not signed in'; end if;
  select coalesce(jsonb_agg(to_jsonb(x) order by x.rev), '[]') into lib from (
    select item_key, kind, data, updated_at, deleted, rev from library_items
    where user_id = uid and rev > p_cursor order by rev limit lim) x;
  select coalesce(jsonb_agg(to_jsonb(x) order by x.rev), '[]') into prog from (
    select item_key, unit_key, data, updated_at, deleted, rev from progress
    where user_id = uid and rev > p_cursor order by rev limit lim) x;
  select coalesce(jsonb_agg(to_jsonb(x) order by x.rev), '[]') into cats from (
    select category_key, data, updated_at, deleted, rev from categories
    where user_id = uid and rev > p_cursor order by rev limit lim) x;
  -- The cursor may only move to the lowest "last rev" of a full page, so nothing is skipped.
  select least(
    coalesce((select max((e ->> 'rev')::bigint) from jsonb_array_elements(lib) e), 9223372036854775807),
    coalesce((select max((e ->> 'rev')::bigint) from jsonb_array_elements(prog) e), 9223372036854775807),
    coalesce((select max((e ->> 'rev')::bigint) from jsonb_array_elements(cats) e), 9223372036854775807)
  ) into top;
  more := jsonb_array_length(lib) = lim or jsonb_array_length(prog) = lim or jsonb_array_length(cats) = lim;
  if not more then
    top := greatest(p_cursor,
      coalesce((select max((e ->> 'rev')::bigint) from jsonb_array_elements(lib) e), 0),
      coalesce((select max((e ->> 'rev')::bigint) from jsonb_array_elements(prog) e), 0),
      coalesce((select max((e ->> 'rev')::bigint) from jsonb_array_elements(cats) e), 0));
  else
    -- Rows above `top` in the shorter lists come again next page; clients upsert, so repeats are harmless.
    lib := (select coalesce(jsonb_agg(e), '[]') from jsonb_array_elements(lib) e where (e ->> 'rev')::bigint <= top);
    prog := (select coalesce(jsonb_agg(e), '[]') from jsonb_array_elements(prog) e where (e ->> 'rev')::bigint <= top);
    cats := (select coalesce(jsonb_agg(e), '[]') from jsonb_array_elements(cats) e where (e ->> 'rev')::bigint <= top);
  end if;
  return jsonb_build_object('library', lib, 'progress', prog, 'categories', cats, 'cursor', top, 'more', more,
                            'server_time', now());
end $$;

revoke all on function public.sync_push(jsonb) from public, anon;
revoke all on function public.sync_pull(bigint, integer) from public, anon;
grant execute on function public.sync_push(jsonb) to authenticated;
grant execute on function public.sync_pull(bigint, integer) to authenticated;

-- ── QR device login (rows written only by the device-login edge function, service role) ───────
create table public.device_logins (
  code_hash text primary key,
  pair_code text not null,
  device_name text not null default '',
  platform text not null default '',
  status text not null default 'pending' check (status in ('pending', 'approved', 'consumed')),
  user_id uuid references auth.users (id) on delete cascade,
  token_hash text,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null default now() + interval '5 minutes'
);
alter table public.device_logins enable row level security;
-- No policies: only the service role reaches it.

-- ── Friends ─────────────────────────────────────────────────────────────────────────────────
create table public.friendships (
  requester uuid not null references auth.users (id) on delete cascade,
  addressee uuid not null references auth.users (id) on delete cascade,
  status text not null default 'pending' check (status in ('pending', 'accepted')),
  created_at timestamptz not null default now(),
  primary key (requester, addressee),
  check (requester <> addressee)
);

create or replace function public.are_friends(other uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from friendships
    where status = 'accepted'
      and ((requester = auth.uid() and addressee = other) or (addressee = auth.uid() and requester = other)));
$$;

alter table public.friendships enable row level security;
create policy "see own friendships" on public.friendships for select
  using (requester = auth.uid() or addressee = auth.uid());
create policy "remove own friendships" on public.friendships for delete
  using (requester = auth.uid() or addressee = auth.uid());
-- Requests and accepts go through the RPCs below (by friend code, without exposing other profiles).

-- Name and avatar of the people in my requests (pending ones aren't friends yet, so RLS hides their profile).
create or replace function public.friend_list() returns table (
  user_id uuid, display_name text, avatar_url text, status text, incoming boolean, created_at timestamptz)
language sql stable security definer set search_path = public as $$
  select case when f.requester = auth.uid() then f.addressee else f.requester end,
         p.display_name, p.avatar_url, f.status, f.addressee = auth.uid(), f.created_at
  from friendships f
  join profiles p on p.user_id = case when f.requester = auth.uid() then f.addressee else f.requester end
  where f.requester = auth.uid() or f.addressee = auth.uid()
  order by f.status, f.created_at desc;
$$;

create or replace function public.request_friend(p_code text) returns text
language plpgsql security definer set search_path = public as $$
declare
  other uuid;
begin
  if auth.uid() is null then raise exception 'not signed in'; end if;
  select user_id into other from profiles where friend_code = upper(trim(p_code));
  if other is null then return 'not_found'; end if;
  if other = auth.uid() then return 'self'; end if;
  -- They already asked me: accept.
  update friendships set status = 'accepted' where requester = other and addressee = auth.uid();
  if found then return 'accepted'; end if;
  insert into friendships (requester, addressee) values (auth.uid(), other) on conflict do nothing;
  return 'requested';
end $$;

create policy "friends' profiles" on public.profiles for select using (public.are_friends(user_id));

create or replace function public.accept_friend(p_user uuid) returns void
language sql security definer set search_path = public as $$
  update friendships set status = 'accepted' where requester = p_user and addressee = auth.uid();
$$;

-- ── Recommendations ─────────────────────────────────────────────────────────────────────────
create table public.recommendations (
  id uuid primary key default gen_random_uuid(),
  sender uuid not null default auth.uid() references auth.users (id) on delete cascade,
  recipient uuid not null references auth.users (id) on delete cascade,
  kind text not null check (kind in ('manga', 'anime', 'movie', 'tv')),
  -- { title, cover, item_key, external_ids: {anilist, mal, tmdb, imdb}, source_id, url }
  item jsonb not null,
  note text not null default '' check (char_length(note) <= 280),
  seen boolean not null default false,
  created_at timestamptz not null default now()
);
create index recommendations_recipient on public.recommendations (recipient, created_at desc);
alter table public.recommendations enable row level security;
create policy "see mine" on public.recommendations for select using (sender = auth.uid() or recipient = auth.uid());
create policy "send to friends" on public.recommendations for insert
  with check (sender = auth.uid() and public.are_friends(recipient));
create policy "recipient marks seen" on public.recommendations for update using (recipient = auth.uid())
  with check (recipient = auth.uid());
create policy "delete mine" on public.recommendations for delete using (sender = auth.uid() or recipient = auth.uid());

-- ── Activity feed (opt-in: profiles.share_activity) ─────────────────────────────────────────
create table public.activity (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
  kind text not null check (kind in ('added', 'finished', 'started', 'rated')),
  item jsonb not null,
  created_at timestamptz not null default now()
);
create index activity_user on public.activity (user_id, created_at desc);
alter table public.activity enable row level security;
create policy "post own" on public.activity for insert with check (
  user_id = auth.uid() and exists (select 1 from profiles where user_id = auth.uid() and share_activity));
create policy "see own and friends'" on public.activity for select using (
  user_id = auth.uid()
  or (public.are_friends(user_id) and exists (select 1 from profiles where profiles.user_id = activity.user_id and share_activity)));
create policy "delete own" on public.activity for delete using (user_id = auth.uid());

-- ── Admin ───────────────────────────────────────────────────────────────────────────────────
create table public.audit_log (
  id bigint generated always as identity primary key,
  actor text not null,
  action text not null,
  target uuid,
  detail jsonb not null default '{}',
  created_at timestamptz not null default now()
);
alter table public.audit_log enable row level security;
-- No policies: the admin app (service role) only.

-- Realtime: recommendations and friendships nudge the apps.
alter publication supabase_realtime add table public.recommendations, public.friendships;
