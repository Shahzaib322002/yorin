# Yorin accounts backend

Supabase project `yorin` (`slbxukvxtlcyyhywrtjn`, Frankfurt). Plan: `docs/ACCOUNTS_PLAN.md`; client contract:
`contracts/fixtures/sync/README.md`. Separate from `backend/supabase` (reader-league, the private Friends League).

Deploy (user-run):

```
cd backend/yorin
supabase link --project-ref slbxukvxtlcyyhywrtjn
supabase db push
supabase functions deploy device-login --no-verify-jwt
supabase functions deploy delete-account
supabase functions deploy export-account
```

Never run `supabase config push` here: the Google and Discord providers are set in the dashboard and the local
`config.toml` would switch them off.

## Rate limits

`20261202000004_rate_limits.sql` adds `public.rate_limits` (fixed windows, cleaned daily) and
`rate_limit_hit(subject, bucket, window, max, cost, what)`, callable only from other functions and the service role.
Over a limit the call fails with SQLSTATE `PT429`: PostgREST answers HTTP 429 with
`{"code": "PT429", "message": "rate_limited: too many syncs, try again in a minute", "hint": "retry_after=42"}`.

| What | Per | Limit |
| --- | --- | --- |
| `sync_push` calls | user | 60 a minute, 1200 an hour (still at most 2000 rows a call) |
| `sync_push` rows | user | 300,000 an hour, 1,000,000 a day (a first sync of ~36k rows is 18 calls) |
| `request_friend` | user | 30 an hour, 100 a day |
| `recommendations` inserts (trigger) | sender | 60 an hour, 300 a day |
| `device-login` `start` | IP | 20 per 10 minutes, 200 a day |
| `device-login` `approve` | user | 30 an hour |

Change a limit with a new migration that replaces the function. To clear a user's counters:
`delete from rate_limits where subject = '<user id>';` (SQL editor).

## Closed beta

`20261203000001_closed_beta.sql`: only approved accounts sync or use friends (others get HTTP 403 `beta_waitlist` /
`beta_blocked`). Approve from the admin app (Waitlist, Invites), with an invite code the user types in the app
(`redeem_invite`), or automatically while fewer than N accounts are approved. SQL editor equivalents:

```
update beta_access set status = 'approved', via = 'admin', decided_at = now() where user_id = '<user id>';
insert into invite_codes (max_uses, expires_at, note) values (5, now() + interval '30 days', 'friends') returning code;
update invite_codes set revoked_at = now() where code = '<code>';
update beta_settings set auto_approve_cap = 50;   -- null = off
update beta_settings set gate_on = false;         -- end the beta
```

## Storage

`20261203000002_storage.sql`: hashed unique key on `progress`, compacts `progress` and `library_items`, and caps an
account at 100k progress / 20k library / 1k category rows (HTTP 413 `quota_exceeded`). Measurements and the next
step (packing progress per title): `docs/ACCOUNTS_PLAN.md`, "Storage". To compact again after heavy churn (SQL
editor, takes a lock for a few seconds): `vacuum full public.progress_packed; cluster public.library_items;`

## Progress storage

`20261203000003_progress_packed.sql` stores progress packed per title (`progress_packed`, up to 64 chapters or
episodes per row; ~4–6 MB instead of 21 MB). `sync_push` / `sync_pull` keep their signatures, rules and output, so
no app changes. `progress` becomes a read-only view; the old table stays as `progress_v1_backup` until it is
dropped. Design and measurements: `docs/ACCOUNTS_PLAN.md`, "Storage". Tests on a throwaway Postgres:
`backend/yorin/tests/run.sh` (Docker, ~4 minutes, nothing touches the live project).

Deploy (user-run; one transaction, a few seconds; a push arriving meanwhile fails once and the app retries):

```
cd backend/yorin
supabase link --project-ref slbxukvxtlcyyhywrtjn
supabase db push --dry-run    # should list only 20261203000003_progress_packed.sql
supabase db push
```

Verify (read-only; the first two must print `true` right after the deploy):

```
supabase db query --remote=slbxukvxtlcyyhywrtjn --read-only "
select (select count(*) from progress_v1_backup) = (select count(*) from progress) as same_count,
       not exists (select user_id, item_key, unit_key, data, updated_at, deleted, rev from progress_v1_backup
                   except select user_id, item_key, unit_key, data, updated_at, deleted, rev from progress) as same_rows,
       (select count(*) from progress_packed where pg_column_toast_chunk_id(entries) is not null) as toasted_rows,
       pg_size_pretty(pg_total_relation_size('progress_packed')) as packed,
       pg_size_pretty(pg_total_relation_size('progress_v1_backup')) as backup,
       pg_size_pretty(pg_database_size(current_database())) as database"
```

(`same_rows` turns false as soon as someone syncs a change; that's expected.) Then sync on two devices: a chapter
read on one shows on the other, and Settings › Account › Sync now finishes without an error.

Clean up after a few days of normal syncing (drops the ~21 MB backup; refuses if any backup key is missing):

```
cd backend/yorin
cp supabase/after-verify/drop_progress_backup.sql supabase/migrations/$(date -u +%Y%m%d%H%M%S)_drop_progress_backup.sql
supabase db push
```

Roll back before the cleanup, if ever needed (a new migration): upsert the `progress` view's entries with a higher
`rev` into `progress_v1_backup` (so changes synced since the deploy are kept), drop the view, rename
`progress_v1_backup` (and its two indexes) back, re-create the `sync_push`, `sync_pull`, `cleanup()` and admin view
definitions from `20261203000002_storage.sql`, `20261203000001_closed_beta.sql` and
`20261202000004_rate_limits.sql`, then drop `progress_packed`. Revs carry over, so clients' cursors stay valid.

## Run your own backend

The apps have no backend built in: each build reads the project URL and publishable key from untracked config, and
without it the account feature is hidden. Forks and self-builds must use their own Supabase project, not the
official one.

1. Create a Supabase project, then from `backend/yorin`:
   ```
   supabase link --project-ref <your-ref>
   supabase db push
   supabase functions deploy device-login --no-verify-jwt
   supabase functions deploy delete-account
   supabase functions deploy export-account
   ```
2. Dashboard › Authentication › Providers: turn on Google and/or Discord with your own OAuth clients.
3. Authentication › URL Configuration › Redirect URLs: add `yorin://auth-callback` and
   `http://127.0.0.1:47811/callback/yorin` (the desktop app's loopback sign-in).
4. Project Settings › API keys: copy the project URL and the **publishable** key (never the service-role key) into
   each app's config:

| App | Config (untracked) | Example (tracked) |
| --- | --- | --- |
| iOS | `apps/ios/Config/Account.local.xcconfig` (`YORIN_ACCOUNT_URL`, `YORIN_ACCOUNT_KEY`) | `Account.local.example.xcconfig` |
| Android | `account.local.properties` at the Android repo root (`yorin.account.url`, `yorin.account.key`), or `-P…` / env `YORIN_ACCOUNT_URL`, `YORIN_ACCOUNT_KEY` | `account.local.properties.example` |
| Desktop | env `YORIN_ACCOUNT_URL`, `YORIN_ACCOUNT_KEY` at build time, or `apps/desktop/account.local.json` | `account.local.example.json` |

Desktop releases on GitHub Actions read repository variables `vars.YORIN_ACCOUNT_URL` and `vars.YORIN_ACCOUNT_KEY`.
