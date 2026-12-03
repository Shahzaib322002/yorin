-- Closed beta: anyone can sign in (Google/Discord) and gets a profile as before, but only approved accounts can
-- sync or use the social RPCs. Everyone else gets SQLSTATE PT403, which PostgREST answers as HTTP 403 with
-- { code: "PT403", message: "beta_waitlist: …", details: "beta_waitlist" } (or beta_blocked).
-- Approval: an invite code (redeem_invite), the admin app (beta_access rows), or the optional auto-approve cap in
-- beta_settings. Every account that exists when this runs is approved.

-- ── Settings (one row) ──────────────────────────────────────────────────────────────────────
create table public.beta_settings (
  id boolean primary key default true check (id),
  -- Off: the beta is over, every account that isn't blocked may sync.
  gate_on boolean not null default true,
  -- New sign-ups are approved automatically while fewer than this many accounts are approved. Null: off.
  auto_approve_cap integer check (auto_approve_cap >= 0),
  updated_at timestamptz not null default now()
);
insert into public.beta_settings default values;
alter table public.beta_settings enable row level security;
-- No policies: the admin app (service role) only.

-- ── Invite codes ────────────────────────────────────────────────────────────────────────────
create or replace function public.new_invite_code() returns text
language plpgsql volatile as $$
declare
  alphabet constant text := 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';
  c text;
begin
  loop
    c := '';
    for i in 1..8 loop
      c := c || substr(alphabet, 1 + floor(random() * length(alphabet))::int, 1);
    end loop;
    exit when not exists (select 1 from public.invite_codes ic where ic.code = c);
  end loop;
  return c;
end $$;

create table public.invite_codes (
  code text primary key check (code ~ '^[A-Z0-9]{6,32}$'),
  note text not null default '' check (char_length(note) <= 200),
  max_uses integer not null default 1 check (max_uses between 1 and 10000),
  uses integer not null default 0 check (uses >= 0),
  expires_at timestamptz,
  revoked_at timestamptz,
  created_by text not null default '',
  created_at timestamptz not null default now(),
  last_used_at timestamptz,
  -- redeem_invite checks this too; the constraint is the last line against over-use.
  check (uses <= max_uses)
);
alter table public.invite_codes alter column code set default public.new_invite_code();
alter table public.invite_codes enable row level security;
-- No policies: codes are only checked inside redeem_invite and managed by the admin app.

-- ── Who may sync ────────────────────────────────────────────────────────────────────────────
create table public.beta_access (
  user_id uuid primary key references auth.users (id) on delete cascade,
  status text not null default 'waitlist' check (status in ('waitlist', 'approved', 'blocked')),
  -- How the account got its status: migration, invite, admin, auto.
  via text check (via in ('migration', 'invite', 'admin', 'auto')),
  invite_code text references public.invite_codes (code) on delete set null,
  created_at timestamptz not null default now(),
  decided_at timestamptz
);
create index beta_access_status on public.beta_access (status, created_at);
alter table public.beta_access enable row level security;
create policy "own beta status" on public.beta_access for select using (user_id = auth.uid());
-- Writes: redeem_invite, the sign-up trigger and the admin app (service role).

-- Everyone already here (the owner and the first testers) is approved.
insert into public.beta_access (user_id, status, via, decided_at)
select id, 'approved', 'migration', now() from auth.users
on conflict (user_id) do nothing;

-- The caller's effective status: approved, waitlist or blocked (waitlist counts as approved once the gate is off).
create or replace function public.beta_status() returns text
language plpgsql stable security definer set search_path = public as $$
declare
  st text;
begin
  if auth.uid() is null then raise exception 'not signed in'; end if;
  select status into st from beta_access where user_id = auth.uid();
  st := coalesce(st, 'waitlist');
  if st = 'waitlist' and not coalesce((select gate_on from beta_settings), true) then
    return 'approved';
  end if;
  return st;
end $$;

-- Raises PT403 unless the caller is approved. Called first by every gated function.
create or replace function public.beta_require() returns void
language plpgsql stable security definer set search_path = public as $$
declare
  st text := public.beta_status();
begin
  if st = 'approved' then return; end if;
  if st = 'blocked' then
    raise exception 'beta_blocked: this account can''t use Yorin sync'
      using errcode = 'PT403', detail = 'beta_blocked';
  end if;
  raise exception 'beta_waitlist: this account is on the Yorin beta waitlist'
    using errcode = 'PT403', detail = 'beta_waitlist', hint = 'redeem_invite';
end $$;

revoke all on function public.beta_status() from public, anon;
grant execute on function public.beta_status() to authenticated;
revoke all on function public.beta_require() from public, anon, authenticated;
revoke all on function public.new_invite_code() from public, anon, authenticated;

