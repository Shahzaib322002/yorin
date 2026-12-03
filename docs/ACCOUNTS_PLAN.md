# Yorin accounts plan

Optional Yorin accounts: sign in with Google or Discord, sign in on a new device by scanning a QR code with your
phone, your library kept safe in the cloud and synced between devices, and later, social features (recommend to
friends). A separate admin app manages users. **Status: draft for approval (2026-12-02).**

## Decisions so far

| | Decision |
| --- | --- |
| Backend | Supabase project **`yorin`** (`slbxukvxtlcyyhywrtjn`, Frankfurt, free plan with spend cap). Separate from `reader-league` (the League project), which stays the private Friends League / cards backend. |
| Builds | Accounts and sync ship in **both** the plain (Yorin) and Friends (Yorin Friends) builds, on iOS, Android, Android TV and desktop. |
| Optional | Every app works fully local-only as today. Signing in only adds cloud backup and sync; signing out keeps the local data. |
| Login | Google and Discord (both set up). Email and other providers later if wanted. |
| Admin | A separate admin app (`admin.yorin.app`) behind Cloudflare Access. Never part of the static public site. |

## What is in the public code

Clients carry only the project URL and the **anon** (publishable) key, which are public by design. Everything is
protected by row-level security (RLS): a signed-in user can only read and write their own rows. The service-role
key lives only in edge functions and the admin app's server, never in a client or a repo.

The leak guard (`apps/ios/scripts/leak-guard.sh`, the Android check) keeps blocking the **reader-league** host and
the League/cards symbols in plain builds. It must allow the `yorin` project's host. The account code lives in its
own module per platform (below), apart from `App/Friends` and the Android League code.

## Data model (Postgres, schema `public`, RLS on every table)

| Table | Key | Holds |
| --- | --- | --- |
| `profiles` | `user_id` (= `auth.users.id`) | display name, avatar, created_at, `deleted_at` |
| `devices` | `id` | user_id, name, platform (ios / android / tv / desktop), app version, last_seen |
| `library_items` | (`user_id`, `item_key`) | kind (manga / anime / movie / tv), title, cover, source id + URL, external ids (AniList, MAL, TMDB, IMDb), categories, favorite, `updated_at`, `deleted` |
| `progress` | (`user_id`, `item_key`, `unit_key`) | chapter/episode key, read/watched, position and duration, `updated_at`, `deleted`. Stored packed per title in `progress_packed`; `progress` is a read-only view (see Storage) |
| `categories` | (`user_id`, `category_key`) | name, order, kind, `updated_at`, `deleted` |
| `tracker_links` | (`user_id`, `item_key`, `tracker`) | the tracker's remote id and status only, never tokens |
| `settings_blob` | `user_id` | **encrypted on the device** (see Secrets), opaque to the server |
| `device_logins` | `code` | QR login requests (see QR login), short-lived |
| `audit_log` | `id` | admin actions and account deletions |

`item_key` and `unit_key` are the same stable keys the backup format and the iOS folder sync already use
(`docs/media-backup-format.md`, `docs/media-sync.md`): source id + URL, so sub/dub duplicates merge (the
`episodeKey` rule from Android `MediaSync`).

## Sync rules

- **Last write wins per row**, by `updated_at` from the device clock corrected with the server's clock offset
  (taken at sign-in).
- **Deletes are tombstones** (`deleted = true`), kept 90 days, so a device that was offline does not bring them
  back.
- **Progress never goes backwards** unless the newer row says so explicitly (the user marked unwatched): the merge
  takes the later `updated_at`, and on a tie the further position.
- **Incremental:** each device keeps a `synced_until` cursor and pulls rows with `updated_at` greater than it, then
  pushes its changed rows in batches (upsert). Realtime is not needed for sync; it is a nudge for "pull now".
- **When:** on app start, on resume, after a change (debounced 10 s), and from Settings › Sync now.
- **First sign-in on a device that has data:** merge, never replace. The summary shows what was merged.
- **Golden fixtures:** `contracts/fixtures/sync/` holds merge cases (offline delete, older progress, sub/dub
  duplicate, tie). iOS, Android and desktop must all pass them, as with `MediaCoreTests`.

## Secrets

Stremio add-on URLs (`stremio-secret://`), tracker tokens and source settings with credentials are **never
stored readable**. Two options, to decide:

1. **Don't sync them** (simplest): trackers are signed in once per device, or moved with the QR transfer that
   already exists for TV.
