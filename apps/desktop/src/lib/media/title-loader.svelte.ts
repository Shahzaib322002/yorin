import type { MediaApi } from './api';
import type { Episode, MediaDetails } from './types';

/** Automatic fetches per title per visit: the first open, then one retry when the title changes underneath. */
const AUTO_TRIES = 2;

/**
 * Loads a show page's row and episodes, and fetches the title from its provider until it has been fetched once.
 *
 * A title opened from search is a bare row; sync can add a few episodes to it before the provider was ever asked
 * (the ones watched on another device), so "has episodes" never means "fetched": `initialized` does. Every load of
 * an unfetched title starts a fetch (bounded by `AUTO_TRIES`), not only the first one. Refreshes are tracked per
 * title, so switching titles mid-fetch neither blocks the new title's fetch nor shows the old one's result, and a
 * load that resolves after a newer one is dropped.
 */
export class TitleLoader {
  details = $state<MediaDetails | null>(null);
  episodes = $state<Episode[]>([]);
  loadError = $state<string | null>(null);
  /** Why the automatic fetch failed, while the title is still unfetched (the page offers a retry). */
  fetchError = $state<string | null>(null);
  #inFlight = $state<number[]>([]);
  #id = -1;
  #seq = 0;
  #autoTries = 0;

  constructor(
    private readonly api: Pick<MediaApi, 'details' | 'episodes' | 'refresh'>,
    private readonly errorText: (e: unknown) => string = String,
  ) {}

  get id(): number {
    return this.#id;
  }

  get refreshing(): boolean {
    return this.#inFlight.includes(this.#id);
  }

  /** Switches to a title: clears the old one's state and loads the new one. */
  show(id: number): Promise<void> {
    this.#id = id;
    this.#autoTries = 0;
    this.details = null;
    this.episodes = [];
    this.loadError = null;
    this.fetchError = null;
    return this.load();
  }

  /** Reads the row and episodes; `quiet` keeps a failure off the page (the last good state stays). */
  async load(quiet = false): Promise<void> {
    const id = this.#id;
    const seq = ++this.#seq;
    try {
      const [details, episodes] = await Promise.all([this.api.details(id), this.api.episodes(id)]);
      if (seq !== this.#seq || id !== this.#id) return;
      this.details = details;
      this.episodes = episodes;
      this.loadError = null;
      if (details.initialized) this.fetchError = null;
      // A title fetched before the page stored cast photos, logos and season art is fetched again once.
      const wanted = !details.initialized || details.metaStale || (!quiet && episodes.length === 0);
      if (wanted && !this.refreshing && this.#autoTries < AUTO_TRIES) {
        this.#autoTries += 1;
        void this.refresh(true).catch(() => {});
      }
    } catch (e) {
      if (!quiet && seq === this.#seq && id === this.#id) this.loadError = this.errorText(e);
    }
  }

  /**
   * Fetches the title from its provider and reloads. Returns the new episode count, or `null` when a fetch for this
   * title is already running. A failed automatic fetch is kept in `fetchError`; a manual one throws.
   */
  async refresh(auto = false): Promise<number | null> {
    const id = this.#id;
    if (this.#inFlight.includes(id)) return null;
    this.#inFlight = [...this.#inFlight, id];
    try {
      const added = await this.api.refresh(id);
      if (id === this.#id) {
        this.fetchError = null;
        await this.load(true);
      }
      return added;
    } catch (e) {
      if (id === this.#id && auto) this.fetchError = this.errorText(e);
      if (!auto) throw e;
      return null;
    } finally {
      this.#inFlight = this.#inFlight.filter((x) => x !== id);
    }
  }
}