-- Redeem an invite code for the caller. Returns approved (also when already approved), invalid, expired, used_up
-- or blocked. Codes are matched without case, spaces or dashes. Rate-limited so codes can't be guessed.
create or replace function public.redeem_invite(p_code text) returns text
language plpgsql security definer set search_path = public as $$
declare
  uid uuid := auth.uid();
  c text := upper(regexp_replace(coalesce(p_code, ''), '[^A-Za-z0-9]', '', 'g'));
  st text;
  inv invite_codes;
begin
  if uid is null then raise exception 'not signed in'; end if;
  select status into st from beta_access where user_id = uid for update;
  if st = 'approved' then return 'approved'; end if;
  if st = 'blocked' then return 'blocked'; end if;
  perform rate_limit_hit(uid::text, 'redeem_invite:hour', interval '1 hour', 10, 1, 'too many invite codes');
  perform rate_limit_hit(uid::text, 'redeem_invite:day', interval '1 day', 30, 1, 'too many invite codes');
  -- One statement, row-locked: two people redeeming the last use at once can't both get it.
  update invite_codes set uses = uses + 1, last_used_at = now()
  where code = c and revoked_at is null and (expires_at is null or expires_at > now()) and uses < max_uses
  returning * into inv;
  if not found then
    select * into inv from invite_codes where code = c;
    if not found or inv.revoked_at is not null then return 'invalid'; end if;
    if inv.expires_at is not null and inv.expires_at <= now() then return 'expired'; end if;
    return 'used_up';
  end if;
  insert into beta_access (user_id, status, via, invite_code, decided_at)
  values (uid, 'approved', 'invite', c, now())
  on conflict (user_id) do update
    set status = 'approved', via = 'invite', invite_code = excluded.invite_code, decided_at = now();
  return 'approved';
end $$;
revoke all on function public.redeem_invite(text) from public, anon;
grant execute on function public.redeem_invite(text) to authenticated;

-- ── New accounts: profile as before, plus a beta row (auto-approved while under the cap) ─────
create or replace function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  cap integer;
  st text := 'waitlist';
  how text := null;
begin
  insert into public.profiles (user_id, display_name, avatar_url, friend_code)
  values (
    new.id,
    left(coalesce(new.raw_user_meta_data ->> 'full_name', new.raw_user_meta_data ->> 'name',
                  new.raw_user_meta_data ->> 'user_name', split_part(new.email, '@', 1), ''), 40),
    new.raw_user_meta_data ->> 'avatar_url',
    public.new_friend_code()
  );
  -- The row lock makes concurrent sign-ups take turns, so the cap isn't overshot.
  select auto_approve_cap into cap from public.beta_settings where id for update;
  if cap is not null and (select count(*) from public.beta_access where status = 'approved') < cap then
    st := 'approved';
    how := 'auto';
  end if;
  insert into public.beta_access (user_id, status, via, decided_at)
  values (new.id, st, how, case when st = 'approved' then now() end)
  on conflict (user_id) do nothing;
  return new;
end $$;

-- ── sync_pull and sync_push: approved accounts only ─────────────────────────────────────────
-- Same bodies as before plus beta_require() (sync_push: 20261202000004_rate_limits.sql). The gate comes before the
-- rate limits, so a waitlisted device doesn't use them up.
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
  perform beta_require();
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

create or replace function public.sync_push(p_changes jsonb) returns integer
language plpgsql security definer set search_path = public as $$
declare
  uid uuid := auth.uid();
  n integer := 0;
  c integer;
  rows_in integer;
begin
  if uid is null then raise exception 'not signed in'; end if;
  perform beta_require();
  rows_in := jsonb_array_length(coalesce(p_changes -> 'library', '[]')) + jsonb_array_length(coalesce(p_changes -> 'progress', '[]'))
     + jsonb_array_length(coalesce(p_changes -> 'categories', '[]'));
  if rows_in > 2000 then
    raise exception 'too many rows (max 2000 per push)';
  end if;
  perform rate_limit_hit(uid::text, 'sync_push:minute', interval '1 minute', 60, 1, 'too many syncs');
  perform rate_limit_hit(uid::text, 'sync_push:hour', interval '1 hour', 1200, 1, 'too many syncs');
  perform rate_limit_hit(uid::text, 'sync_push_rows:hour', interval '1 hour', 300000, greatest(rows_in, 1), 'too much synced data');
  perform rate_limit_hit(uid::text, 'sync_push_rows:day', interval '1 day', 1000000, greatest(rows_in, 1), 'too much synced data');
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

-- ── Social: approved accounts only ──────────────────────────────────────────────────────────
create or replace function public.friend_list() returns table (
  user_id uuid, display_name text, avatar_url text, status text, incoming boolean, created_at timestamptz)
