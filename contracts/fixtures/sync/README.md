# Yorin cloud sync contract

How every Yorin app (iOS, Android/TV, desktop) talks to the `yorin` Supabase project for accounts and sync. The
plan is `docs/ACCOUNTS_PLAN.md`; the schema is `backend/yorin/supabase/migrations/`. Every app must pass
`merge-cases.json` here (its own test reading this file).

## Project

| | |
| --- | --- |
| URL | the official project is `https://slbxukvxtlcyyhywrtjn.supabase.co`; builds get it from untracked config (`backend/yorin/README.md`, "Run your own backend") |
| Key | the project's **publishable (anon) key**. Public by design, but it comes only from each build's untracked config, never from the code. |
| Redirect | `yorin://auth-callback` (apps), `https://yorin.app/auth/callback` (web) |

Every request: `apikey: <key>`; signed in: `Authorization: Bearer <access_token>`.

Rate limits (`backend/yorin/README.md`): a call over a limit gets HTTP 429 with `{code: "PT429", message:
"rate_limited: …"}` (the device-login function: `{error: "rate_limited", message}`). Show the message and try again
at the next sync; don't retry in a loop.

## Closed beta

Anyone can sign in, but only **approved** accounts may sync or use the friends features. The server answers
`sync_pull`, `sync_push`, `friend_list`, `request_friend`, `accept_friend`, and inserts into `recommendations` and
`activity`, for any other account with **HTTP 403**:

```json
{"code": "PT403", "message": "beta_waitlist: this account is on the Yorin beta waitlist", "details": "beta_waitlist", "hint": "redeem_invite"}
```

`details` (and the start of `message`) is `beta_waitlist` or `beta_blocked`. Profile, devices, `touch_device`, export
and delete account work for everyone.

- **Status:** `POST /rest/v1/rpc/beta_status` returns `"approved"`, `"waitlist"` or `"blocked"`. Call it after sign-in
  and before the first sync; a `beta_*` error from any call means the same.
- **Waitlist (and blocked):** stop syncing, don't retry in a loop. Show a calm "You're on the waitlist" state in
  Settings › Account with an invite-code field (blocked: "Sync isn't available for this account", no field). Local
  use is unaffected. Check again on app start and from Sync now (or about once a minute on focus), not after
  every local change.
- **Invite code:** `POST /rest/v1/rpc/redeem_invite` with `{p_code}` (any case; spaces and dashes are ignored).
  Returns `"approved"` (also when already approved), `"invalid"`, `"expired"`, `"used_up"` or `"blocked"`, or 429
  `rate_limited` after 10 tries an hour. On `"approved"`, sync at once.
- Accounts are also approved from the admin app or automatically (an optional cap on approved accounts).

## Auth

