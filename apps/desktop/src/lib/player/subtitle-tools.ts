import type { SubtitleCatFile, SubtitleCatRelease, SubtitleOption } from '$lib/media/types';

/**
 * What the subtitle panel can do beyond the engine's tracks: online searches (OpenSubtitles through the subtitle
 * add-ons, SubtitleCat) and "Load subtitle file…". `Playback` implements it; the dev player has none.
 */
export interface SubtitleTools {
  /** Everything the session added: the stream's own, online picks and loaded files. */
  readonly addedSubs: SubtitleOption[];
  readonly moreSubs: SubtitleOption[] | null;
  readonly moreLoading: boolean;
  findMoreSubtitles(): Promise<void>;
  addSubtitle(sub: SubtitleOption): Promise<void>;
  readonly catReleases: SubtitleCatRelease[] | null;
  readonly catLoading: boolean;
  readonly catError: string | null;
  readonly catFiles: Record<string, SubtitleCatFile[] | 'loading' | { error: string }>;
  searchSubtitleCat(query?: string | null): Promise<void>;
  openCatRelease(url: string): Promise<void>;
  loadSubtitleCat(f: SubtitleCatFile): Promise<void>;
  loadSubtitleFile(path?: string): Promise<void>;
  readonly subBusy: string | null;
}
