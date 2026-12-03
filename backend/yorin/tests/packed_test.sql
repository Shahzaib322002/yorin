-- Checks specific to progress_packed (20261203000003). Each block raises on failure and prints "ok: …".
-- Needs approved users a, b (with data) and a waitlisted user d; creates e1 and ca. See backend/yorin/tests/README.md.
\set QUIET on
\set ON_ERROR_STOP on
\pset tuples_only on
\pset format unaligned

create function pg_temp.as_user(u text) returns void language sql as $$
  select set_config('request.jwt.claim.sub', u, false); delete from public.rate_limits; $$;
create function pg_temp.row(ik text, uk text, ts text, d jsonb default '{}', del boolean default false) returns jsonb
language sql as $$ select jsonb_build_object('item_key', ik, 'unit_key', uk, 'updated_at', ts, 'data', d, 'deleted', del) $$;
-- Walks sync_pull from p_cursor with page size p_lim; returns every progress row (rev included) in order.
create function pg_temp.walk(p_cursor bigint, p_lim int) returns setof jsonb language plpgsql as $$
declare c bigint := p_cursor; r jsonb; last bigint := p_cursor;
begin
  loop
    r := public.sync_pull(c, p_lim);
    if (r ->> 'cursor')::bigint < c then raise exception 'cursor went back'; end if;
    return query select e from jsonb_array_elements(r -> 'progress') e;
    c := (r ->> 'cursor')::bigint;
    exit when not (r ->> 'more')::boolean;
  end loop;
end $$;

-- ── 1. Storage invariants (after whatever ran before) ───────────────────────────────────────
do $$
begin
  if exists (select 1 from progress_packed where cardinality(revs) <> jsonb_array_length(entries)
             or cardinality(revs) = 0 or cardinality(revs) > 64 or rev <> revs[cardinality(revs)]) then
    raise exception 'chunk shape broken';
  end if;
  if exists (select 1 from progress_packed p, generate_series(2, cardinality(p.revs)) i where p.revs[i] <= p.revs[i - 1]) then
    raise exception 'revs not ascending';
  end if;
  if exists (select 1 from progress group by user_id, item_key, unit_key having count(*) > 1) then
    raise exception 'a key is stored twice';
  end if;
  if exists (select 1 from progress group by user_id, rev having count(*) > 1) then
    raise exception 'a rev is used twice';
  end if;
  if exists (select 1 from progress_packed where pg_column_toast_chunk_id(entries) is not null
             or pg_column_toast_chunk_id(revs) is not null or pg_column_toast_chunk_id(item_key) is not null) then
    raise exception 'a value went out of line (TOAST)';
  end if;
  raise notice 'ok: invariants (% rows, % entries, max %/chunk, no TOAST)', (select count(*) from progress_packed),
    (select sum(cardinality(revs)) from progress_packed), (select max(cardinality(revs)) from progress_packed);
end $$;

-- ── 2. Paging across chunk boundaries and after updates ─────────────────────────────────────
-- Tests 2–4 use a fresh account, so the walks below stay short.
insert into auth.users (id, email) values ('00000000-0000-0000-0000-0000000000e1', 'e1@test');
update beta_access set status = 'approved' where user_id = '00000000-0000-0000-0000-0000000000e1';
select pg_temp.as_user('00000000-0000-0000-0000-0000000000e1');
do $$
declare
  c0 bigint; mid bigint; got jsonb[]; want jsonb[]; keys text[]; lims int[] := array[1, 5, 63, 64, 65, 200, 2000];
  l int; n int;
