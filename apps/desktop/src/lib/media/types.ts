/**
 * The media API contract (M2: anime, movies & TV). The Rust commands (`src-tauri/src/media/*`, exported to
 * `bindings.ts`) return exactly these shapes; `index.ts` calls them in Tauri and `mock.ts` serves them in the
 * browser.
 *
 * IDs: database rows (media, episode, category) are numbers; source IDs are decimal strings (63-bit). Times are
 * Unix milliseconds, positions and durations milliseconds. Images are URLs the webview loads directly
 * (`yorin://…` from Rust with the source's headers and a disk cache, or `data:`/`http(s)` in mocks).
 */

/** Stored kind (`media.kind`: 0 anime, 1 tv, 2 movie). */
export type MediaKind = 'anime' | 'tv' | 'movie';

// ── Media sources (JS, mediaApi 1) ─────────────────────────────────────────────────────────────

export interface MediaRepo {
  url: string;
  name: string;
  /** `shiori` (our media.json, sha256 enforced) or `zangetsu` (trust on first use, "Unverified"). */
  kind: 'shiori' | 'zangetsu';
}

export interface MediaExtension {
  /** The script id inside its repo (`testmedia`). */
  id: string;
  /** `md5("<repo URL>|<id>")`, first 8 bytes, positive i64, as a decimal string. */
  sourceId: string;
  repoUrl: string;
  name: string;
  lang: string;
  /** `anime`, `movie`, `tv`… as the repo declares. */
  types: string[];
  versionName: string;
  iconUrl: string | null;
  nsfw: boolean;
  /** False → show an "Unverified" badge (Zangetsu repos without a sha256). */
  verified: boolean;
  /** False → needs a newer app (mediaApi above 1). */
  supported: boolean;
  installed: boolean;
  hasUpdate: boolean;
  /** Why an installed script can't run (hash changed, load error); null when fine. */
  broken: string | null;
  hasSettings: boolean;
}

export interface MediaSettingDef {
  key: string;
  label: string;
  type: 'text' | 'secret' | 'bool' | 'enum';
  default: unknown;
  options: { value: string; label: string }[];
}

export interface MediaSourceSettings {
  definitions: MediaSettingDef[];
  /** Current values; secrets come back as `""` when set, `null` when not (never the value). */
  values: Record<string, unknown>;
}

/** A search/browse result from a media source or a Stremio catalog. */
export interface MediaCard {
  /** Where it opens from: `source:<sourceId>` or `stremio`. */
  provider: string;
  url: string;
  title: string;
  kind: MediaKind;
  thumbnailUrl: string | null;
  year: number | null;
  /** The library row when this title is already stored. */
  mediaId: number | null;
  inLibrary: boolean;
  /** One quiet caption: `2010 · ★ 8.8`, `Sub 12 · Dub 8`. */
  caption: string | null;
}

export interface MediaHomeRow {
  id: string;
  title: string;
  /** e.g. "Movies · Cinemeta". */
  caption: string | null;
  items: MediaCard[];
}

// ── Stremio add-ons ───────────────────────────────────────────────────────────────────────────

export interface StremioAddon {
  /** The row key. For configured (secret) URLs this is the `stremio-secret://…` placeholder, never the URL. */
  key: string;
  manifestId: string;
  name: string;
  version: string;
  description: string | null;
  logo: string | null;
  /** The host only (`v3-cinemeta.strem.io`), safe to show. */
  host: string;
  types: string[];
  /** `catalog`, `meta`, `stream`, `subtitles`. */
  resources: string[];
  enabled: boolean;
  builtIn: boolean;
  configurable: boolean;
  /** A restored placeholder whose secret is gone: "Needs setting up again". */
  needsSetup: boolean;
  position: number;
  /** It answers with torrent streams (seen in its answers, or its manifest says so). */
  returnsTorrents: boolean;
  /** How it takes anime ids: `kitsu`, `imdb` (IMDb only) or `none` (docs/stremio-anime.md). */
  anime: 'kitsu' | 'imdb' | 'none';
  /** Asked for anime episodes: the user's "Use for anime" switch, else on for `kitsu`. */
  useForAnime: boolean;
}

/** What the add sheet previews before installing. */
export interface StremioPreview {
  manifestId: string;
  name: string;
  version: string;
  host: string;
  description: string | null;
  logo: string | null;
  types: string[];
  resources: string[];
  configurationRequired: boolean;
  /** An add-on with the same manifest id is installed: the button reads "Update add-on". */
  replaces: string | null;
}

// ── Library ───────────────────────────────────────────────────────────────────────────────────

