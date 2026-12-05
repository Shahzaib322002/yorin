import { SvelteSet } from 'svelte/reactivity';
import { mediaApi } from '$lib/media';
import type { MediaCard } from '$lib/media/types';
import { trackingApi, type DiscoverCard } from '$lib/tracking';
import { pickCatalog, type PopularKind } from './popular';

const FRESH_MS = 30 * 60_000;

/** One popular row: Stremio cards (movies, shows) or AniList cards (anime). */
export type PopularItems =
  { type: 'media'; items: MediaCard[] } | { type: 'discover'; items: DiscoverCard[] };

/**
 * The Search page's rows before typing. Loaded once and kept for half an hour; the catalog row ids are kept so
 * "Show all" can page through the same catalog.
 */
class PopularRows {
  rows = $state<Partial<Record<PopularKind, PopularItems>>>({});
  loading = $state(false);
  catalogIds: Partial<Record<'movie' | 'tv', string>> = {};
  #at = 0;
  #running: Promise<void> | null = null;

  load(): Promise<void> {
    if (Date.now() - this.#at < FRESH_MS) return Promise.resolve();
    this.#running ??= this.#load().finally(() => (this.#running = null));
    return this.#running;
  }

  async #load() {
    this.loading = true;
    const stremio = mediaApi
      .sourceHome('stremio')
      .then((home) => {
        const next = { ...this.rows };
        for (const k of ['movie', 'tv'] as const) {
          const row = pickCatalog(home, k);
          if (!row) continue;
          this.catalogIds[k] = row.id;
          next[k] = { type: 'media', items: row.items };
        }
        this.rows = next;
      })
      .catch(() => {});
    const anime = trackingApi
      .trending('anime', 1)
      .then((items) => {
        if (items.length) this.rows = { ...this.rows, anime: { type: 'discover', items } };
      })
      .catch(() => {});
    await Promise.all([stremio, anime]);
    this.loading = false;
    if (Object.keys(this.rows).length) this.#at = Date.now();
  }
}

export const popular = new PopularRows();

/** "Show all": every page of one popular row, loaded as the grid scrolls. */
export class PopularPager {
  items = $state<PopularItems['items']>([]);
  loading = $state(false);
  done = $state(false);
  /** The first rows are known (the grid's scroll trigger waits for it). */
  started = $state(false);
  #page = 1;
  /** Catalog items received so far (Stremio's `skip`). */
  #fetched = 0;
  #seen = new SvelteSet<string>();

  constructor(readonly kind: PopularKind) {}

  async start() {
    await popular.load();
    // The row shows the catalog's first 20; the grid asks the catalog itself so `skip` counts what it sent.
    const first = popular.rows[this.kind];
    if (first && this.kind === 'anime') this.#add(first.items);
    if (this.kind !== 'anime' && !popular.catalogIds[this.kind]) this.done = true;
    this.started = true;
    if (!this.items.length && !this.done) await this.more();
  }

  async more() {
    if (!this.started || this.loading || this.done) return;
    this.loading = true;
    try {
      let got: PopularItems['items'];
      if (this.kind === 'anime') {
        const page = this.items.length ? this.#page + 1 : 1;
        got = await trackingApi.trending('anime', page);
        this.#page = page;
      } else {
        got = await mediaApi.catalogPage(popular.catalogIds[this.kind]!, this.#fetched);
        this.#fetched += got.length;
      }
      const added = this.#add(got);
      if (!added) this.done = true;
    } catch {
      this.done = true;
    } finally {
      this.loading = false;
    }
  }

  #add(list: PopularItems['items']): number {
    const fresh = list.filter((x) => {
      const key = 'provider' in x ? `${x.provider}|${x.url}` : `${x.url}|${x.title}`;
      if (this.#seen.has(key)) return false;
      this.#seen.add(key);
      return true;
    });
    this.items = [...this.items, ...fresh] as PopularItems['items'];
    return fresh.length;
  }
}