begin
  -- 300 chapters of one title in pushes of 50: 5 chunks (64 + 64 + 64 + 64 + 44)
  c0 := (select last_value from sync_rev);
  for b in 0..5 loop
    perform sync_push(jsonb_build_object('progress', (select jsonb_agg(pg_temp.row('manga:5:/paging', 'ch:/p/' || i,
      '2026-12-01T10:00:00.000Z', jsonb_build_object('read', true, 'n', i)) order by i) from generate_series(b * 50 + 1, b * 50 + 50) i)));
    perform pg_temp.as_user('00000000-0000-0000-0000-0000000000e1');
  end loop;
  if (select array_agg(cardinality(revs) order by chunk) from progress_packed
      where user_id = auth.uid() and item_key = 'manga:5:/paging') <> array[64, 64, 64, 64, 44] then
    raise exception 'chunks not filled in order: %', (select array_agg(cardinality(revs) order by chunk) from progress_packed
      where user_id = auth.uid() and item_key = 'manga:5:/paging');
  end if;
  mid := (select last_value from sync_rev);
  -- updates scattered over chunks 0, 2 and 4, interleaved with a newer key and a tombstone
  perform sync_push(jsonb_build_object('progress', jsonb_build_array(
    pg_temp.row('manga:5:/paging', 'ch:/p/3', '2026-12-02T10:00:00.000Z', '{"read": false}'),
    pg_temp.row('manga:5:/paging', 'ch:/p/150', '2026-12-02T10:00:00.000Z', '{"read": false}'),
    pg_temp.row('manga:5:/paging', 'ch:/p/290', '2026-12-02T10:00:00.000Z', '{}', true),
    pg_temp.row('manga:5:/paging', 'ch:/p/301', '2026-12-02T10:00:00.000Z', '{"read": true}'),
    pg_temp.row('manga:5:/paging', 'ch:/p/64', '2026-11-01T10:00:00.000Z', '{"read": false}'))));  -- older: loses
  -- every cursor in the range, every page size: the walk returns exactly the rows with rev > cursor, in rev order
  for l in select unnest(lims) loop
    foreach c0 in array array[0, (select min(rev) from progress where user_id = auth.uid()) + 70, mid - 10, mid, mid + 2] loop
      select array_agg(e order by o) into got from pg_temp.walk(c0, l) with ordinality w(e, o);
      select array_agg(jsonb_build_object('item_key', item_key, 'unit_key', unit_key, 'data', data, 'updated_at', updated_at,
                                          'deleted', deleted, 'rev', rev) order by rev) into want
      from progress where user_id = auth.uid() and rev > c0;
      if got is distinct from want then
        raise exception 'paging differs: limit %, cursor %: % rows, expected %', l, c0, cardinality(got), cardinality(want);
      end if;
    end loop;
  end loop;
  -- after the update push: exactly the 4 winners, in push order
  select array_agg(e ->> 'unit_key' order by o) into keys from pg_temp.walk(mid, 1000) with ordinality w(e, o);
  if keys <> array['ch:/p/3', 'ch:/p/150', 'ch:/p/290', 'ch:/p/301'] then raise exception 'update pull: %', keys; end if;
  if (select array_agg(cardinality(revs) order by chunk) from progress_packed
      where user_id = auth.uid() and item_key = 'manga:5:/paging') <> array[64, 64, 64, 64, 45] then
    raise exception 'new key not appended to the last chunk';
  end if;
  raise notice 'ok: paging over 5 chunks, page sizes %, after scattered updates', lims;
end $$;

-- ── 3. Duplicates in one push (the old table refused the whole push with 21000) ─────────────
do $$
declare n int;
begin
  n := sync_push(jsonb_build_object('progress', jsonb_build_array(
    pg_temp.row('media:5:/dup', 'ep:1:1', '2026-12-01T10:00:00.000Z', '{"position_ms": 10}'),
    pg_temp.row('media:5:/dup', 'ep:1:1', '2026-12-01T10:00:00.000Z', '{"position_ms": 30}'),
    pg_temp.row('media:5:/dup', 'ep:1:1', '2026-12-01T09:00:00.000Z', '{"position_ms": 99}'),
    pg_temp.row('media:5:/dup', 'ep:1:1', '2026-12-01T10:00:00.000Z', '{"position_ms": 30, "first": false}'))));
  if n <> 1 or (select data from progress where user_id = auth.uid() and item_key = 'media:5:/dup') <> '{"position_ms": 30}' then
    raise exception 'duplicate push: n %, kept %', n, (select data from progress where user_id = auth.uid() and item_key = 'media:5:/dup');
  end if;
  raise notice 'ok: duplicate keys in one push count once (the first of the winning copies)';
end $$;

