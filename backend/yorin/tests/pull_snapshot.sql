-- Walks every sync_pull page for users a and b at several page sizes, plus a few mid cursors, and stores the pages
-- (minus server_time) in table snaps under tag :tag. Run before and after a migration and compare.
select set_config('snap.tag', :'tag', false);
create table if not exists snaps (tag text, u uuid, lim int, page int, cur bigint, res jsonb);
delete from snaps where tag = :'tag';
do $$
declare
  u uuid; l int; c bigint; r jsonb; pg int;
begin
  foreach u in array array['00000000-0000-0000-0000-00000000000a', '00000000-0000-0000-0000-00000000000b']::uuid[] loop
    perform set_config('request.jwt.claim.sub', u::text, false);
    foreach l in array array[1000, 2000, 333, 64, 1] loop
      c := 0; pg := 0;
      loop
        r := public.sync_pull(c, l) - 'server_time';
        insert into snaps values (current_setting('snap.tag'), u, l, pg, c, r);
        pg := pg + 1;
        c := (r ->> 'cursor')::bigint;
        exit when not (r ->> 'more')::boolean or (l = 1 and pg > 3000);
      end loop;
    end loop;
    -- a few cursors in the middle (also inside chunks)
    foreach c in array array[1500, 20000, 40000, 57000, 60000, 150000, 208000, 208757] loop
      insert into snaps values (current_setting('snap.tag'), u, 500, -1, c, public.sync_pull(c, 500) - 'server_time');
    end loop;
  end loop;
end $$;
select tag, count(*), sum(jsonb_array_length(res -> 'progress')) from snaps where tag = :'tag' group by 1;
