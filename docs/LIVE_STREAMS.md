# Live stream lists

Where to watch (the source picker) and the player's Sources list never wait for every provider. Shared rules for
desktop, iOS and Android; a provider is a Stremio add-on, a Nuvio or SkyStream plugin, a media server or an anime
source.

## Rules

- **Open at once.** The list opens immediately with a row per provider and a spinner on each.
- **As they come.** A provider's streams appear the moment it answers, grouped under its name, ranked with
  everything found so far (the usual ranking: web, debrid — TorBox, then Real-Debrid — before P2P).
- **Still searching.** Under the list: "Still searching: A, B and 3 more" while any provider is pending.
- **Timeout.** A provider gets about **10 s**. Then its row says "Timed out" with **Retry**, which asks it again.
  A provider that fails shows "Failed" with its reason and Retry.
- **Nothing found.** A provider that answered with nothing is named in a quiet "No streams from …" line. "No
  streams" shows only once every provider is done.
- **Play / autoplay** starts with the best stream available so far: it waits for the first web or debrid stream
  plus a short grace (about 1.5 s) for the others, or until every provider is done. The providers still searching
  then join the player's Sources list ("Still searching other sources…" meanwhile) and failover reaches them.
- **Remembered answers.** Each provider's answer is remembered for **5 minutes** per title and episode, so opening
  the list again (or Play right after it) is instant. Failures are not remembered.

## Per platform

- **iOS**: `StreamLookup` (rows, timeout, Retry, remembered answers, `firstPlayable`, `finished`) and `StreamJobs`
  (the add-on and plugin rows of a Movies & TV or anime title). `StremioStreamPicker` draws it; Play uses
  `MediaDetailModel.stremioPlay` and the session's `fallbackJoinsAtStart` for the late streams. Tests:
  `StreamLookupTests` (TachiyomiTests).
- **Android**: one lane per provider (10 s; the title's own JS source 20 s, as it may search first), answers
  cached process-wide for 5 minutes, late providers feed the player's Sources list; each failed plugin run is
  logged to logcat. Tests: `StreamLookupTest`.
- **Desktop**: a streaming lookup over Tauri events (`src-tauri/src/media/commands.rs`) and the Svelte stream list.