2. **Encrypted settings blob:** encrypted on the device with a key derived from a sync passphrase the user sets
   (Argon2id + XChaCha20-Poly1305). The server stores ciphertext only. Losing the passphrase loses only that blob.

Recommendation: **1 first**, 2 later if people ask.

## QR login ("Sign in with your phone")

For the TV, the desktop and a second phone. It reuses the QR screens of the TV transfer.

1. The new device calls the edge function `device-login/start`. It gets a random `code` (128-bit) and a short
   pairing number. It shows a QR code (`yorin://login?code=…`) and the number.
2. The signed-in phone scans it, shows "Sign in on Living room TV (Android TV)?" with the number, and on Approve
   calls `device-login/approve` with its own session.
3. The function creates a session for that user for the new device (admin API, through a one-time magic link
   token exchanged server-side), stores it encrypted against the code, and marks the request approved.
4. The new device polls `device-login/poll` (every 2 s, 5 min expiry) and receives its own refresh token once.
   The row is then deleted.

Rate limits, one-time use and expiry are enforced in the function. The phone never sends its own tokens.

## Social (phase 4)

On the same project: friends (requests / accept), "recommend to a friend" (title + note), a small feed of what
friends added or finished (opt-in per user, off by default), with Realtime for notifications. The League and
cards stay on `reader-league`.

## Admin app (`apps/admin`)

SvelteKit on Cloudflare Pages with server functions, behind Cloudflare Access (only you). It covers:

- searching users;
- viewing a user's devices and sync stats;
- banning a user and revoking their sessions;
- deleting an account (with the audit log);
- reports;
- totals.

It uses the service-role key only on the server.

## Per platform

| Platform | Where | Auth |
| --- | --- | --- |
| iOS | `Packages/YorinAccount` (Swift package, supabase-swift) | `ASWebAuthenticationSession`, redirect `yorin://auth-callback` |
| Android / TV | `:feature-account` Gradle module (supabase-kt) | Custom Tabs, `yorin://auth-callback`. TV: QR login only |
| Desktop | `crates/yorin-account` (Rust, HTTP to GoTrue / PostgREST) | system browser + deep link `yorin://auth-callback` (already registered by the desktop app) |

The redirect URLs `yorin://auth-callback` and `https://yorin.app/auth/callback` go into Supabase › URL
Configuration in phase 1.

## Privacy and legal

- **Privacy page:** yorin.app/privacy is rewritten before the Google app leaves Testing. It covers what is stored,
  the region (EU, Frankfurt), the processors (Supabase, Google, Discord) and retention.
- **Delete account:** in every app and on the site. It deletes all rows and the auth user within 30 days, and the
  audit log keeps only the event.
- **Export:** a JSON export of everything, in the backup format.
- **Google review:** Google's verification for the sensitive scopes isn't needed: we ask only `openid email
  profile`. Publishing the app still needs the privacy page and the app's domain verified.

## Phases

| # | Work | Rough size |
| --- | --- | --- |
| 1 | Schema and RLS, profiles, sign in / out with Google and Discord on desktop, iOS and Android; delete account; URL configuration | 3–4 days |
| 2 | QR login (edge function + approve screen on phones + QR on TV and desktop) | 2 days |
| 3 | Library and progress sync, with fixtures, on all three codebases; Settings › Account & Sync | 2–3 weeks |
| 4 | Friends, recommendations, feed | ~1 week |
| 5 | Admin app | 3–5 days |
| 6 | Privacy page, Google app published, Supabase Pro when there are real users ($25/month) | 1 day |

Each phase ships behind a "Yorin account (beta)" switch until phase 3 is solid.

## Open questions

