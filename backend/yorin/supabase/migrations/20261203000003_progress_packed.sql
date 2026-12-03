-- Progress packed per title: one row per (user, title, chunk of up to 64 chapters or episodes) instead of one row
-- per chapter or episode. Server only: sync_push and sync_pull keep their signatures, rules and output, so every app
-- version keeps working unchanged. Design and measurements: docs/ACCOUNTS_PLAN.md, "Storage".
--
-- Each entry keeps its own unit_key, updated_at (µs), deleted flag, data (verbatim) and rev, so last-writer-wins
-- still runs per chapter and the pull cursor still pages per entry:
--   entries  jsonb    [[unit_key, updated_at_us, deleted, data], ...]   ordered by rev
--   revs     bigint[] [rev, ...]                                        same order, ascending
--   rev      bigint   max(revs), indexed: finds the rows a pull has to look at
-- The revs array lets sync_pull find the page's last rev without unpacking any entries; only rows that hold an entry
-- of the page are unpacked. Both columns are stored MAIN: compressed inline, out of line only past ~8 kB (a 64-entry
-- chunk compresses to ~1–5 kB), so a sync rewrites one heap row and no TOAST chunks. item_key is MAIN too, or the
-- toaster would move it out of line before compressing entries.
--
-- The old table stays as public.progress_v1_backup until backend/yorin/supabase/after-verify/drop_progress_backup.sql
-- runs (after checking the counts, see backend/yorin/README.md). public.progress becomes a read-only view with the
-- old columns for the admin views, export-account and REST reads.

-- No push may write the old table while it is copied. A push already waiting on this lock fails after the commit
-- (`progress` is a view then) and the app retries on its next sync; nothing is lost.
-- The CLI runs a migration's statements without a transaction of its own; this one is all-or-nothing.
begin;

lock table public.progress in exclusive mode;

-- ── New table ───────────────────────────────────────────────────────────────────────────────
create table public.progress_packed (
  user_id uuid not null references auth.users (id) on delete cascade,
  item_key text not null check (char_length(item_key) <= 1024),
  chunk smallint not null check (chunk >= 0),
  rev bigint not null,
  revs bigint[] not null,
  entries jsonb not null,
  primary key (user_id, item_key, chunk)
);
alter table public.progress_packed alter column item_key set storage main, alter column revs set storage main,
  alter column entries set storage main;