-- ── 4. Tombstones and cleanup() ─────────────────────────────────────────────────────────────
do $$
declare before_revs bigint[]; n int;
begin
  perform pg_temp.as_user('00000000-0000-0000-0000-0000000000e1');
  -- a newer tombstone replaces, an older one is ignored, a tombstone for an unknown key is stored
  perform sync_push(jsonb_build_object('progress', jsonb_build_array(
    pg_temp.row('manga:5:/tomb', 'ch:/t/1', '2026-12-01T10:00:00.000Z', '{"read": true}'),
    pg_temp.row('manga:5:/tomb', 'ch:/t/2', '2026-12-01T10:00:00.000Z', '{"read": true}'))));
  n := sync_push(jsonb_build_object('progress', jsonb_build_array(
    pg_temp.row('manga:5:/tomb', 'ch:/t/1', '2026-12-01T11:00:00.000Z', '{}', true),
    pg_temp.row('manga:5:/tomb', 'ch:/t/2', '2026-12-01T09:00:00.000Z', '{}', true),
    pg_temp.row('manga:5:/tomb', 'ch:/t/3', '2026-12-01T09:00:00.000Z', '{}', true))));
  if n <> 2 or (select array_agg(unit_key || '=' || deleted order by unit_key) from progress
                where user_id = auth.uid() and item_key = 'manga:5:/tomb') <> array['ch:/t/1=true', 'ch:/t/2=false', 'ch:/t/3=true'] then
    raise exception 'tombstones: n %, %', n, (select array_agg(unit_key || '=' || deleted order by unit_key) from progress
                where user_id = auth.uid() and item_key = 'manga:5:/tomb');
  end if;
  -- an old tombstone (91 days) next to live entries, and a chunk of only old tombstones
  perform sync_push(jsonb_build_object('progress', jsonb_build_array(
    pg_temp.row('manga:5:/tomb', 'ch:/t/4', to_char(now() - interval '91 days', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'), '{}', true),
    pg_temp.row('manga:5:/gone', 'ch:/g/1', to_char(now() - interval '91 days', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'), '{}', true),
    pg_temp.row('manga:5:/gone', 'ch:/g/2', to_char(now() - interval '100 days', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'), '{}', true))));
  select array_agg(rev order by rev) into before_revs from progress where user_id = auth.uid() and item_key = 'manga:5:/tomb' and unit_key <> 'ch:/t/4';
  perform cleanup();
  if exists (select 1 from progress where user_id = auth.uid() and unit_key in ('ch:/t/4', 'ch:/g/1', 'ch:/g/2') and item_key like 'manga:5:/%')
     or exists (select 1 from progress_packed where user_id = auth.uid() and item_key = 'manga:5:/gone')
     or (select array_agg(rev order by rev) from progress where user_id = auth.uid() and item_key = 'manga:5:/tomb') <> before_revs
     or (select rev from progress_packed where user_id = auth.uid() and item_key = 'manga:5:/tomb') <> before_revs[3] then
    raise exception 'cleanup';
  end if;
  raise notice 'ok: tombstones (newer wins, older ignored, unknown key stored), cleanup() drops 90-day tombstones and empty rows';
end $$;

-- ── 5. Cap: 100,000 entries, tombstones included; updates still go through ──────────────────
do $$
declare st text;
begin
  insert into auth.users (id, email) values ('00000000-0000-0000-0000-0000000000ca', 'cap@test');
  update beta_access set status = 'approved' where user_id = '00000000-0000-0000-0000-0000000000ca';
  perform pg_temp.as_user('00000000-0000-0000-0000-0000000000ca');
  -- 99,990 entries straight into the table (1,563 chunks)
  insert into progress_packed (user_id, item_key, chunk, rev, revs, entries)
  select auth.uid(), 'manga:6:/cap/' || (g / 64), 0, max(r), array_agg(r order by r),
         jsonb_agg(jsonb_build_array('ch:' || g, 1764000000000000, g % 10 = 0, '{}'::jsonb) order by r)
  from (select g, nextval('sync_rev') r from generate_series(0, 99989) g) x group by g / 64;
  perform sync_push(jsonb_build_object('progress', (select jsonb_agg(pg_temp.row('manga:6:/cap/new', 'ch:n' || i, '2026-12-01T10:00:00Z')) from generate_series(1, 10) i)));
  perform pg_temp.as_user('00000000-0000-0000-0000-0000000000ca');
  begin
    perform sync_push(jsonb_build_object('progress', jsonb_build_array(pg_temp.row('manga:6:/cap/new', 'ch:over', '2026-12-01T10:00:00Z'))));
    raise exception 'cap not enforced';
  exception when sqlstate 'PT413' then
    get stacked diagnostics st = pg_exception_detail;
  end;
  perform pg_temp.as_user('00000000-0000-0000-0000-0000000000ca');
  if sync_push(jsonb_build_object('progress', jsonb_build_array(pg_temp.row('manga:6:/cap/new', 'ch:n1', '2026-12-02T10:00:00Z')))) <> 1
     or st <> 'quota_exceeded' or (select sum(cardinality(revs)) from progress_packed where user_id = auth.uid()) <> 100000 then
    raise exception 'cap: %', st;
  end if;
  raise notice 'ok: cap (100,000 entries accepted, one more refused with PT413 quota_exceeded, updates at the cap work)';
end $$;

-- ── 6. Beta gate and rate limit come first, as before ───────────────────────────────────────
do $$
declare st text; d text;
begin
  perform pg_temp.as_user('00000000-0000-0000-0000-00000000000d');
  begin perform sync_pull(0, 10); raise exception 'pull not gated';
  exception when sqlstate 'PT403' then get stacked diagnostics d = pg_exception_detail; end;
  if d <> 'beta_waitlist' then raise exception 'gate detail %', d; end if;
  begin perform sync_push(jsonb_build_object('progress', jsonb_build_array(pg_temp.row('manga:1:/x', 'ch:/x', '2026-12-01T10:00:00Z'))));
    raise exception 'push not gated';
  exception when sqlstate 'PT403' then null; end;
  update beta_access set status = 'blocked' where user_id = auth.uid();
  begin perform sync_pull(0, 10); raise exception 'blocked pull not gated';
  exception when sqlstate 'PT403' then get stacked diagnostics d = pg_exception_detail; end;
  if d <> 'beta_blocked' or exists (select 1 from progress_packed where user_id = auth.uid()) then raise exception 'gate %', d; end if;
  update beta_access set status = 'waitlist' where user_id = auth.uid();
  perform pg_temp.as_user('00000000-0000-0000-0000-00000000000b');
  for i in 1..60 loop perform sync_push('{"progress": []}'); end loop;
  begin perform sync_push('{"progress": []}'); raise exception 'rate limit missing';
  exception when sqlstate 'PT429' then null; end;
  delete from rate_limits;
  raise notice 'ok: beta gate (waitlist, blocked) on pull and push, rate limit (61st push in a minute is PT429)';
end $$;

-- ── 7. Access: the view, RLS, the backup, admin views, cascade ──────────────────────────────
select pg_temp.as_user('00000000-0000-0000-0000-00000000000b');
set role authenticated;
do $$
begin
  if exists (select 1 from progress where user_id <> auth.uid()) or not exists (select 1 from progress)
     or exists (select 1 from progress_packed where user_id <> auth.uid()) then
    raise exception 'RLS through the progress view';
  end if;
  begin perform 1 from progress_v1_backup limit 1; raise exception 'backup readable';
  exception when insufficient_privilege then null; end;
  begin insert into progress_packed values (auth.uid(), 'x', 0, 1, '{1}', '[]'); raise exception 'packed writable';
  exception when insufficient_privilege then null; end;
  raise notice 'ok: clients read only their own rows through progress; backup and writes closed';
end $$;
reset role;
set role anon;
do $$ begin
  begin perform 1 from progress limit 1; raise exception 'anon reads progress';
  exception when insufficient_privilege then null; end;
end $$;
reset role;
set role service_role;
do $$ begin
  if (select count(*) from progress where user_id = '00000000-0000-0000-0000-00000000000a') = 0 then raise exception 'export'; end if;
  if (select progress_rows from admin_totals) <> (select count(*) from progress where not deleted) then raise exception 'admin_totals'; end if;
  if (select sum(progress_rows) from admin_users) <> (select count(*) from progress where not deleted) then raise exception 'admin_users'; end if;
  raise notice 'ok: export (service role) and admin views read the view';
end $$;
reset role;
do $$ begin
  delete from auth.users where id = '00000000-0000-0000-0000-0000000000ca';
  if exists (select 1 from progress_packed where user_id = '00000000-0000-0000-0000-0000000000ca') then raise exception 'cascade'; end if;
  raise notice 'ok: deleting an account deletes its packed rows';
end $$;
