import type { PaletteId } from '$lib/ds/tokens/palettes.ts';
import { palettes } from '$lib/ds/tokens/palettes.ts';
import type { ModeId } from '$lib/ds/tokens/tokens.ts';
import { readerDefaults, sanitizeReaderPrefs, type ReaderPrefs } from '$lib/reader/prefs.ts';
import { libraryDefaults, sanitizeLibraryPrefs, type LibraryPrefs } from '$lib/manga/library.ts';
import { playerDefaults, sanitizePlayerPrefs, type PlayerPrefs } from '$lib/player/prefs.ts';
import { isCategoryLayout, type CategoryLayout } from '$lib/library/layout.ts';
import {
  sanitizeVideoLibrary,
  videoLibraryDefaults,
  type VideoLibraryPrefs,
} from '$lib/media/library-view.ts';

/** Every persisted setting, with its default. Add a key here and it is typed, validated and persisted. */
export type Settings = {
  /** Bumped when a migration is needed. */
  version: 1;
  themeMode: 'system' | 'light' | 'dark';
  lightPalette: PaletteId;
  darkPalette: PaletteId;
  /** Pure black backgrounds in dark mode (OLED), as the iOS AMOLED switch. */
  pureBlack: boolean;
  /** Root font scale, 0.9…1.3. */
  textScale: number;
  reduceMotion: 'system' | 'on';
  /** Translucent sidebar (macOS vibrancy / Windows Mica) when the OS supports it. */
  translucency: boolean;
  /**
   * AniList's English title instead of the romaji one on AniList cards (Discover, Home, airing), when it has one
   * (iOS "English titles in More like this", `details.moreLikeThisEnglishTitles`). Off by default, as on iOS.
   */
  englishTitles: boolean;
  enabledModes: Record<ModeId, boolean>;
  mode: ModeId;
  language: 'system' | 'en';
  density: 'comfortable' | 'cozy' | 'compact';
  sidebarCollapsed: boolean;
  updateChannel: 'stable' | 'beta' | 'test';
  checkUpdates: boolean;
  onboarded: boolean;
  /** The last release whose What's new was shown. */
  seenRelease: string;
  /** Manga reader preferences (`$lib/reader/prefs.ts`), sanitised field by field. */
  reader: ReaderPrefs;
  /** Manga library display, sort and filters (`$lib/manga/library.ts`), sanitised field by field. */
  library: LibraryPrefs;
  /**
   * The Anime and Movies & TV libraries' source filter (`$lib/media/library-sources.ts`): `all`, `addons`, or a
   * server's or shared folder's source id. Shown only while servers exist; a removed server reads as `all`.
   */
  librarySource: { anime: string; movies: string };
  /** The Anime and Movies & TV libraries' display, sort, smart categories (`$lib/media/library-view.ts`). */
  videoLibrary: { anime: VideoLibraryPrefs; movies: VideoLibraryPrefs };
  /** Settings › Library › Category layout, for all three libraries (`$lib/library/layout.ts`). */
  categoryLayout: CategoryLayout;
  /**
   * Categories switched off with "Show in library", per library, by key (`0` Default, `all` All, a category id).
   * Smart categories keep their own `hidden`.
   */
  hiddenCategories: { manga: string[]; anime: string[]; movies: string[] };
  /** Player: autoplay, auto-skip, incognito (`$lib/player/prefs.ts`). */
  player: PlayerPrefs;
  /** A series' seasons as poster cards (Nuvio) or plain text tabs; the toggle beside them remembers it. */
  seasonStyle: 'cards' | 'tabs';
};

export const defaults: Settings = {
  version: 1,
  themeMode: 'system',
  lightPalette: 'yorin',
  darkPalette: 'yorin',
  pureBlack: false,
  textScale: 1,
  reduceMotion: 'system',
  translucency: true,
  englishTitles: false,
  enabledModes: { manga: true, anime: true, movies: true },
  mode: 'manga',
  language: 'system',
  density: 'comfortable',
  sidebarCollapsed: false,
  updateChannel: 'test',
  checkUpdates: true,
  onboarded: false,
  seenRelease: '',
  reader: readerDefaults,
  library: libraryDefaults,
  librarySource: { anime: 'all', movies: 'all' },
  videoLibrary: { anime: videoLibraryDefaults, movies: videoLibraryDefaults },
  categoryLayout: 'tabs',
  hiddenCategories: { manga: [], anime: [], movies: [] },
  player: playerDefaults,
  seasonStyle: 'cards',
};