export interface MediaCategory {
  id: number;
  name: string;
  sort: number;
}

export interface ContinueItem {
  mediaId: number;
  episodeId: number;
  kind: MediaKind;
  title: string;
  /** `E5 · The Hero's Statue`, `S1·E5`; null for movies. */
  episodeLabel: string | null;
  /** 16:9 still: episode preview, else backdrop, else poster. */
  stillUrl: string | null;
  thumbnailUrl: string | null;
  positionMs: number;
  durationMs: number;
  lastSeenAt: number;
}

export interface MediaLibraryEntry {
  id: number;
  kind: MediaKind;
  title: string;
  thumbnailUrl: string | null;
  year: number | null;
  sourceName: string;
  categoryIds: number[];
  totalEpisodes: number;
  seenEpisodes: number;
  /** Episodes fetched since the last visit. */
  newEpisodes: number;
  dateAdded: number;
  lastSeenAt: number;
}

// ── Show / movie page ─────────────────────────────────────────────────────────────────────────

export interface CastMember {
  name: string;
  role: string | null;
  photoUrl: string | null;
}

export interface MediaDetails {
  id: number;
  kind: MediaKind;
  /** `source:<id>` or `stremio`. */
  provider: string;
  sourceName: string;
  url: string;
  /** IMDb page, source page… for "Open in browser". */
  webUrl: string | null;
  title: string;
  description: string | null;
  genres: string[];
  /** `Airing`, `Finished`, `Upcoming`, or null. */
  status: string | null;
  year: number | null;
  /** `2008–2013` for series when known. */
  yearRange: string | null;
  thumbnailUrl: string | null;
  /** Banner (anime) / backdrop (TV, movie); null → the poster is blurred instead. */
  backgroundUrl: string | null;
  studio: string | null;
  director: string | null;
  runtimeMinutes: number | null;
  certification: string | null;
  /** `★ 8.8 IMDb` → { value: 8.8, source: 'IMDb' }. */
  rating: { value: number; source: string } | null;
  cast: CastMember[];
  /** Label/value rows of the Details tab, in order. */
  facts: { label: string; value: string }[];
  links: { label: string; url: string }[];
  trailerUrl: string | null;
  externalIds: Record<string, string>;
  favorite: boolean;
  categoryIds: number[];
  /** Has a dub track somewhere (shows the Sub/Dub segment). */
  hasDub: boolean;
  initialized: boolean;
}

export interface Episode {
  id: number;
  mediaId: number;
  url: string;
  name: string;
  /** Mapped number (EpisodeMapper); -1 unknown. */
  number: number;
  season: number;
  seen: boolean;
  bookmark: boolean;
  filler: boolean;
  positionMs: number;
  durationMs: number;
  summary: string | null;
  previewUrl: string | null;
  dateUpload: number;
  rating: number | null;
}

// ── Streams, source picker, playback ──────────────────────────────────────────────────────────

/** One provider in "Where to watch E5": an installed media source or a Stremio add-on. */
/** "Match with AniList": one of AniList's results; `best` marks the confident match (listed first). */
export interface AniListCandidate {
  anilistId: number;
  malId: number | null;
  title: string;
  caption: string;
  coverUrl: string | null;
  best: boolean;
}

/** "Watching from": an anime source (`source:<id>`) or the Stremio add-ons (`addons`). */
export interface WatchChoice {
  key: string;
  name: string;
}

export interface WatchChoices {
  /** `null`: an AniList title listing every source and add-on ("All sources"). */
  current: string | null;
  choices: WatchChoice[];
  anilistLinked: boolean;
}

export interface StreamProvider {
  /** `source:<id>` or `addon:<key>`. */
  id: string;
  name: string;
  iconUrl: string | null;
  /** `1080p · 720p · auto`. */
  qualities: string[];
  /** The title on that provider is a match the user confirmed or the matcher found ("Matched on TestMedia"). */
  matchedTitle: string | null;
  /** The provider's stream count; 0 with `error` when it failed. */
  count: number;
  error: string | null;
  remembered: boolean;
  /** Every stream of this provider is a torrent (listed after the others). */
  p2p: boolean;
}

