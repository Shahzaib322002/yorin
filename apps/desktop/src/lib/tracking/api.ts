import type {
  AiringSlot,
  Dashboard,
  DiscoverCard,
  DiscoverRow,
  ImportItem,
  ImportPreview,
  ImportProgress,
  ImportReport,
  ImportResult,
  LoginEvent,
  LoginStart,
  Owner,
  SearchHit,
  TitleAlias,
  TitleTracking,
  TrackEntry,
  TrackerId,
  TrackerInfo,
  TrackKind,
  TrackToast,
} from './types';

/** Trackers, the tracking sheet, the dashboard and Discover. Tauri commands in the app, a mock in the browser. */
export interface TrackingApi {
  accounts(): Promise<TrackerInfo[]>;
  /** `oob`: Trakt's out-of-band page (shows a code to paste) instead of the redirect back to the app. */
  loginStart(tracker: TrackerId, oob?: boolean): Promise<LoginStart>;
  loginPaste(tracker: TrackerId, input: string): Promise<void>;
  loginCancel(): Promise<void>;
  loginPassword(tracker: TrackerId, username: string, password: string): Promise<void>;
  logout(tracker: TrackerId): Promise<void>;

  get(owner: Owner, localId: number): Promise<TitleTracking>;
  /** The two-way pull (on opening a page). */
  pull(owner: Owner, localId: number): Promise<TitleTracking>;
  search(tracker: TrackerId, kind: TrackKind, query: string): Promise<SearchHit[]>;
  bind(owner: Owner, localId: number, tracker: TrackerId, hit: SearchHit): Promise<TitleTracking>;
  update(owner: Owner, localId: number, entry: TrackEntry): Promise<TitleTracking>;
  unbind(owner: Owner, localId: number, tracker: TrackerId, removeRemote: boolean): Promise<TitleTracking>;
  undo(owner: Owner, localId: number): Promise<boolean>;
  retry(owner: Owner, localId: number, tracker: TrackerId): Promise<TitleTracking>;
  retryAll(): Promise<void>;
  catchUp(owner: Owner, localId: number, progress: number): Promise<number>;
  importLibrary(tracker: TrackerId): Promise<ImportReport>;
  dashboard(): Promise<Dashboard>;
  /** "Import from trackers": every logged-in tracker's lists, merged per title. */
  importPreview(): Promise<ImportPreview>;
  /** Imports `items`; manga are searched in `sourceIds`, in that order. Progress through `onImportProgress`. */
  importRun(items: ImportItem[], sourceIds: string[]): Promise<ImportResult[]>;
  onImportProgress(listener: (p: ImportProgress) => void): Promise<() => void>;

  discoverRows(mode: string): Promise<DiscoverRow[]>;
  schedule(from: number, days: number): Promise<AiringSlot[]>;
  because(mode: string): Promise<DiscoverCard[]>;
  /** AniList trending for `anime` or `manga`, one 1-based page (Search's "Popular anime"). */
  trending(mode: string, page: number): Promise<DiscoverCard[]>;
  tmdbKeySet(): Promise<boolean>;
  setTmdbKey(key: string | null): Promise<void>;

  /** The cached English titles of library series (docs/english-titles.md). */
  titleAliases(): Promise<TitleAlias[]>;
  /** Starts a background pass over the series that are due; returns at once. */
  refreshTitleAliases(): Promise<void>;
  /** A pass saved new English titles. */
  onTitleAliases(listener: () => void): Promise<() => void>;

  onChanged(listener: () => void): Promise<() => void>;
  onToast(listener: (t: TrackToast) => void): Promise<() => void>;
  onLogin(listener: (e: LoginEvent) => void): Promise<() => void>;
}
