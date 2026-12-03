/**
 * The reader's data contract (plan §4.1). The Tauri side implements `ReaderDataSource` over IPC; the browser
 * build uses the mock in `mock.ts`. Page images come as URLs (`data:`, `yorin://…`, `http://yorin.localhost/…`)
 * and are used exactly as given.
 */
export interface ReaderPage {
  index: number;
  src: string;
  /** Natural size when known early (read in Rust); the reader measures the rest as they load. */
  width?: number;
  height?: number;
}

export interface ReaderChapterInfo {
  id: string;
  mangaId: string;
  mangaTitle: string;
  name: string;
  number?: number | null;
  scanlator?: string | null;
  lastPageRead: number;
  read: boolean;
  bookmarks: number[];
}

export interface ReaderOpenResult {
  chapter: ReaderChapterInfo;
  pages: ReaderPage[];
  prev?: ReaderChapterInfo | null;
  next?: ReaderChapterInfo | null;
}

export interface ReaderDataSource {
  open(mangaId: string, chapterId: string): Promise<ReaderOpenResult>;
  /** The reader throttles these (the iOS `ProgressThrottle`): at most one every 3 s, the last page at once. */
  saveProgress(chapterId: string, page: number, total: number, read: boolean): Promise<void>;
  setBookmarks(chapterId: string, pages: number[]): Promise<void>;
  /** Back to the manga page. Without it the reader goes back in history. */
  exit?(): void;
}

/** Paged (turn by page or spread) or the long strip (webtoon). */
export type ReadingMode = 'paged' | 'strip';
/** The paged viewer's direction. */
export type Direction = 'ltr' | 'rtl' | 'vertical';
/** J2K's page layout: one page, two, or two when the window is wider than 1.4× its height. */
export type PageLayout = 'single' | 'double' | 'auto';
export type FitMode = 'height' | 'width' | 'original';

/** One thing the reader shows in order: a page, or a chapter transition card. */
export type ReaderItem =
  | { kind: 'page'; key: string; page: ReaderPage }
  | {
      kind: 'transition';
      key: string;
      dir: 'prev' | 'next';
      from: ReaderChapterInfo;
      to: ReaderChapterInfo | null;
    };

export interface Size {
  w: number;
  h: number;
}