language plpgsql stable security definer set search_path = public as $$
begin
  perform beta_require();
  return query
  select case when f.requester = auth.uid() then f.addressee else f.requester end,
         p.display_name, p.avatar_url, f.status, f.addressee = auth.uid(), f.created_at
  from friendships f
  join profiles p on p.user_id = case when f.requester = auth.uid() then f.addressee else f.requester end
  where f.requester = auth.uid() or f.addressee = auth.uid()
  order by f.status, f.created_at desc;
end $$;

create or replace function public.request_friend(p_code text) returns text
language plpgsql security definer set search_path = public as $$
declare
  other uuid;
begin
  if auth.uid() is null then raise exception 'not signed in'; end if;
  perform beta_require();
  perform rate_limit_hit(auth.uid()::text, 'request_friend:hour', interval '1 hour', 30, 1, 'too many friend requests');
  perform rate_limit_hit(auth.uid()::text, 'request_friend:day', interval '1 day', 100, 1, 'too many friend requests');
  select user_id into other from profiles where friend_code = upper(trim(p_code));
  if other is null then return 'not_found'; end if;
  if other = auth.uid() then return 'self'; end if;
  -- They already asked me: accept.
  update friendships set status = 'accepted' where requester = other and addressee = auth.uid();
  if found then return 'accepted'; end if;
  insert into friendships (requester, addressee) values (auth.uid(), other) on conflict do nothing;
  return 'requested';
end $$;

create or replace function public.accept_friend(p_user uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform beta_require();
  update friendships set status = 'accepted' where requester = p_user and addressee = auth.uid();
end $$;

-- Recommendations and feed posts are plain inserts through PostgREST: their triggers check the gate.
create or replace function public.recommendations_rate_limit() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  perform beta_require();
  perform rate_limit_hit(new.sender::text, 'recommend:hour', interval '1 hour', 60, 1, 'too many recommendations');
  perform rate_limit_hit(new.sender::text, 'recommend:day', interval '1 day', 300, 1, 'too many recommendations');
  return new;
end $$;

create or replace function public.activity_beta_gate() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  perform beta_require();
  return new;
end $$;
revoke all on function public.activity_beta_gate() from public, anon, authenticated;
create trigger activity_beta_gate before insert on public.activity
  for each row execute function public.activity_beta_gate();

-- ── Admin views: the beta status per user, the waitlist in the totals ───────────────────────
-- Columns can only be appended to a view, so the new ones come last.
create or replace view public.admin_users as
select u.id,
       u.email,
       u.created_at,
       u.last_sign_in_at,
       u.banned_until,
       coalesce(u.raw_app_meta_data ->> 'provider', '') as provider,
       p.display_name,
       p.friend_code,
       (select count(*) from devices d where d.user_id = u.id) as devices,
       (select max(d.last_seen) from devices d where d.user_id = u.id) as last_seen,
       (select count(*) from library_items l where l.user_id = u.id and not l.deleted) as library_items,
       (select count(*) from progress g where g.user_id = u.id and not g.deleted) as progress_rows,
       (select count(*) from friendships f where (f.requester = u.id or f.addressee = u.id) and f.status = 'accepted') as friends,
       coalesce(b.status, 'waitlist') as beta_status,
       b.via as beta_via,
       b.invite_code as beta_invite_code,
       b.decided_at as beta_decided_at
from auth.users u
left join profiles p on p.user_id = u.id
left join beta_access b on b.user_id = u.id;

create or replace view public.admin_totals as
select (select count(*) from auth.users) as users,
       (select count(*) from auth.users where created_at > now() - interval '7 days') as new_7d,
       (select count(distinct user_id) from devices where last_seen > now() - interval '1 day') as active_1d,
       (select count(distinct user_id) from devices where last_seen > now() - interval '30 days') as active_30d,
       (select count(*) from devices) as devices,
       (select count(*) from library_items where not deleted) as library_items,
       (select count(*) from progress where not deleted) as progress_rows,
       (select count(*) from friendships where status = 'accepted') as friendships,
       (select count(*) from recommendations) as recommendations,
       (select count(*) from auth.users u where not exists (
          select 1 from beta_access b where b.user_id = u.id and b.status <> 'waitlist')) as waitlist;

alter view public.admin_users set (security_invoker = false);
alter view public.admin_totals set (security_invoker = false);
revoke all on public.admin_users from public, anon, authenticated;
revoke all on public.admin_totals from public, anon, authenticated;
grant select on public.admin_users to service_role;
grant select on public.admin_totals to service_role;

-- The admin app's tables (service role; RLS keeps clients out).
revoke all on public.beta_settings, public.invite_codes from anon, authenticated;
revoke insert, update, delete on public.beta_access from anon, authenticated;
grant all on public.beta_settings, public.invite_codes, public.beta_access to service_role;
