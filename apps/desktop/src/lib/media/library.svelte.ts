import { errorText } from '$lib/api';
import { mediaApi, type MediaMode } from './index';
import type { MediaCategory, MediaLibraryEntry } from './types';

/**
 * The anime and Movies & TV libraries for the shell (sidebar categories and the Updates badge, the ⌘K
 * palette): both modes' entries and the media categories, loaded once and refreshed whenever the core says
 * media library data changed. The library screen keeps loading its own copy (with Continue watching).
 */
class MediaLibraryStore {
  anime = $state<MediaLibraryEntry[]>([]);
  movies = $state<MediaLibraryEntry[]>([]);
  categories = $state<MediaCategory[]>([]);
  loaded = $state(false);
  error = $state<string | null>(null);
  #started = false;
  #pending: Promise<void> | null = null;
  #again = false;

  init() {
    if (this.#started || typeof window === 'undefined') return;
    this.#started = true;
    void this.load();
    void mediaApi.onLibraryChanged(() => void this.load());
  }

  load(): Promise<void> {
    // A change during a load reloads once more after it, so the last write is never missed.
    if (this.#pending) {
      this.#again = true;
      return this.#pending;
    }
    this.#pending = (async () => {
      try {
        do {
          this.#again = false;
          const [anime, movies, categories] = await Promise.all([
            mediaApi.library('anime'),
            mediaApi.library('movies'),
            mediaApi.categories(),
          ]);
          this.anime = anime;
          this.movies = movies;
          this.categories = categories;
          this.error = null;
        } while (this.#again);
      } catch (e) {
        this.error = errorText(e);
      } finally {
        this.loaded = true;
        this.#pending = null;
      }
    })();
    return this.#pending;
  }

  entries(mode: MediaMode): MediaLibraryEntry[] {
    return mode === 'anime' ? this.anime : this.movies;
  }

  /** Episodes fetched since the last visit (the episode check), summed over the mode's library. */
  newEpisodes(mode: MediaMode): number {
    return this.entries(mode).reduce((n, e) => n + e.newEpisodes, 0);
  }
}

export const mediaLibrary = new MediaLibraryStore();
