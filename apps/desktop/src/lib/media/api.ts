import type {
  ContinueItem,
  Episode,
  MediaCard,
  MediaCategory,
  MediaDetails,
  MediaExtension,
  MediaHomeRow,
  MediaKind,
  MediaLibraryEntry,
  MediaRepo,
  MediaSourceSettings,
  PlaybackSession,
  PlayIntro,
  ProgressReport,
  StreamList,
  StremioAddon,
  StremioPreview,
  SubtitleOption,
  AudioPreference,
  AniListCandidate,
  WatchChoices,
} from './types';

/** Library mode on the media side: Anime, or Movies & TV (tv + movie). */
export type MediaMode = 'anime' | 'movies';

/**
 * Everything the anime / Movies & TV screens ask the core for. Implemented over tauri-specta commands
 * (`tauri.ts`) and by the browser mock (`mock.ts`). Methods reject with the tagged `AppError` (`ApiError`).
 */
export interface MediaApi {
  // Media source repos and extensions
  repos(): Promise<MediaRepo[]>;
  addRepo(url: string): Promise<MediaRepo>;
  removeRepo(url: string): Promise<void>;
  /** Available (every repo) merged with installed. `refresh` re-downloads the indexes (cache-busted). */
  extensions(refresh: boolean): Promise<MediaExtension[]>;
  installExtension(repoUrl: string, id: string): Promise<MediaExtension>;
  uninstallExtension(sourceId: string): Promise<void>;
  sourceSettings(sourceId: string): Promise<MediaSourceSettings>;
  setSourceSetting(sourceId: string, key: string, value: unknown): Promise<void>;

  // Browsing a media source or the Stremio catalogs
  sourceHome(provider: string): Promise<MediaHomeRow[]>;
  search(provider: string, query: string, page: number): Promise<MediaCard[]>;
  /** Every enabled provider for the mode, one row per provider (Search screen). */
  searchAll(mode: MediaMode, query: string): Promise<MediaHomeRow[]>;

  // Stremio add-ons
  addons(): Promise<StremioAddon[]>;
  previewAddon(link: string): Promise<StremioPreview>;
  installAddon(link: string): Promise<StremioAddon>;
  removeAddon(key: string): Promise<void>;
  setAddonEnabled(key: string, enabled: boolean): Promise<void>;
  /** "Use for anime" (Anime › Sources › Add-ons). */
  setAddonAnime(key: string, on: boolean): Promise<void>;
  reorderAddons(keys: string[]): Promise<void>;

  // Opening a title: stores the row (not in the library) and returns its id.
  open(card: Pick<MediaCard, 'provider' | 'url' | 'title' | 'kind' | 'thumbnailUrl'>): Promise<number>;
  details(id: number): Promise<MediaDetails>;
  /** Meta + episodes from the provider, merged into the database. Returns the new episode count. */
  refresh(id: number): Promise<number>;
  episodes(id: number): Promise<Episode[]>;
  /** More like this (TV, movies): Cinemeta/add-on catalogs by genre for now. */
  similar(id: number): Promise<MediaCard[]>;
  setFavorite(id: number, favorite: boolean, categoryIds: number[]): Promise<void>;
  setEpisodesSeen(episodeIds: number[], seen: boolean): Promise<void>;
  markPreviousSeen(episodeId: number): Promise<void>;

  // Library
  library(mode: MediaMode): Promise<MediaLibraryEntry[]>;
  continueWatching(mode: MediaMode, limit: number): Promise<ContinueItem[]>;
  categories(): Promise<MediaCategory[]>;
  createCategory(name: string): Promise<MediaCategory>;
  renameCategory(id: number, name: string): Promise<void>;
  deleteCategory(id: number): Promise<void>;
  reorderCategories(ids: number[]): Promise<void>;
  setCategories(mediaIds: number[], categoryIds: number[]): Promise<void>;
  removeFromLibrary(mediaIds: number[]): Promise<void>;
  /** Fires after any write that changes media library data. */
  onLibraryChanged(listener: () => void): Promise<() => void>;

  // Where to watch, streams and playback
  /** Every provider's streams for an episode (all asked in parallel; slow ones add nothing). */
  /** `audio` ranks the streams (each gets `audioMatch` and `rank`); the core remembers it for downloads. */
  streams(
    episodeId: number,
    category: 'sub' | 'dub' | null,
    audio?: AudioPreference | null,
  ): Promise<StreamList>;
  /** Starts a session on a chosen stream (or the remembered/best one when `streamId` is null). */
  /** `online` skips the downloaded copy (after it failed to play). */
  play(
    episodeId: number,
    streamId: string | null,
    category: 'sub' | 'dub' | null,
    online?: boolean,
    audio?: AudioPreference | null,
  ): Promise<PlaybackSession>;
  /** The loading screen for an episode (logo, backdrop), asked for next to `play` so it never holds it up. */
  playIntro(episodeId: number): Promise<PlayIntro>;
  /** Progress writes (ProgressWriteThrottle reasons); applies the watched rule. Incognito skips writes. */
  reportProgress(report: ProgressReport): Promise<void>;
  /** OpenSubtitles (and other subtitle add-ons) for the session's title/episode. */
  moreSubtitles(sessionId: string): Promise<SubtitleOption[]>;
  /** Ends the session: the proxy tokens expire. */
  endSession(sessionId: string): Promise<void>;
  /** Remembers the chosen provider/quality for the title ("remembered per title"). */
  rememberStream(mediaId: number, providerId: string, quality: string | null): Promise<void>;

  // Matching (anime sources ↔ catalog entries)
  /** Candidates for a title on a provider (search by title, ranked by TitleMatcher). */
  matchCandidates(mediaId: number, providerId: string): Promise<MediaCard[]>;
  setMatch(mediaId: number, providerId: string, url: string): Promise<void>;

  // AniList-backed titles (`docs/anilist-search.md`)
  /** "Match with AniList": AniList's results for the title (or `query`), the confident match first. */
  anilistCandidates(mediaId: number, query: string | null): Promise<AniListCandidate[]>;
  linkAniList(mediaId: number, anilistId: number, malId: number | null): Promise<void>;
  /** "Watching from": the choices and the current one (anime only). */
  watchChoices(mediaId: number): Promise<WatchChoices>;
  /** Moves the title to the choice's source, keeping progress per episode number; rejects when it isn't there. */
  switchSource(mediaId: number, key: string): Promise<void>;
}

export type { MediaKind };
