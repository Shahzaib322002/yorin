#!/bin/zsh
# Verifies 20261203000003_progress_packed.sql on a throwaway postgres:17 (data on tmpfs, container removed at the
# end). Usage: backend/yorin/tests/run.sh   (needs Docker; ~4 minutes)
set -euo pipefail
export PATH=/Applications/Docker.app/Contents/Resources/bin:/opt/homebrew/bin:$PATH
HERE=${0:A:h}
ROOT=${HERE:h:h:h}
MIG=$HERE/../supabase/migrations
PACKED=20261203000003_progress_packed.sql
C=yorin-sync-test
docker rm -f $C >/dev/null 2>&1 || true
docker run -d --name $C --tmpfs /var/lib/postgresql/data:rw,size=2g -e POSTGRES_PASSWORD=test postgres:17 >/dev/null
trap 'docker rm -f $C >/dev/null' EXIT
until docker exec $C pg_isready -h 127.0.0.1 -q 2>/dev/null; do sleep 1; done

psql() { docker exec -i $C psql -U postgres -v ON_ERROR_STOP=1 -X "$@"; }
size() { psql -d $1 -Atc "select pg_total_relation_size('$2')"; }

echo "== base: Supabase stubs, migrations before $PACKED, synthetic live-shaped data"
psql -qc "create database base"
psql -d base -q < $HERE/stubs.sql
for f in $MIG/*.sql; do
  [[ ${f:t} < $PACKED ]] || continue
  sed 's/^create extension if not exists pg_cron.*$//' $f | psql -d base -q > /dev/null 2>&1
done
psql -d base -q <<'EOF'
insert into auth.users (id, email) values
  ('00000000-0000-0000-0000-00000000000a', 'a@test'), ('00000000-0000-0000-0000-00000000000b', 'b@test'),
  ('00000000-0000-0000-0000-00000000000c', 'c@test'), ('00000000-0000-0000-0000-00000000000d', 'd@test');
update beta_access set status = 'approved', via = 'admin' where user_id <> '00000000-0000-0000-0000-00000000000d';
EOF
python3 -I $HERE/gen_progress.py | psql -d base -qc "\\copy public.progress (user_id, item_key, unit_key, data, updated_at, deleted, rev) from stdin"
psql -d base -q <<'EOF'
select setval('public.sync_rev', (select max(rev) from progress)) \g /dev/null
cluster public.progress using progress_rev;
vacuum analyze public.progress;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000a', false) \g /dev/null
select sync_push(jsonb_build_object(
  'library', (select jsonb_agg(jsonb_build_object('item_key', 'manga:1:/lib/' || i, 'kind', 'manga', 'data', jsonb_build_object('title', 'T' || i), 'updated_at', '2026-11-01T00:00:00.000Z')) from generate_series(1, 300) i),
  'categories', (select jsonb_agg(jsonb_build_object('category_key', 'manga:c' || i, 'data', jsonb_build_object('name', 'C' || i, 'order', i, 'kind', 'manga'), 'updated_at', '2026-11-01T00:00:00.000Z')) from generate_series(1, 20) i))) \g /dev/null
EOF
psql -d base -At -v tag=before < $HERE/pull_snapshot.sql | tail -1

echo "== migrate (one transaction)"
psql -qc "create database old template base" -c "create database new template base"
psql -d new -1 -q < $MIG/$PACKED
psql -d new -qc "vacuum analyze progress_packed"
echo "progress before: $(size old progress) bytes; progress_packed after: $(size new progress_packed) bytes"
psql -d new -Atc "select 'packed rows', count(*), 'entries', sum(cardinality(revs)), 'TOAST', pg_total_relation_size((select reltoastrelid from pg_class where relname = 'progress_packed')) from progress_packed"

echo "== sync_pull output unchanged by the migration (every page, page sizes 1000/2000/333/64/1, mid cursors)"
psql -d new -At -v tag=after < $HERE/pull_snapshot.sql | tail -1
psql -d new -Atc "select case when count(*) = count(*) filter (where a.res::text = b.res::text) then 'ok: ' else 'FAIL: ' end
  || count(*) filter (where a.res::text = b.res::text) || '/' || count(*) || ' pages identical'
  from snaps a left join snaps b on b.tag = 'after' and (b.u, b.lim, b.page, b.cur) = (a.u, a.lim, a.page, a.cur) where a.tag = 'before'" | tee /dev/stderr | grep -q '^ok'

echo "== differential workload: old functions vs packed (400 pushes, then pull walks)"
old_out=$(psql -d old < $HERE/sync_diff.sql 2>&1 | sed 's/^psql:<stdin>:[0-9]*: NOTICE:  //')
new_out=$(psql -d new < $HERE/sync_diff.sql 2>&1 | sed 's/^psql:<stdin>:[0-9]*: NOTICE:  //')
print -r -- $new_out
if [[ $old_out == $new_out ]]; then echo "ok: identical"; else echo "FAIL: the old run printed"; print -r -- $old_out; exit 1; fi
echo "progress after the workload: old $(size old progress), packed $(size new progress_packed) bytes"

echo "== merge-cases.json"
for db in old new; do
  out=$(psql -d $db -v cases="$(cat $ROOT/contracts/fixtures/sync/merge-cases.json)" < $HERE/merge_cases.sql)
  print -r -- "$db: ${out##*$'\n'}"
  if [[ $out == *FAIL* ]]; then print -r -- $out; exit 1; fi
done

echo "== packed-only checks"
psql -d new < $HERE/packed_test.sql 2>&1 | sed 's/^psql:<stdin>:[0-9]*: //'

echo "== after-verify: drop the backup"
psql -d new -q < $HERE/../supabase/after-verify/drop_progress_backup.sql
psql -d new -Atc "select 'ok: backup dropped: ' || (to_regclass('public.progress_v1_backup') is null)"
echo "== all checks passed"
