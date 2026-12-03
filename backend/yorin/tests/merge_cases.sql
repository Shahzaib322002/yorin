-- Every case of contracts/fixtures/sync/merge-cases.json through sync_push, one fresh account per case.
-- Run with: psql -v cases="$(cat contracts/fixtures/sync/merge-cases.json)" -f merge_cases.sql
-- "local" is what the server holds before the push. The server keeps a tombstone that has no stored row (other
-- devices ignore it), so that case expects "incoming" here; every other case expects its `expect`. The library cases
-- run a second time as progress rows (same rule; equal times with no position_ms keep the stored row).
\set QUIET on
\pset tuples_only on
\pset format unaligned
create temp table cases as select (:'cases')::jsonb -> 'cases' as c;
create temp table out (name text, tbl text, expect text, got text, n int);
do $$
declare
  k jsonb; u uuid; tbl text; got text; stored jsonb; n int; key text;
begin
  for k in
    select e from cases, jsonb_array_elements(c) e
    union all
    select e || jsonb_build_object('name', (e ->> 'name') || ' (as progress)', 'table', 'progress',
             'local', case when e -> 'local' = 'null' then 'null' else (e -> 'local') - 'kind' || '{"unit_key": "ch:/x/1"}' end,
             'incoming', (e -> 'incoming') - 'kind' || '{"unit_key": "ch:/x/1"}')
    from cases, jsonb_array_elements(c) e where e ->> 'table' = 'library'
  loop
    insert into auth.users (email) values (k ->> 'name') returning id into u;
    update beta_access set status = 'approved' where user_id = u;
    perform set_config('request.jwt.claim.sub', u::text, false);
    tbl := k ->> 'table';
    if k -> 'local' <> 'null' then
      perform sync_push(jsonb_build_object(tbl, jsonb_build_array(k -> 'local')));
    end if;
    n := sync_push(jsonb_build_object(tbl, jsonb_build_array(k -> 'incoming')));
    stored := case tbl
      when 'progress' then (select jsonb_build_object('data', data, 'updated_at', updated_at, 'deleted', deleted) from progress where user_id = u)
      when 'library' then (select jsonb_build_object('data', data, 'updated_at', updated_at, 'deleted', deleted) from library_items where user_id = u)
      else (select jsonb_build_object('data', data, 'updated_at', updated_at, 'deleted', deleted) from categories where user_id = u) end;
    got := case
      when stored is null then 'none'
      when stored = jsonb_build_object('data', k -> 'incoming' -> 'data', 'updated_at', (k -> 'incoming' ->> 'updated_at')::timestamptz,
                                       'deleted', coalesce((k -> 'incoming' ->> 'deleted')::boolean, false)) then 'incoming'
      when k -> 'local' <> 'null' and stored = jsonb_build_object('data', k -> 'local' -> 'data', 'updated_at', (k -> 'local' ->> 'updated_at')::timestamptz,
                                       'deleted', coalesce((k -> 'local' ->> 'deleted')::boolean, false)) then 'local'
      else 'other' end;
    insert into out values (k ->> 'name', tbl,
      case when k -> 'local' = 'null' then 'incoming' else k ->> 'expect' end, got, n);
    delete from rate_limits where subject = u::text;
  end loop;
end $$;
select case when expect = got then 'ok  ' else 'FAIL' end, tbl, name, 'server kept ' || got, 'changed ' || n from out;
select 'merge cases: ' || count(*) filter (where expect = got) || '/' || count(*) || ' ok' from out;
