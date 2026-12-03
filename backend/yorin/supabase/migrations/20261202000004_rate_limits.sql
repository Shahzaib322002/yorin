-- Abuse limits for the Yorin accounts backend: fixed-window counters per user (or per IP for the device-login
-- edge function). A call over a limit fails with SQLSTATE PT429, which PostgREST answers as HTTP 429 with
-- { code: "PT429", message: "rate_limited: …" }. The limits are generous for normal use: a first sync of ~36k
-- progress rows is 18 pushes of 2000 rows.

create table public.rate_limits (
  subject text not null,            -- user id, or 'ip:<address>'
  bucket text not null,             -- e.g. 'sync_push:minute'
  window_start timestamptz not null,
  hits integer not null default 0,
  primary key (subject, bucket, window_start)
);
alter table public.rate_limits enable row level security;
-- No policies: only the functions below (security definer) and the service role touch it.

-- Counts `p_cost` against `p_subject`'s `p_bucket` in the current `p_window` and raises PT429 once the total passes
-- `p_max`. The raise rolls the count back, so refused calls don't extend the wait.
create or replace function public.rate_limit_hit(
  p_subject text, p_bucket text, p_window interval, p_max integer, p_cost integer default 1, p_what text default null
) returns void
language plpgsql security definer set search_path = public as $$
declare
  secs double precision := extract(epoch from p_window)::double precision;
  w timestamptz := to_timestamp(floor(extract(epoch from now())::double precision / secs) * secs);
  n integer;
begin
  insert into rate_limits as r (subject, bucket, window_start, hits) values (p_subject, p_bucket, w, p_cost)
  on conflict (subject, bucket, window_start) do update set hits = r.hits + p_cost
  returning hits into n;
  if n > p_max then
    raise exception 'rate_limited: %, try again in %', coalesce(p_what, 'too many requests'),
      case when secs <= 60 then 'a minute' when secs <= 3600 then 'an hour' else 'a day' end
      using errcode = 'PT429', hint = 'retry_after=' || ceil(extract(epoch from (w + p_window - now())))::bigint::text;
  end if;
end $$;
revoke all on function public.rate_limit_hit(text, text, interval, integer, integer, text) from public, anon, authenticated;
grant execute on function public.rate_limit_hit(text, text, interval, integer, integer, text) to service_role;

-- ── sync_push: frequency and rows (the 2000-rows-per-call cap stays in sync_push) ────────────
-- Same body as 20261202000001_accounts.sql plus the limits at the top.
create or replace function public.sync_push(p_changes jsonb) returns integer
language plpgsql security definer set search_path = public as $$
declare
  uid uuid := auth.uid();
  n integer := 0;
  c integer;
  rows_in integer;
begin
  if uid is null then raise exception 'not signed in'; end if;
  rows_in := jsonb_array_length(coalesce(p_changes -> 'library', '[]')) + jsonb_array_length(coalesce(p_changes -> 'progress', '[]'))
     + jsonb_array_length(coalesce(p_changes -> 'categories', '[]'));
  if rows_in > 2000 then
    raise exception 'too many rows (max 2000 per push)';
  end if;
  -- Calls: a busy device syncs every 10 s; a first sync pages in 2000-row pushes back to back.
  perform rate_limit_hit(uid::text, 'sync_push:minute', interval '1 minute', 60, 1, 'too many syncs');
  perform rate_limit_hit(uid::text, 'sync_push:hour', interval '1 hour', 1200, 1, 'too many syncs');
  -- Rows: room for several devices' first syncs of a 36k-row history in the same hour.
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

-- ── request_friend: also keeps friend codes from being guessed ──────────────────────────────
create or replace function public.request_friend(p_code text) returns text
language plpgsql security definer set search_path = public as $$
declare
  other uuid;
begin
  if auth.uid() is null then raise exception 'not signed in'; end if;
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

-- ── Recommendations (inserted straight through PostgREST, so a trigger counts them) ─────────
create or replace function public.recommendations_rate_limit() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  perform rate_limit_hit(new.sender::text, 'recommend:hour', interval '1 hour', 60, 1, 'too many recommendations');
  perform rate_limit_hit(new.sender::text, 'recommend:day', interval '1 day', 300, 1, 'too many recommendations');
  return new;
end $$;
revoke all on function public.recommendations_rate_limit() from public, anon, authenticated;

create trigger recommendations_rate_limit before insert on public.recommendations
  for each row execute function public.recommendations_rate_limit();

-- ── Housekeeping: windows older than two days go in the daily cleanup ───────────────────────
create or replace function public.cleanup() returns void
language sql security definer set search_path = public as $$
  -- QR logins live 5 minutes; keep an hour for support.
  delete from device_logins where expires_at < now() - interval '1 hour';
  -- Tombstones are kept 90 days so an offline device can't bring deleted items back.
  delete from library_items where deleted and updated_at < now() - interval '90 days';
  delete from progress where deleted and updated_at < now() - interval '90 days';
  delete from categories where deleted and updated_at < now() - interval '90 days';
  -- Seen recommendations after a year, the feed after 180 days.
  delete from recommendations where seen and created_at < now() - interval '365 days';
  delete from activity where created_at < now() - interval '180 days';
  -- Rate-limit windows (the longest is a day).
  delete from rate_limits where window_start < now() - interval '2 days';
$$;
revoke all on function public.cleanup() from public, anon, authenticated;