export interface StreamOption {
  /** Opaque token the core resolves when playing (never a URL). */
  id: string;
  providerId: string;
  providerName: string;
  /** `1080p`, `auto`, `2160p`. */
  quality: string;
  container: 'hls' | 'mp4' | 'mkv' | string;
  kind: 'sub' | 'dub' | 'raw';
  audioLang: string | null;
  /** The provider's own line: server label, release name · size. */
  label: string | null;
  subtitles: number;
  bingeGroup: string | null;
  /** A torrent stream (`tags.source` is `p2p`); ranked after HTTP/debrid streams of the same language fit. */
  p2p: boolean;
  /** Why it can't start now ("Needs a VPN"); null when it can. */
  blocked: string | null;
  /** The provider's own text (Stremio: `name`, then `title`), line breaks kept; shown under the chips. */
  raw: string | null;
  /** What that text says (parsed in the core). */
  tags: StreamTags;
  /** How its audio fits Settings › Preferred audio language. */
  audioMatch: AudioMatch;
  /** Its place in the order Play tries streams (0 is what Play picks). */
  rank: number;
}

/** The core's reading of a stream's text (`yorin_media_core::release`). Empty fields: the text didn't say. */
export interface StreamTags {
  /** `2160p`, `1080p` … */
  resolution: string | null;
  /** `DV`, `HDR10+`, `HDR10`, `HDR`, `HLG`. */
  hdr: string[];
  sizeBytes: number | null;
  source: 'debrid' | 'http' | 'p2p' | string | null;
  /** `RD`, `AD`, `PM`, `TB` … */
  debrid: string | null;
  cached: boolean | null;
  codec: string | null;
  audioFormat: string | null;
  /** `REMUX`, `BluRay`, `WEB-DL`, `WEBRip`, `WEB`, `HDTV`, `DVD`, `CAM`. */
  release: string | null;
  /** Canonical codes: `en`, `es`, `es-419`, `pt-br`. */
  audioLangs: string[];
  multiAudio: boolean;
  dualAudio: boolean;
  /** Subtitle languages; `multi` for "Multi Subs". */
  subLangs: string[];
  seeders: number | null;
}

/** Best first: names the preferred language, an "also OK" one, multi/dual audio, says nothing, other languages. */
export type AudioMatch = 'preferred' | 'ok' | 'multi' | 'unknown' | 'other' | string;

/** Settings › Preferred audio language, as sent with stream lists and Play. `preferred: null` is off. */
export interface AudioPreference {
  preferred: string | null;
  alsoOk: string[];
}

export interface StreamList {
  providers: StreamProvider[];
  streams: StreamOption[];
  /** Torrent streams not listed ("3 torrent streams hidden"): all of them while torrent streaming is off. */
  hiddenTorrents: number;
  /** Trailers and external links: open outside the app. */
  links: { label: string; url: string }[];
}

export interface SkipSegment {
  /** `intro`, `outro`, `recap`, `mixed-intro`, `mixed-outro`. */
  kind: string;
  startMs: number;
  endMs: number;
}

export interface SubtitleOption {
  id: string;
  label: string;
  lang: string | null;
  /** A URL the active engine can load: the loopback proxy (VTT for hls.js) or the original for mpv. */
  url: string;
  format: 'vtt' | 'srt' | 'ass' | string;
  isDefault: boolean;
}

/** The player's loading screen: the title's logo (null, or a 404: the title in large type) over its backdrop. */
export interface PlayIntro {
  title: string;
  logoUrl: string | null;
  backdropUrl: string | null;
}

/** Everything the player needs for one episode. */
export interface PlaybackSession {
  sessionId: string;
  mediaId: number;
  episodeId: number;
  kind: MediaKind;
  title: string;
  /** `E5 · The Hero's Statue`; null for movies. */
  episodeLabel: string | null;
  stream: StreamOption;
  /** For mpv: the stream URL and headers. For hls.js: a loopback proxy URL (headers added by the core). */
  mpv: { url: string; headers: Record<string, string>; userAgent: string | null; referrer: string | null };
  proxyUrl: string;
  subtitles: SubtitleOption[];
  skips: SkipSegment[];
  /** Resume prompt position (floor 30 s), or null. */
  resumeMs: number | null;
  /** The next episode to offer (episodes only; null for movies and the last episode). */
  next: { episodeId: number; label: string } | null;
  /** Other streams for failover / the Sources panel. */
  alternatives: StreamOption[];
  thumbnailUrl: string | null;
  /** Playing the downloaded copy (the player asks again online if it fails). */
  offline?: boolean;
  /** "Playing in Spanish — no English stream found": Play had no stream in the preferred language. */
  languageNotice?: string | null;
}

export interface ProgressReport {
  sessionId: string;
  positionMs: number;
  durationMs: number;
  /** Why it is written now: tick (10 s), pause, seek, close, threshold, episode change. */
  reason: 'tick' | 'pause' | 'seek' | 'close' | 'threshold' | 'episode';
  /** The player crossed the watched line on a real engine position; nothing else marks the episode seen. */
  watched: boolean;
}
