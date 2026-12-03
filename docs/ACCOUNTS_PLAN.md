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
| `progress` | (`user_id`, `item_key`, `unit_key`) | chapter/episode key, read/watched, position and duration, `updated_at`, `deleted` |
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
