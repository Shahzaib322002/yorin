-- RUN AFTER VERIFYING 20261203000003_progress_packed.sql on the live project (backend/yorin/README.md, "Progress
-- storage"). Not in migrations/ on purpose, so `supabase db push` doesn't run it with the packing migration.
-- To apply: copy it into migrations/ with a new timestamp, then `supabase db push`:
--   cp supabase/after-verify/drop_progress_backup.sql supabase/migrations/$(date -u +%Y%m%d%H%M%S)_drop_progress_backup.sql
--
-- Drops the pre-packing progress table (~21 MB). Refuses to run if the packed table doesn't hold at least every
-- (user, title, chapter/episode) key of the backup, apart from tombstones cleanup() has since removed.

do $$
declare
  missing bigint;
begin
  select count(*) into missing from (
    select user_id, item_key, unit_key from public.progress_v1_backup
    where not (deleted and updated_at < now() - interval '90 days')
    except
    select user_id, item_key, unit_key from public.progress) x;
  if missing > 0 then
    raise exception 'progress_packed is missing % keys of progress_v1_backup; not dropping it', missing;
  end if;
end $$;

drop table public.progress_v1_backup;