1. Secrets: option 1 (don't sync) for now? (recommended)
2. Should the plain public build show accounts from day one, or only Friends builds during the beta?
3. Display names: free text, or the Google/Discord name with an option to change it?

## Closed beta (2026-12-03)

Sign-in stays open (Google, Discord), but only approved accounts sync or use friends
(`backend/yorin/supabase/migrations/20261203000001_closed_beta.sql`; client contract: `contracts/fixtures/sync/README.md`,
"Closed beta").

| | |
| --- | --- |
| Status | `beta_access` (`waitlist` / `approved` / `blocked`, how and when), one row per account, written by the sign-up trigger, `redeem_invite` and the admin app. Clients can only read their own row. Every account that existed at the migration is approved. |
| Gate | `beta_require()` at the top of `sync_pull`, `sync_push`, `friend_list`, `request_friend`, `accept_friend` and the `recommendations` / `activity` insert triggers: HTTP 403, `details` `beta_waitlist` or `beta_blocked`. |
| Invite codes | `invite_codes` (max uses, expiry, revoke). `redeem_invite(code)` approves the caller in one row-locked update, so a code can't be used more than `max_uses` times; 10 tries an hour against guessing. |
| Admin | Waitlist with approve / deny (deny = `blocked`), invite codes (create, list, revoke), the auto-approve cap. `admin_totals.waitlist`. |
| Auto-approve | `beta_settings.auto_approve_cap`: new sign-ups are approved while fewer than N accounts are approved. Null (default) is off. `beta_settings.gate_on = false` ends the beta (everyone not blocked syncs). |
| Clients | After sign-in a waitlisted account shows "You're on the waitlist" with an invite-code field instead of syncing; local use is unaffected. |

## Storage (2026-12-03)

Free plan: 500 MB database. With 2 users the database was 61.5 MB, 47.4 MB of it `public.progress`.

### Measured (live, read-only)

| | |
| --- | --- |
| `progress` | 56,063 rows (56,024 chapters, 39 episodes), 1,531 titles (two users: 36.5k rows / 549 titles, 19.6k / 982). Median 4 rows per title, largest 1,733. 0 tombstones. |
| Heap | 25.7 MB, 458 B per row, of which 298 B is the row itself: ~8.5 MB was free space left by updates (97,762 updates on 56k rows; none can be HOT because `rev` is indexed). |
| `progress_pkey` (user_id, item_key, unit_key) | 15.1 MB, 269 B per row (keys alone ~131 B: item_key avg 58 B, unit_key 56 B, user_id 16 B). |
| `progress_rev` (user_id, rev) | 6.6 MB, 117 B per row for a 32 B entry. |
| Row data (`data` jsonb) | avg 115 B: `name` (on every row, avg 23 B), `read`, `last_page` (0 on 33k rows), `chapter_number`, `read_at` (33k rows). |
| Redundancy | No duplicate or unused index (both are needed: the upsert key and the pull cursor). The `ch:` unit key repeats the title's URL on 48k rows (the unit keys are 2.96 MB; 1.93 MB without the title URL prefix). Inside `data`: `season` / `episode_number` repeat the `ep:` key (39 rows), `chapter_number` float noise (1,166 rows, ~9 KB), `name` = "Chapter <number>" (10.5k rows, ~140 KB). |
| `library_items` | 1,583 rows, 1.5 MB (heap 1.1 MB, ~700 B per row, mostly free space). Everything else in `public` < 0.5 MB. Fixed overhead (catalog, auth, …) ~12 MB. |

### Server-only changes (`20261203000002_storage.sql`, no client change)

| Change | Before → after (tested on a copy with the same shape) | Saving |
| --- | --- | --- |
| Unique key on `(user_id, md5(len ‖ item_key ‖ unit_key)::uuid)` instead of the text keys. `sync_push` also compares the real keys before overwriting. | 15.1 MB → 2.8 MB | **~12 MB**, permanent (grows to ~5.6 MB after a full re-push of every row) |
| `CLUSTER progress` (and `library_items`): rewrites the heap and the rev index compactly | heap 25.7 → 17.7 MB, rev 6.6 → 2.3 MB | **~12 MB** now; heavy churn grows it back (a full re-push of every row doubles the heap again) |
| Trim data that repeats other columns | | < 0.2 MB without a client change (every field is echoed back to clients): not done |
| Tombstones (`cleanup()`, 90 days) | 0 tombstones today | none now; 90 days is right for offline devices |
| Per-account cap in `sync_push`: 100k progress, 20k library, 1k categories rows (HTTP 413 `quota_exceeded`) | | safety net |

Total: `progress` 47.4 MB → ~22.8 MB right after the migration (database ~61.5 → ~36 MB), so ~40 users this heavy (20–36k chapters each)
fit in the free plan instead of ~20. Every row being rewritten (a device re-stamping all its rows) is what bloats the
table, so it's worth checking that clients only push rows that really changed.

### Progress packed per title (`20261203000003_progress_packed.sql`, built, no client change)

One row per (user, title, chunk of up to 64 chapters or episodes) instead of one per chapter or episode:

```sql
create table public.progress_packed (
  user_id uuid not null references auth.users (id) on delete cascade,
  item_key text not null,
  chunk smallint not null,   -- 0, 1, …: new keys fill the title's last chunk, then open the next one
  rev bigint not null,       -- max(revs), indexed (user_id, rev): the rows a pull has to look at
  revs bigint[] not null,    -- one rev per entry, ascending
  entries jsonb not null,    -- [[unit_key, updated_at_µs, deleted, data], …] in the same order as revs
  primary key (user_id, item_key, chunk)
);
```

- **Per-entry rules unchanged:** each entry keeps its own `updated_at` (µs, so it round-trips exactly), deleted
  flag, `data` (verbatim, unknown fields survive) and `rev`. `sync_push` merges entry by entry with the same rule and
  tie-breaks (newer wins; equal times: larger `position_ms`, missing = 0; a tombstone for an unknown key is stored),
  gives the winners new revs in push order, and rewrites only the chunks that hold them.
- **Paging unchanged:** `sync_pull` still returns the first `p_limit` entries with `rev > cursor`, ordered by `rev`,
  as the same row objects. It finds the page's last rev in the `revs` arrays of the rows whose `rev` is past the
  cursor (no unpacking), then unpacks only the rows holding an entry of the page. No side table: the `revs` arrays
  are ~0.3 MB for 56k entries, against 2.3 MB for the old per-row rev index.
- **Storage:** all three variable columns are `STORAGE MAIN`: compressed inline, out of line only past ~8 kB. A
  64-entry chunk compresses to ≤ ~5 kB, so a sync rewrites one heap row and no TOAST chunks (128 per chunk was 7%
  smaller but pushed the biggest chunks past 8 kB into TOAST). `item_key` has to be MAIN too, or the toaster moves
  it out of line before compressing `entries`.
- **`progress` is a read-only view** over the packed rows with the old columns (RLS of `progress_packed` applies),
  for REST reads, `export-account` and the admin views. The old table stays as `progress_v1_backup` (no client
  access) until `backend/yorin/supabase/after-verify/drop_progress_backup.sql` runs.
- **Cap** counts entries (tombstones too), 100,000 per account, as before. Beta gate and rate limits unchanged.
- **`cleanup()`** takes expired tombstones out of their rows under the owner's sync lock (so a concurrent push
  can't write back a stale chunk) and deletes rows left empty; the other entries keep their revs.

Measured on a throwaway postgres:17 with 56k synthetic rows shaped like the live table (title sizes, key and
`data` shapes from aggregate queries; `backend/yorin/tests/run.sh`):

| | Old `progress` | `progress_packed` |
| --- | --- | --- |
| Right after the migration (live-shaped, clustered) | 22.6 MB (live: 21.4 MB) | **4.0 MB** (heap 3.6, indexes 0.4, TOAST 0), 2,090 rows |
| After 12,000 everyday pushes (1–2 chapters each, autovacuum on) | 30.7 MB | 8.7 MB (levels off: +0.6 MB per 3,000 pushes, half of it new entries) |
| After a burst: 400 back-to-back pushes changing 44k random entries | 36.0 MB | 26.2 MB (each change rewrote a chunk; `vacuum full progress_packed` compacts it) |
| First sync, 32 pull pages of 1000 | 0.23 s | 0.38 s |
| Push of 2000 new rows / one chapter of a 1,733-entry title | 37 / 2.9 ms | 23 / 1.9 ms |

Live data is less regular than the synthetic one (13.1 MB of packed jsonb uncompressed against 11.6 MB here), so
expect **~4–6 MB** live instead of 21 MB: the database goes from ~36 MB to ~20 MB once the backup is dropped.

API edge cases (verified against the old functions with the same 400-push workload: same push results, stored rows,
rev order and pull pages):
- The same key twice in one push: the old table refused the whole push (SQLSTATE 21000); now it counts once, the
  copy that would win if they came one after the other (first one on an exact tie).
- A non-integer `position_ms` (e.g. `1.5`) in a tie no longer fails the push; it's compared as a number.
- Missing keys or `updated_at`, or keys over 1024 characters, fail the push with the old SQLSTATEs (23502, 23514).
- Rev numbers have smaller gaps (the old upsert spent a rev on every row it looked at); clients only compare them.
- Pulls with tiny page sizes (under ~100) from cursor 0 are slower than before (each page scans the account's rev
  arrays); clients use 1000.

Deploy, verification queries and the backup cleanup: `backend/yorin/README.md`, "Progress storage".