- **Sign in:** OAuth with PKCE. Open `GET /auth/v1/authorize?provider=google|discord&redirect_to=yorin://auth-callback&code_challenge=…&code_challenge_method=s256`
  in the system browser (`ASWebAuthenticationSession`, Custom Tabs, the desktop's default browser).
  - The callback returns `?code=…`.
  - Exchange it with `POST /auth/v1/token?grant_type=pkce` and body `{auth_code, code_verifier}`. This gives
    `access_token`, `refresh_token`, `expires_in` and `user`.
  - An SDK (supabase-swift, supabase-kt) may do all of this.
- **Refresh:** `POST /auth/v1/token?grant_type=refresh_token` with `{refresh_token}`, about 60 s before expiry.
- **Storage:** tokens go in the Keychain, EncryptedSharedPreferences, or the desktop's OS keyring. Never in plain
  files or logs.
- **Sign out:** `POST /auth/v1/logout`, then drop the tokens. Local data stays.
- **Delete account:** `POST /functions/v1/delete-account` with `{confirm:"DELETE"}`, then sign out locally.
- **Export my data:** `GET /functions/v1/export-account` returns all the account's data as a JSON download. Offer
  it next to Delete account.
- **Device last seen:** after each successful sync, `POST /rest/v1/rpc/touch_device` with
  `{p_id: <install id>, p_app_version}`.

### QR login ("Sign in with your phone")

**New device** (TV, desktop, another phone):
1. `POST /functions/v1/device-login` with `{action:"start", device_name, platform}` (platform is `ios`,
   `android`, `tv` or `desktop`). It returns `{code, pair_code, expires_at}`.
2. Show a QR code of `yorin://login?code=<code>` and the 4-digit `pair_code`.
3. Every 2 s, `POST {action:"poll", code}` until the status is `approved` (stop on `expired`, after 5 min).
4. Then `POST /auth/v1/verify` with `{type:"magiclink", token_hash}`. That returns the device's own session.

**Phone** (signed in):
1. Scan the QR code, or open the `yorin://login` link.
2. Show "Sign in on <device_name>?" with the pair code.
3. On Approve, `POST {action:"approve", code}` with its own Bearer token.

## Profile and device

- `GET /rest/v1/profiles?user_id=eq.<uid>` returns `{display_name, avatar_url, friend_code, share_activity}`.
- `PATCH /rest/v1/profiles?user_id=eq.<uid>` changes the name or `share_activity`.
- On sign-in, `POST /rest/v1/devices` with `Prefer: resolution=merge-duplicates` and body
  `{id: <stable install id>, name, platform, app_version, last_seen: now}`.

## Sync

### Keys

These are the same keys as the backup format (`docs/media-backup-format.md`) and the iOS folder sync:

| | Key |
| --- | --- |
| `item_key` for manga | `manga:<sourceId>:<url>` |
| `item_key` for anime, movies and TV | `media:<sourceId>:<url>` |
| `unit_key` for a chapter | `ch:<chapter url>` |
| `unit_key` for an episode | `ep:<season>:<episode number>`. Sub/dub and different URLs of one episode share a key (the Android `episodeKey` rule). Movies use `ep:0:1`. |
| `category_key` | `<kind>:<lowercased name>` |

`sourceId` is the decimal string id. URLs are the source's relative URL, as stored.

### Row data (`data` JSON)

- **library:** `{title, cover, source_id, url, favorite, categories: [category_key], external_ids: {anilist, mal, tmdb, imdb}, added_at}`
  - Unknown fields are kept and sent back unchanged.
  - `favorite: false` with `deleted: false` means "known but not in the library" (it still holds progress).
- **progress:**
  - chapters: `{read: bool, last_page: int, chapter_number: float, name, read_at}`
  - episodes: `{watched: bool, position_ms: int, duration_ms: int, episode_number: float, season: int, name, seen_at}`
  - `read_at` / `seen_at`: when this chapter was last read or this episode last watched, in ms since epoch (the
    device's history time). Send it whenever the device has a history entry for the unit.
  - **History:** when a progress row is applied (incoming wins) and carries `read_at` / `seen_at`, the device
    upserts its own history entry for that chapter or episode with that time, but never moves a later local
    history time backwards. That way Recents and Continue reading/watching show the last thing done on any device,
    in order.
- **categories:** `{name, order: int, kind}`

### Push and pull

- **Push:** `POST /rest/v1/rpc/sync_push` with `{p_changes: {library: [...], progress: [...], categories: [...]}}`
  (2000 rows at most per call).
  - Per account the server keeps at most 20,000 library rows, 100,000 progress rows and 1,000 categories. A push
    that would add rows past a cap is refused whole with HTTP 413 `{code: "PT413", message: "quota_exceeded: …",
    details: "quota_exceeded"}`; updates to existing rows still go through. Show the message; don't retry in a loop.
  - Each row carries its keys, `kind` (library only), `data`, `updated_at` (ISO 8601 UTC, ms) and `deleted`.
  - The server keeps the stored row unless the incoming `updated_at` is newer. For progress, on equal times the
    larger `position_ms` wins.
- **Pull:** `POST /rest/v1/rpc/sync_pull` with `{p_cursor, p_limit: 1000}`. It returns
  `{library, progress, categories, cursor, more, server_time}`.
  - Apply each row with the same merge rule as the server (below), store `cursor`, and repeat while `more`.
  - Start with cursor `0`.
- **Order of a sync:**
  1. Pull to the end.
  2. Push the local rows changed since the last successful sync (their local `updated_at` is later than the
     sync's `pushed_until` mark).
  3. Pull once more.
- **When:**
  - on app start;
  - on returning to the foreground;
  - 10 s after a change (debounced);
  - from Settings › Account › Sync now.
  - Background work isn't needed.
- **Clock:** `server_time` from a pull gives an offset; stamp local changes with `now + offset`, so a device with
  a wrong clock can't win forever.
- **First sign-in with local data:** push everything (merge, never wipe), then pull.
- **Sign-out:** keep local data; forget the cursor and the account.

### Merge rule (client and server)

An incoming row **replaces** the local one when:
1. there is no local row, or
2. `incoming.updated_at > local.updated_at`, or
3. for progress rows only: the times are equal and `incoming.data.position_ms > local.data.position_ms` (missing
   counts as 0).

Otherwise the local row stays. Tombstones (`deleted: true`) follow the same rule: a newer tombstone removes the
item or progress locally, and an older one is ignored. A row that arrives deleted with no local row is ignored.

Applying to the app's own data:
- **Library rows:** title, cover, favorite and categories, and the external ids if the app has none.
- **Progress rows:** read and watched marks and the position. A watched episode stays watched unless the newer row
  says `watched: false`.

`merge-cases.json` lists cases as `{name, table, local, incoming, expect}`, where `expect` is `"incoming"` or
`"local"`.

## What is never synced

- Tracker tokens and logins.
- Stremio add-on URLs (`stremio-secret://`) and other source settings with credentials.
- Downloads.
- App settings.

The QR transfer (TV) still moves those device to device.

## Friends

| What | Request |
| --- | --- |
| My code | `profiles.friend_code` (8 letters and digits) |
| Add by code | `POST /rest/v1/rpc/request_friend` with `{p_code}`. Returns `"requested"`, `"accepted"` (they had asked you), `"not_found"` or `"self"`. |
| List | `POST /rest/v1/rpc/friend_list`. Returns `[{user_id, display_name, avatar_url, status, incoming, created_at}]`. |
| Accept | `POST /rest/v1/rpc/accept_friend` with `{p_user}` |
| Remove or decline | `DELETE /rest/v1/friendships?or=(and(requester.eq.<me>,addressee.eq.<them>),and(requester.eq.<them>,addressee.eq.<me>))` |
| Recommend | `POST /rest/v1/recommendations` with `{recipient, kind, item: {title, cover, item_key, external_ids, source_id, url}, note}` |
| Inbox | `GET /rest/v1/recommendations?recipient=eq.<me>&order=created_at.desc&limit=50` |
| Mark a recommendation seen | `PATCH /rest/v1/recommendations?id=eq.<id>` with `{seen: true}` |
| Feed | `GET /rest/v1/activity?order=created_at.desc&limit=50` returns your own events and friends' (only if they share). |
| Post to the feed | `POST /rest/v1/activity` with `{kind: added\|finished\|started\|rated, item}`, only when `share_activity` is on. |

Opening a recommended title:
1. Use `item.source_id` and `item.url` when that source is installed.
2. Otherwise search by external id or title: AniList for anime, Cinemeta for movies and TV, the search screen for
   manga.
