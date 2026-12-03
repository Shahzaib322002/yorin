import type {
  BackupPreview,
  BrowsePage,
  Category,
  Chapter,
  ExportOptions,
  ExtensionInfo,
  FilterList,
  HistoryEntry,
  LibraryEntry,
  LibraryUpdateProgress,
  UpdateSchedule,
  LocalImportResult,
  MangaDetails,
  ReaderOpenResult,
  Repo,
  RestoreOptions,
  RestoreSummary,
  SourceInfo,
  UpdateEntry,
} from './types';

/**
 * Everything the manga screens ask the core for. Implemented over tauri-specta commands (`tauri.ts`) and by
 * the browser mock (`mock.ts`). Methods reject with an `ApiError` (see types.ts).
 */
export interface MangaApi {
  // Repos and extensions
  repos(): Promise<Repo[]>;
  addRepo(url: string): Promise<Repo>;
  removeRepo(url: string): Promise<void>;
  /** Available (from every repo) and installed extensions, merged. `refresh` re-downloads the indexes. */
  extensions(refresh: boolean): Promise<ExtensionInfo[]>;
  installExtension(pkg: string, repoUrl: string): Promise<ExtensionInfo>;
  uninstallExtension(pkg: string): Promise<void>;

  // Sources and browsing
  sources(): Promise<SourceInfo[]>;
  popular(sourceId: string, page: number): Promise<BrowsePage>;
  latest(sourceId: string, page: number): Promise<BrowsePage>;
  search(sourceId: string, page: number, query: string, filters: FilterList | null): Promise<BrowsePage>;
  filters(sourceId: string): Promise<FilterList>;

  // Manga page
  manga(id: number): Promise<MangaDetails>;
  /** Details and chapters from the source, merged into the database (chapter sync). Returns new chapter count. */
  refreshManga(id: number): Promise<number>;
  chapters(mangaId: number): Promise<Chapter[]>;
  setFavorite(mangaId: number, favorite: boolean, categoryIds: number[]): Promise<void>;
  setChaptersRead(chapterIds: number[], read: boolean): Promise<void>;
  setChaptersBookmark(chapterIds: number[], bookmark: boolean): Promise<void>;
  /** Marks every chapter below this one (source order) read. */
  markPreviousRead(chapterId: number): Promise<void>;

  // Library
  library(): Promise<LibraryEntry[]>;
  /** FTS search over title/author/artist/genre/description; returns matching manga ids, best first. */
  searchLibrary(query: string): Promise<number[]>;
  categories(): Promise<Category[]>;
  createCategory(name: string): Promise<Category>;
  renameCategory(id: number, name: string): Promise<void>;
  deleteCategory(id: number): Promise<void>;
  reorderCategories(ids: number[]): Promise<void>;
  setMangaCategories(mangaIds: number[], categoryIds: number[]): Promise<void>;
  removeFromLibrary(mangaIds: number[]): Promise<void>;

  // Reader
  openChapter(mangaId: number, chapterId: number): Promise<ReaderOpenResult>;
  saveProgress(chapterId: number, page: number, total: number, read: boolean): Promise<void>;
  setPageBookmarks(chapterId: number, pages: number[]): Promise<void>;

  // History and updates
  history(limit: number, offset: number, query: string): Promise<HistoryEntry[]>;
  removeHistory(chapterId: number): Promise<void>;
  clearHistory(): Promise<void>;
  updates(limit: number, offset: number): Promise<UpdateEntry[]>;
  /** Checks the titles that are due (or one category's); `everything` checks every title regardless. */
  startLibraryUpdate(categoryId: number | null, everything?: boolean): Promise<void>;
  /** A title's update schedule; `setFetchInterval` sets it to every 1–28 days, or 0 for the estimate. */
  updateSchedule(mangaId: number): Promise<UpdateSchedule>;
  setFetchInterval(mangaId: number, days: number): Promise<UpdateSchedule>;
  libraryUpdateStatus(): Promise<LibraryUpdateProgress>;
  /** Progress events while an update runs; returns an unsubscribe function. */
  onLibraryUpdate(listener: (progress: LibraryUpdateProgress) => void): Promise<() => void>;
  /** Fires after any write that changes library data (restore, update job, favourites…). */
  onLibraryChanged(listener: () => void): Promise<() => void>;

  // Backups (paths come from the native file dialogs or drag and drop)
  previewBackup(path: string): Promise<BackupPreview>;
  restoreBackup(path: string, options: RestoreOptions): Promise<RestoreSummary>;
  exportBackup(path: string, options: ExportOptions): Promise<void>;

  // Local source and import
  importLocal(paths: string[]): Promise<LocalImportResult>;

  // Native helpers
  /** Open/save dialogs; null when cancelled. Filters are extensions without dots. */
  pickFile(title: string, extensions: string[]): Promise<string | null>;
  pickFolder(title: string): Promise<string | null>;
  saveFile(title: string, defaultName: string): Promise<string | null>;
  /** The visible challenge window for a Cloudflare check; resolves when the user closes it. */
  openChallenge(url: string): Promise<boolean>;
  openExternal(url: string): Promise<void>;
}