const oneOf =
  <T extends string>(...values: T[]) =>
  (v: unknown): v is T =>
    typeof v === 'string' && (values as string[]).includes(v);
const isBool = (v: unknown): v is boolean => typeof v === 'boolean';
const paletteIds = palettes.map((p) => p.id);
const isPalette = (v: unknown): v is PaletteId =>
  typeof v === 'string' && (paletteIds as string[]).includes(v);
const isMode = oneOf<ModeId>('manga', 'anime', 'movies');

const validators: { [K in keyof Settings]: (v: unknown) => boolean } = {
  version: (v) => v === 1,
  themeMode: oneOf('system', 'light', 'dark'),
  lightPalette: isPalette,
  darkPalette: isPalette,
  pureBlack: isBool,
  textScale: (v) => typeof v === 'number' && v >= 0.9 && v <= 1.3,
  reduceMotion: oneOf('system', 'on'),
  translucency: isBool,
  englishTitles: isBool,
  enabledModes: (v) =>
    typeof v === 'object' &&
    v !== null &&
    (['manga', 'anime', 'movies'] as const).every((m) => isBool((v as Record<string, unknown>)[m])) &&
    Object.values(v as Record<string, boolean>).some(Boolean),
  mode: isMode,
  language: oneOf('system', 'en'),
  density: oneOf('comfortable', 'cozy', 'compact'),
  sidebarCollapsed: isBool,
  updateChannel: oneOf('stable', 'beta', 'test'),
  checkUpdates: isBool,
  onboarded: isBool,
  seenRelease: (v) => typeof v === 'string',
  reader: (v) => typeof v === 'object' && v !== null,
  library: (v) => typeof v === 'object' && v !== null,
  librarySource: (v) =>
    typeof v === 'object' &&
    v !== null &&
    typeof (v as Record<string, unknown>).anime === 'string' &&
    typeof (v as Record<string, unknown>).movies === 'string',
  videoLibrary: (v) => typeof v === 'object' && v !== null,
  categoryLayout: isCategoryLayout,
  hiddenCategories: (v) => typeof v === 'object' && v !== null,
  player: (v) => typeof v === 'object' && v !== null,
  seasonStyle: oneOf('cards', 'tabs'),
};

/** Keeps each stored value that validates and falls back to the default for the rest. */
export function sanitize(raw: unknown): Settings {
  const out: Settings = structuredClone(defaults);
  if (typeof raw !== 'object' || raw === null) return out;
  const input = raw as Record<string, unknown>;
  for (const key of Object.keys(defaults) as (keyof Settings)[]) {
    if (key in input && validators[key](input[key])) {
      (out as Record<string, unknown>)[key] = structuredClone(input[key]);
    }
  }
  out.reader = sanitizeReaderPrefs(input.reader);
  out.library = sanitizeLibraryPrefs(input.library);
  out.player = sanitizePlayerPrefs(input.player);
  const video = (input.videoLibrary ?? {}) as Record<string, unknown>;
  out.videoLibrary = {
    anime: sanitizeVideoLibrary(video.anime),
    movies: sanitizeVideoLibrary(video.movies),
  };
  const hidden = (input.hiddenCategories ?? {}) as Record<string, unknown>;
  const keys = (v: unknown) => (Array.isArray(v) ? v.filter((k): k is string => typeof k === 'string') : []);
  out.hiddenCategories = {
    manga: keys(hidden.manga),
    anime: keys(hidden.anime),
    movies: keys(hidden.movies),
  };
  if (!out.enabledModes[out.mode]) {
    out.mode = (Object.keys(out.enabledModes) as ModeId[]).find((m) => out.enabledModes[m]) ?? 'manga';
  }
  return out;
}
