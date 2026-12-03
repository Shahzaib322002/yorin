-- Differential test: the same pseudo-random sync workload against a database with the old progress table and one
-- with progress_packed (20261203000003). Prints fingerprints; both runs must print the same lines.
-- Needs users a, b (approved, with data) and c (approved, empty). See backend/yorin/tests/README.md.
\set QUIET on
\pset tuples_only on
\pset format unaligned

create temp table wk as
  select user_id, item_key, unit_key, row_number() over (order by user_id, item_key, unit_key) as i
  from progress;
create temp table titles as
  select user_id, item_key, row_number() over (order by user_id, item_key) as i
  from (select distinct user_id, item_key from progress) t;
create index on wk (i);
create index on titles (i);
create temp table wres (step int, n int, err text);

select setseed(0.42);
do $$
declare
  users uuid[] := array['00000000-0000-0000-0000-00000000000a', '00000000-0000-0000-0000-00000000000b',
                        '00000000-0000-0000-0000-00000000000c']::uuid[];
  nwk bigint := (select count(*) from wk);
  ntitles bigint := (select count(*) from titles);
  u uuid; rows jsonb; lib jsonb; seen jsonb; k record; m float8; cnt int; ts timestamptz; ik text; uk text;
  d jsonb; res int; pick bigint; newc int := 0; base timestamptz := '2026-11-20T00:00:00Z';
