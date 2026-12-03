# Movies & TV tracking: Trakt and Simkl

How the Android build tracks movies and shows. iOS should match it: same record format, same rules, same wording.

## Records

- Rows go in `media_track` with tracker id **7701** for Trakt and **101** for Simkl. Status is 1–6, the same as
  anime. Score is 0–10. Trakt and Simkl ratings (1–10) are converted only when sent or received.
- **TV progress** is a season code, `season × 1000 + episode`. "S2E5" is stored as `2005`. That way "only forward"
  and "last episode → Completed" work on the same numbers as anime. `total_episodes` is the code of the final
  episode once the show has ended, otherwise 0.
- **Movies** have one episode: `last_episode_seen` is 1 once watched, and `total_episodes` is 1.
- **Anime on Simkl** (an opt-in toggle) uses the episode number within the entry, the same as AniList and MAL.
- `remote_id` is the Trakt or Simkl id. `remote_url` is the web URL (`trakt.tv/shows|movies/…`,
  `simkl.com/tv|movies|anime/…`), and the kind is read back from it.
- External ids go in `media_external_id` as `trakt` and `simkl`, next to `imdb`, `tmdb` and `tvdb`.
- A Stremio/Cinemeta item's IMDb id comes from its url (`series/tt0944947`).

## Logins

- **Trakt:** OAuth with PKCE, using S256 and no client secret, on `auth.trakt.tv`. The redirect is
  `mihon://trakt-auth` (`tachiyomi://trakt-auth` on iOS). "Paste a code instead" uses `urn:ietf:wg:oauth:2.0:oob`.
  - API headers: `trakt-api-version: 2` and `trakt-api-key`.
  - Refresh tokens are single use, so refreshes are serialised. A refresh happens a day before expiry and once
    after a 401.
- **Simkl:** the PIN flow. Call `GET /oauth/pin`, show `user_code`, then poll `GET /oauth/pin/{code}` every
  `interval` seconds.
  - Every call carries `client_id`, `app-name` and `app-version`.
  - A poll answer that contains `device_code` means the code is gone: start again.
- Tokens are private preferences and never go into backups.

## Sync

- **Status on Trakt:** Trakt keeps no list status, so the status is worked out from history:
  - movie with a play → Completed
  - every aired episode watched and the show ended → Completed
  - any episode watched → Watching
  - on the watchlist → Plan to watch
  - none of these → not tracked

  Such entries are marked `statusDerived`, and a local On hold, Dropped or Rewatching is kept.
- **History:** the diff is made against the remote watched episodes.
  - Going forward adds every aired, unwatched episode up to the target.
  - Going backward (Undo, or "−" in the sheet) removes only the episodes between the target and the last synced
    progress.
  - A Rewatching status never removes anything.
  - When a history tracker is ahead of an older unsent change, the remote wins, so plays made elsewhere are never
    deleted.
- **Watchlist ↔ Plan to watch:** Trakt answers 420 when a free account hits its limit. Plan to watch then stays
  local; it is best effort.
- **Simkl:** `/sync/history` (with the status), `/sync/add-to-list` when the list differs, `/sync/ratings`. Reads use
  `/sync/watched?extended=episodes` for one item. `/sync/all-items` is used only by the one-off import.
- **Periodic pull:** it first checks `/sync/last_activities` (Trakt) and `/sync/activities` (Simkl). A tracker where
  nothing changed is skipped.
- **Scores and dates** that a tracker doesn't report come back as `UNKNOWN` (-1), and the local value is kept.

## Player

- `ScrobblePolicy`:
  - play → `start`; pause → `pause`
  - the app's watched threshold → `stop` at no less than 80%, so the tracker records the play exactly when the app
    does
  - close or switching episode before that → `stop` capped at 79%
  - nothing more for an episode once it was stopped as watched; repeats within 5 s are dropped (Simkl locks
    scrobbles for 20 s)
- Scrobbles go out only in **Always** mode, and never in incognito.
- The list update runs after the scrobble stop. Trakt remembers the plays it scrobbled for 30 minutes, so a history
  sync doesn't add a duplicate.
- **A rewatched movie** adds one play (`addPlay`) with "Trakt updated · Watched again · Undo". Undo removes the
  newest play.

## UI

- Chips: "[TR] Watching · S1E5 ✓". Movies show only the status.
- Notices: "Trakt updated · S1E5 · Undo", "Update Simkl to S2E1?", "Trakt is at S2E3" (catch-up).
- The sheet's stepper moves within the season for TV. For a movie it toggles Watched / Not watched.
- Settings › Tracking › Movies & TV: Trakt and Simkl rows with initials as the logo, "Paste a code instead" for
  Trakt, and "Also track anime on Simkl".
- Track your library › Movies & TV:
  - imports Trakt's watched shows and watchlist, and Simkl's Watching and Plan to watch
  - each entry becomes a Stremio item (`series/tt…` / `movie/tt…`), keyed by its IMDb id; TMDB → IMDb is used when
    there is a token
  - the tracker pull then fills in progress
- More like this (Details tab): TMDB recommendations when the build has `shiori.tmdbReadToken`, otherwise Trakt
  `/related`.
- Discover: "Recommended for you" from Trakt `/recommendations` (shows and movies interleaved) when logged in.
- Updates: the next unaired episode of Trakt-tracked shows ("S2E3 in 2d 4h") from `/shows/{id}/progress/watched`.
