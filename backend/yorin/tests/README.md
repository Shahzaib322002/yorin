# Backend tests (throwaway Postgres)

`./run.sh` checks `20261203000003_progress_packed.sql` on a plain `postgres:17` in Docker (data on tmpfs, the
container is removed at the end; ~4 minutes). Nothing touches the live project.

| File | What |
| --- | --- |
| `stubs.sql` | The Supabase pieces the migrations need: `auth.users`, `auth.uid()` (from `request.jwt.claim.sub`), roles, `cron.schedule`, the realtime publication. The `pg_cron` line is stripped when applying. |
| `gen_progress.py` | 56k synthetic progress rows shaped like the live table (title sizes, key and data shapes from aggregate queries; no live values). |
| `pull_snapshot.sql` | Every `sync_pull` page at several page sizes, stored to compare before and after the migration (must be byte-identical). |
| `sync_diff.sql` | The same 400-push pseudo-random workload (ties, tombstones, offset timestamps, new chapters overflowing chunks, three accounts) on the old and the packed schema; push results, stored rows, rev order and full pull walks must match. |
| `merge_cases.sql` | Every case of `contracts/fixtures/sync/merge-cases.json` through `sync_push`, the library cases also as progress rows. |
| `packed_test.sql` | Chunk invariants and no TOAST, paging across chunk boundaries after scattered updates, duplicate keys in one push, tombstones and `cleanup()`, the 100k cap, beta gate and rate limit, RLS and grants, admin views, account deletion. |