begin
  for step in 1..400 loop
    u := users[1 + floor(random() * 3)::int];
    perform set_config('request.jwt.claim.sub', u::text, false);
    rows := '[]'; lib := '[]'; seen := '{}';
    cnt := case when random() < 0.1 then 300 + floor(random() * 1500)::int else 1 + floor(random() * 40)::int end;
    for j in 1..cnt loop
      m := random();
      d := jsonb_build_object('read', random() < 0.5, 'last_page', floor(random() * 30)::int, 'name', 'N' || floor(random() * 1000)::int);
      if m < 0.45 then
        -- an existing key (of any user's data, so c gets copies), newer or older
        pick := 1 + floor(random() * nwk)::bigint;
        select * into k from wk where i = pick;
        ik := k.item_key; uk := k.unit_key;
        ts := base + (random() * 40 - 20) * interval '1 day' + floor(random() * 1000000) * interval '1 microsecond';
      elsif m < 0.60 then
        -- ties: a few keys and three timestamps, decided by position_ms
        ik := 'media:7:/anime/tie'; uk := 'ep:1:' || (1 + floor(random() * 6)::int);
        ts := base + floor(random() * 3) * interval '1 hour';
        d := jsonb_build_object('watched', random() < 0.5, 'position_ms', floor(random() * 5)::int * 1000, 'duration_ms', 1400000);
        if random() < 0.2 then d := d - 'position_ms'; end if;
      elsif m < 0.80 then
        -- a new chapter of an existing title (fills and overflows chunks)
        pick := 1 + floor(random() * ntitles)::bigint;
        select item_key into ik from titles where i = pick;
        if random() < 0.5 then ik := 'manga:9:/big/one'; end if;
        newc := newc + 1;
        uk := 'ch:/new/' || newc;
        ts := base + random() * interval '10 days';
      elsif m < 0.90 then
        -- a tombstone for an existing or a new key
        if random() < 0.7 then
          pick := 1 + floor(random() * nwk)::bigint;
          select * into k from wk where i = pick;
          ik := k.item_key; uk := k.unit_key;
        else
          newc := newc + 1;
          ik := 'manga:9:/gone/' || floor(random() * 5)::int; uk := 'ch:/gone/' || newc;
        end if;
        ts := base + (random() * 40 - 10) * interval '1 day';
        d := '{}';
        rows := rows || jsonb_build_array(jsonb_build_object('item_key', ik, 'unit_key', uk, 'data', d,
                 'updated_at', to_char(ts at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'), 'deleted', true));
        continue;
      else
        -- a new title, sometimes with an offset timestamp
        newc := newc + 1;
        ik := 'manga:' || floor(random() * 3)::int || ':/t/' || floor(random() * 50)::int; uk := 'ch:/t/' || newc;
        ts := base + random() * interval '5 days';
        if random() < 0.3 then
          if seen ? (ik || chr(1) || uk) then continue; end if;
          seen := seen || jsonb_build_object(ik || chr(1) || uk, 1);
          rows := rows || jsonb_build_array(jsonb_build_object('item_key', ik, 'unit_key', uk, 'data', d,
                   'updated_at', to_char(ts at time zone 'Asia/Tokyo', 'YYYY-MM-DD"T"HH24:MI:SS.MS') || '+09:00'));
          continue;
        end if;
      end if;
      if seen ? (ik || chr(1) || uk) then continue; end if;
      seen := seen || jsonb_build_object(ik || chr(1) || uk, 1);
      rows := rows || jsonb_build_array(jsonb_build_object('item_key', ik, 'unit_key', uk, 'data', d,
               'updated_at', to_char(ts at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'), 'deleted', random() < 0.03));
    end loop;
    -- dedupe the tombstone rows too (they skipped the check above)
    rows := (select jsonb_agg(r order by o) from (
               select distinct on (r ->> 'item_key', r ->> 'unit_key') r, o
               from jsonb_array_elements(rows) with ordinality x(r, o) order by r ->> 'item_key', r ->> 'unit_key', o) y);
    if random() < 0.2 then
      lib := (select jsonb_agg(jsonb_build_object('item_key', 'manga:1:/lib/' || g, 'kind', 'manga',
                 'data', jsonb_build_object('title', 'L' || g), 'updated_at', to_char(base + step * interval '1 minute', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')))
              from generate_series(1, 1 + floor(random() * 5)::int) g);
    end if;
    delete from rate_limits;
    begin
      res := sync_push(jsonb_build_object('progress', coalesce(rows, '[]'), 'library', lib));
      insert into wres values (step, res, null);
    exception when others then
      insert into wres values (step, null, sqlstate);
    end;
    commit;  -- one transaction per push, as in production (dead chunk versions get pruned)
  end loop;
end $$;

-- 1. push results
select 'pushes', md5(string_agg(concat_ws(':', step, n, err), ',' order by step)), count(*), sum(n), count(err) from wres;
-- 2. stored progress (without rev)
select 'state', md5(string_agg(concat_ws('|', user_id, item_key, unit_key, data::text, updated_at, deleted), E'\n'
         order by user_id, item_key, unit_key)), count(*), count(*) filter (where deleted)
from progress;
-- 3. rev order across all three tables
select 'rev order', md5(string_agg(k, E'\n' order by user_id, rev)) from (
  select user_id, rev, 'p' || item_key || unit_key as k from progress
  union all select user_id, rev, 'l' || item_key from library_items
  union all select user_id, rev, 'c' || category_key from categories) x;
-- 4. full pull walks (rev and cursor stripped)
do $$
declare u uuid; l int; c bigint; r jsonb; acc text; pages int;
begin
  foreach u in array array['00000000-0000-0000-0000-00000000000a', '00000000-0000-0000-0000-00000000000b',
                           '00000000-0000-0000-0000-00000000000c']::uuid[] loop
    perform set_config('request.jwt.claim.sub', u::text, false);
    foreach l in array array[1000, 97, 7] loop
      c := 0; acc := ''; pages := 0;
      loop
        r := sync_pull(c, l);
        pages := pages + 1;
        acc := md5(acc || (select coalesce(string_agg((e - 'rev')::text, ',' order by o), '') from jsonb_array_elements(r -> 'progress') with ordinality x(e, o))
                       || (select coalesce(string_agg((e - 'rev')::text, ',' order by o), '') from jsonb_array_elements(r -> 'library') with ordinality x(e, o))
                       || (r ->> 'more'));
        c := (r ->> 'cursor')::bigint;
        exit when not (r ->> 'more')::boolean;
      end loop;
      raise notice 'pull % lim % pages % %', right(u::text, 1), l, pages, acc;
    end loop;
  end loop;
end $$;