-- Every change rewrites a whole chunk (and can't be HOT: rev is indexed), so vacuum early; the table is small.
alter table public.progress_packed set (autovacuum_vacuum_scale_factor = 0.05, autovacuum_vacuum_threshold = 100);
create index progress_packed_rev on public.progress_packed (user_id, rev);
alter table public.progress_packed enable row level security;
-- Read-only through REST (the `progress` view below); writes only via sync_push and cleanup.
create policy "read own progress" on public.progress_packed for select using (user_id = auth.uid());
revoke all on public.progress_packed from anon;
revoke insert, update, delete, truncate on public.progress_packed from authenticated;

-- ── Copy: every row becomes an entry with its rev unchanged (clients' cursors stay valid) ───
insert into public.progress_packed (user_id, item_key, chunk, rev, revs, entries)
select user_id, item_key, ((rn - 1) / 64)::smallint, max(rev), array_agg(rev order by rev),
       jsonb_agg(jsonb_build_array(unit_key, (extract(epoch from updated_at) * 1000000)::bigint, deleted, data) order by rev)
from (select p.*, row_number() over (partition by user_id, item_key order by rev) as rn from public.progress p) x
group by user_id, item_key, (rn - 1) / 64;

do $$
declare
  before bigint := (select count(*) from public.progress);
  after bigint := (select coalesce(sum(cardinality(revs)), 0) from public.progress_packed);
begin
  if before <> after then
    raise exception 'progress_packed: copied % entries, expected %', after, before;
  end if;
end $$;

-- ── The old table stays as a backup (no client access) ──────────────────────────────────────
alter table public.progress rename to progress_v1_backup;
alter index public.progress_key rename to progress_v1_backup_key;
alter index public.progress_rev rename to progress_v1_backup_rev;
revoke all on public.progress_v1_backup from anon, authenticated;

-- ── progress: the old rows, read-only (RLS of progress_packed applies to the caller) ────────
create view public.progress with (security_invoker = true) as
select p.user_id,
       p.item_key,
       e.v ->> 0 as unit_key,
       e.v -> 3 as data,
       timestamptz 'epoch' + (e.v ->> 1)::bigint * interval '1 microsecond' as updated_at,
       (e.v -> 2)::boolean as deleted,
       p.revs[e.o::int] as rev
from public.progress_packed p
cross join lateral jsonb_array_elements(p.entries) with ordinality as e(v, o);
revoke all on public.progress from anon, authenticated;
grant select on public.progress to authenticated, service_role;

-- ── Admin views: same text as 20261203000001_closed_beta.sql, re-pointed at the view ────────
-- (The rename above moved them to the backup table; they are views over `progress` again.)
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

-- ── sync_push ───────────────────────────────────────────────────────────────────────────────
-- Same as 20261203000002_storage.sql except the progress part. Per entry, the stored one is replaced only when the
-- incoming updated_at is newer, or equal with a larger position_ms (missing = 0); a new key is stored even as a
-- tombstone. Changed entries get new revs; only the chunks holding them are rewritten. New keys go to the title's
-- last chunk, or new chunks once it holds 64. The same key twice in one push (the old table refused the whole push)
-- counts once: the copy that would win if they came one after the other. The cap counts entries, tombstones too.
create or replace function public.sync_push(p_changes jsonb) returns integer
language plpgsql security definer set search_path = public as $$
declare
  uid uuid := auth.uid();
  n integer := 0;
  c integer;
  added integer;
  rows_in integer;
  max_library constant integer := 20000;
  max_progress constant integer := 100000;
  max_categories constant integer := 1000;
  chunk_size constant integer := 64;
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

  -- xmax = 0 marks a row this statement inserted (not updated).
  with w as (
    insert into library_items as t (user_id, item_key, kind, data, updated_at, deleted)
    select uid, r ->> 'item_key', r ->> 'kind', coalesce(r -> 'data', '{}'), (r ->> 'updated_at')::timestamptz,
           coalesce((r ->> 'deleted')::boolean, false)
    from jsonb_array_elements(coalesce(p_changes -> 'library', '[]')) r
    on conflict (user_id, item_key) do update
      set kind = excluded.kind, data = excluded.data, updated_at = excluded.updated_at,
          deleted = excluded.deleted, rev = nextval('public.sync_rev')
      where excluded.updated_at > t.updated_at
    returning (t.xmax = 0) as new_row)
  select count(*), count(*) filter (where new_row) into c, added from w;
  n := n + c;
  if added > 0 and (select count(*) from (select 1 from library_items where user_id = uid limit max_library + 1) x) > max_library then
    raise exception 'quota_exceeded: this account has reached the sync limit of % library titles', max_library
      using errcode = 'PT413', detail = 'quota_exceeded';
  end if;

  -- Progress. The old table's NOT NULL and length checks, with the same SQLSTATEs.
  if exists (select 1 from jsonb_array_elements(coalesce(p_changes -> 'progress', '[]')) r
             where r ->> 'item_key' is null or r ->> 'unit_key' is null or r ->> 'updated_at' is null) then
    raise exception 'progress rows need item_key, unit_key and updated_at' using errcode = '23502';
  end if;
  if exists (select 1 from jsonb_array_elements(coalesce(p_changes -> 'progress', '[]')) r
             where char_length(r ->> 'item_key') > 1024 or char_length(r ->> 'unit_key') > 1024) then
    raise exception 'progress keys are limited to 1024 characters' using errcode = '23514';
  end if;

  with inc as (
    -- One row per key: the copy that wins if the duplicates came one after the other.
    select distinct on (item_key, unit_key) *
    from (select r ->> 'item_key' as item_key, r ->> 'unit_key' as unit_key, coalesce(r -> 'data', '{}') as data,
                 (extract(epoch from (r ->> 'updated_at')::timestamptz) * 1000000)::bigint as us,
                 coalesce((r ->> 'deleted')::boolean, false) as del, o
          from jsonb_array_elements(coalesce(p_changes -> 'progress', '[]')) with ordinality x(r, o)) i
    order by item_key, unit_key, us desc, coalesce((data ->> 'position_ms')::numeric, 0) desc, o),
  cur as (
    -- The stored entries of the titles in this push.
    select p.item_key, p.chunk, e.v ->> 0 as unit_key, (e.v ->> 1)::bigint as us, (e.v -> 2)::boolean as del,
           e.v -> 3 as data, p.revs[e.o::int] as rev
    from progress_packed p
    cross join lateral jsonb_array_elements(p.entries) with ordinality e(v, o)
    where p.user_id = uid and p.item_key in (select item_key from inc)),
  tail as (
    -- Each title's last chunk and how full it is.
    select distinct on (item_key) item_key, chunk, cardinality(revs) as size
    from progress_packed
    where user_id = uid and item_key in (select item_key from inc)
    order by item_key, chunk desc),
  won as (
    select i.item_key, i.unit_key, i.us, i.del, i.data, i.o, c.chunk as old_chunk, c.unit_key is null as is_new
    from inc i
    left join cur c on c.item_key = i.item_key and c.unit_key = i.unit_key
    where c.unit_key is null
       or i.us > c.us
       or (i.us = c.us and coalesce((i.data ->> 'position_ms')::numeric, 0) > coalesce((c.data ->> 'position_ms')::numeric, 0))),
  slotted as (
    select w.item_key, w.unit_key, w.us, w.del, w.data, w.is_new, w.o,
           case when not w.is_new then w.old_chunk
                else (coalesce(t.chunk, 0)
                      + (coalesce(t.size, 0) + row_number() over (partition by w.item_key, w.is_new order by w.o) - 1)
                        / chunk_size)::smallint
           end as chunk
    from won w
    left join tail t on t.item_key = w.item_key),
  placed as (
    -- New revs in push order, as the old upsert gave them.
    select s.*, nextval('public.sync_rev') as rev from (select * from slotted order by o) s),
  merged as (
    -- The rewritten chunks: their untouched entries plus the winners.
    select c.item_key, c.chunk, c.unit_key, c.us, c.del, c.data, c.rev
    from cur c
    where exists (select 1 from placed p where p.item_key = c.item_key and p.chunk = c.chunk)
      and not exists (select 1 from placed p where p.item_key = c.item_key and p.unit_key = c.unit_key)
    union all
    select item_key, chunk, unit_key, us, del, data, rev from placed),
  written as (
    insert into progress_packed as t (user_id, item_key, chunk, rev, revs, entries)
    select uid, item_key, chunk, max(rev), array_agg(rev order by rev),
           jsonb_agg(jsonb_build_array(unit_key, us, del, data) order by rev)
    from merged
    group by item_key, chunk
    on conflict (user_id, item_key, chunk) do update
      set rev = excluded.rev, revs = excluded.revs, entries = excluded.entries
    returning 1)
  select count(*), count(*) filter (where is_new) into c, added from placed;
  n := n + c;
  if added > 0 and (select coalesce(sum(cardinality(revs)), 0) from progress_packed where user_id = uid) > max_progress then
    raise exception 'quota_exceeded: this account has reached the sync limit of % chapters and episodes', max_progress
      using errcode = 'PT413', detail = 'quota_exceeded';
  end if;

  with w as (
    insert into categories as t (user_id, category_key, data, updated_at, deleted)
    select uid, r ->> 'category_key', coalesce(r -> 'data', '{}'), (r ->> 'updated_at')::timestamptz,
           coalesce((r ->> 'deleted')::boolean, false)
    from jsonb_array_elements(coalesce(p_changes -> 'categories', '[]')) r
    on conflict (user_id, category_key) do update
      set data = excluded.data, updated_at = excluded.updated_at, deleted = excluded.deleted,
          rev = nextval('public.sync_rev')
      where excluded.updated_at > t.updated_at
    returning (t.xmax = 0) as new_row)
  select count(*), count(*) filter (where new_row) into c, added from w;
  n := n + c;
  if added > 0 and (select count(*) from (select 1 from categories where user_id = uid limit max_categories + 1) x) > max_categories then
    raise exception 'quota_exceeded: this account has reached the sync limit of % categories', max_categories
      using errcode = 'PT413', detail = 'quota_exceeded';
  end if;

  return n;
end $$;

-- ── sync_pull ───────────────────────────────────────────────────────────────────────────────
-- Same as 20261203000001_closed_beta.sql except how the progress page is read: still the first p_limit entries
-- with rev > p_cursor, ordered by rev, as the same row objects. The page's last rev comes from the revs arrays of
-- the rows whose max rev is past the cursor; then only rows holding an entry of the page are unpacked.
create or replace function public.sync_pull(p_cursor bigint, p_limit integer default 1000) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  uid uuid := auth.uid();
  lim integer := least(greatest(p_limit, 1), 2000);
  lib jsonb; prog jsonb; cats jsonb;
  ptop bigint;
  top bigint;
  more boolean;
begin
  if uid is null then raise exception 'not signed in'; end if;
  perform beta_require();
  select coalesce(jsonb_agg(to_jsonb(x) order by x.rev), '[]') into lib from (
    select item_key, kind, data, updated_at, deleted, rev from library_items
    where user_id = uid and rev > p_cursor order by rev limit lim) x;

  select max(x) into ptop from (
    select x from progress_packed p cross join lateral unnest(p.revs) x
    where p.user_id = uid and p.rev > p_cursor and x > p_cursor
    order by x limit lim) s;
  select coalesce(jsonb_agg(jsonb_build_object(
           'item_key', p.item_key,
           'unit_key', e.v ->> 0,
           'data', e.v -> 3,
           'updated_at', timestamptz 'epoch' + (e.v ->> 1)::bigint * interval '1 microsecond',
           'deleted', e.v -> 2,
           'rev', p.revs[e.o::int]) order by p.revs[e.o::int]), '[]') into prog
  from progress_packed p
  cross join lateral jsonb_array_elements(p.entries) with ordinality e(v, o)
  where p.user_id = uid and p.rev > p_cursor
    and exists (select 1 from unnest(p.revs) x where x > p_cursor and x <= ptop)
    and p.revs[e.o::int] > p_cursor and p.revs[e.o::int] <= ptop;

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

-- ── Daily cleanup: progress tombstones are entries now ──────────────────────────────────────
-- Same as 20261202000004_rate_limits.sql except progress. Expired tombstones (90 days) are taken out of their rows
-- under the owner's sync lock, so a push running at the same time can't write back a stale chunk; rows left empty
-- are deleted. Remaining entries keep their revs.
create or replace function public.cleanup() returns void
language plpgsql security definer set search_path = public as $$
declare
  cutoff bigint := (extract(epoch from now() - interval '90 days') * 1000000)::bigint;
  u uuid;
begin
  -- QR logins live 5 minutes; keep an hour for support.
  delete from device_logins where expires_at < now() - interval '1 hour';
  -- Tombstones are kept 90 days so an offline device can't bring deleted items back.
  delete from library_items where deleted and updated_at < now() - interval '90 days';
  for u in
    select distinct p.user_id from progress_packed p
    where exists (select 1 from jsonb_array_elements(p.entries) e where (e -> 2)::boolean and (e ->> 1)::bigint < cutoff)
  loop
    perform pg_advisory_xact_lock(hashtextextended(u::text, 0));
    delete from progress_packed p
    where p.user_id = u
      and not exists (select 1 from jsonb_array_elements(p.entries) e where not ((e -> 2)::boolean and (e ->> 1)::bigint < cutoff));
    update progress_packed p
    set (rev, revs, entries) = (
      select max(p.revs[e.o::int]), array_agg(p.revs[e.o::int] order by e.o), jsonb_agg(e.v order by e.o)
      from jsonb_array_elements(p.entries) with ordinality e(v, o)
      where not ((e.v -> 2)::boolean and (e.v ->> 1)::bigint < cutoff))
    where p.user_id = u
      and exists (select 1 from jsonb_array_elements(p.entries) e where (e -> 2)::boolean and (e ->> 1)::bigint < cutoff);
  end loop;
  delete from categories where deleted and updated_at < now() - interval '90 days';
  -- Seen recommendations after a year, the feed after 180 days.
  delete from recommendations where seen and created_at < now() - interval '365 days';
  delete from activity where created_at < now() - interval '180 days';
  -- Rate-limit windows (the longest is a day).
  delete from rate_limits where window_start < now() - interval '2 days';
end $$;
revoke all on function public.cleanup() from public, anon, authenticated;

analyze public.progress_packed;

commit;
