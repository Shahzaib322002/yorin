-- Storage: the progress table was 47 MB for 56k rows (2 users) on the free plan's 500 MB. Server-only changes,
-- no client change (measurements and the next step, packing progress per title: docs/ACCOUNTS_PLAN.md, "Storage").
--
-- 1. The progress unique key indexed the full text keys (user_id, item_key, unit_key): ~130 bytes of key per entry,
--    15 MB for 56k rows. It becomes a unique index on (user_id, md5 of the two keys as a uuid): 32 bytes per entry.
--    Same uniqueness (a 128-bit hash; sync_push also checks the real keys before it overwrites a row).
-- 2. The heap and the rev index were half empty from the first syncs (every row rewritten about twice, no update
--    can be HOT because rev is indexed): CLUSTER rewrites them compactly, in pull order.
-- 3. A per-account cap in sync_push (SQLSTATE PT413, HTTP 413, message "quota_exceeded: …") as a safety net.

-- ── 1. Hashed unique key for progress ───────────────────────────────────────────────────────
-- The item key's length goes first so ("ab", "c") and ("a", "bc") can't hash alike.
alter table public.progress drop constraint progress_pkey;
create unique index progress_key on public.progress
  (user_id, (md5(octet_length(item_key)::text || ':' || item_key || unit_key)::uuid));

-- ── 2. Rewrite the bloated tables (seconds at this size; takes an exclusive lock meanwhile) ──
cluster public.progress using progress_rev;
cluster public.library_items using library_items_rev;
analyze public.progress;
analyze public.library_items;

-- ── 3. sync_push: the hashed conflict target and a per-account cap ──────────────────────────
-- Same as 20261203000001_closed_beta.sql except the progress upsert and the caps after each table. The caps count
-- only when a push added rows, and refuse the whole push (it rolls back), so an account at the cap can still
-- update what it has.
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

  with w as (
    insert into progress as t (user_id, item_key, unit_key, data, updated_at, deleted)
    select uid, r ->> 'item_key', r ->> 'unit_key', coalesce(r -> 'data', '{}'), (r ->> 'updated_at')::timestamptz,
           coalesce((r ->> 'deleted')::boolean, false)
    from jsonb_array_elements(coalesce(p_changes -> 'progress', '[]')) r
    on conflict (user_id, (md5(octet_length(item_key)::text || ':' || item_key || unit_key)::uuid)) do update
      set data = excluded.data, updated_at = excluded.updated_at, deleted = excluded.deleted,
          rev = nextval('public.sync_rev')
      where t.item_key = excluded.item_key and t.unit_key = excluded.unit_key
        and (excluded.updated_at > t.updated_at
             or (excluded.updated_at = t.updated_at
                 and coalesce((excluded.data ->> 'position_ms')::bigint, 0) > coalesce((t.data ->> 'position_ms')::bigint, 0)))
    returning (t.xmax = 0) as new_row)
  select count(*), count(*) filter (where new_row) into c, added from w;
  n := n + c;
  if added > 0 and (select count(*) from (select 1 from progress where user_id = uid limit max_progress + 1) x) > max_progress then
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
