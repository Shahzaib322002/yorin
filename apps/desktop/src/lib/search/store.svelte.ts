import { api } from '$lib/api';
import type { MangaCard as SourceManga, SourceInfo } from '$lib/api/types';
import { inSearchOrder } from '$lib/manga/library';
import { library, mangaHref, sources } from '$lib/manga/stores.svelte';
import { mediaHref } from '$lib/media/format';
import { mediaApi } from '$lib/media';
import { mediaLibrary } from '$lib/media/library.svelte';
import type { MediaHomeRow } from '$lib/media/types';
import { fuzzyScore } from '$lib/palette/fuzzy';
import { settings } from '$lib/settings/settings.svelte';
import { libraryTitle } from '$lib/tracking/titles';
import {
  groupResults,
  scopedTypes,
  type SearchHit,
  type SearchScope,
  type SearchSection,
  type SearchType,
} from './grouping';
import { addQuery, parseHistory, removeQuery } from './history';

/** A manga source's answer, kept per source so the Manga "See all" view can show checks and failures. */
export type SourceRow = {
  source: SourceInfo;
  state: 'loading' | 'done' | 'error';
  items: SourceManga[];
  error: unknown;
};

const HISTORY_KEY = 'yorin.searchHistory';
const SHOW_LIBRARY_KEY = 'yorin.searchShowLibrary';
const FRESH_MS = 5 * 60_000;

/**
 * One global search shared by the ⌘K palette and the Search page: your library (manga and media) at once,
 * then every enabled anime / Movies & TV provider and every installed manga source as they answer. The last
 * query's results are kept for a few minutes so "See all" and the Search page reuse them.
 */
class GlobalSearch {
  query = $state('');
  libraryHits = $state<Extract<SearchHit, { type: 'library' }>[]>([]);
  mediaRows = $state<MediaHomeRow[]>([]);
  sourceRows = $state<SourceRow[]>([]);
  /** Providers still answering (media modes + manga sources). */
  pending = $state(0);
  mediaError = $state<string | null>(null);
  history = $state<string[]>(load());
  /** "In your library" results shown (Search page and ⌘K); remembered. */
  showLibrary = $state(loadShowLibrary());
  /** The scope of the results held now (a section's search, or `all`). */
  scope = $state<SearchScope>('all');
  #gen = 0;
  #libGen = 0;
  #at = 0;
  #ranFor = '';

  /** Enabled modes, narrowed to `scope` (the held results' scope by default). */
  enabled(scope: SearchScope = this.scope): Record<SearchType, boolean> {
    const m = settings.value.enabledModes;
    return scopedTypes(scope, { movie: m.movies, tv: m.movies, anime: m.anime, manga: m.manga });
  }

  sections(limit?: number): SearchSection[] {
    return groupResults({
      library: this.libraryHits,
      media: this.mediaRows,
      manga: this.sourceRows.map((r) => r.items),
      enabled: this.enabled(),
      limit,
      showLibrary: this.showLibrary,
    });
  }

  setShowLibrary(on: boolean) {
    this.showLibrary = on;
    try {
      localStorage.setItem(SHOW_LIBRARY_KEY, on ? '1' : '0');
    } catch {
      // Storage off: the choice lasts until restart.
    }
  }

  get searching() {
    return this.pending > 0;
  }

  /** Library matches only (instant; the palette shows them while it waits to search online). */
  async searchLibrary(q: string, scope: SearchScope = 'all') {
    const term = q.trim();
    const gen = ++this.#libGen;
    this.scope = scope;
    if (!term) {
      this.libraryHits = [];
      return;
    }
    const en = this.enabled(scope);
    const hits: Extract<SearchHit, { type: 'library' }>[] = [];
    if (en.manga) {
      const ids = await api.searchLibrary(term).catch(() => [] as number[]);
      const lower = term.toLowerCase();
      for (const e of inSearchOrder(library.entries, ids, (e) => e.title.toLowerCase().includes(lower)).slice(
        0,
        20,
      ))
        hits.push({
          type: 'library',
          key: `lib:manga:${e.id}`,
          kind: 'manga',
          title: libraryTitle(e.title, 'manga'),
          thumb: e.thumbnailUrl,
          caption: e.author ?? e.sourceName,
          href: mangaHref(e.id),
        });
    }
    const media = [...(en.anime ? mediaLibrary.anime : []), ...(en.movie ? mediaLibrary.movies : [])]
      .map((e) => ({ e, s: fuzzyScore(term, e.title) }))
      .filter((x): x is { e: (typeof x)['e']; s: number } => x.s !== null && x.s >= 300)
      .sort((a, b) => b.s - a.s)
      .slice(0, 20);
    for (const { e } of media)
      hits.push({
        type: 'library',
        key: `lib:${e.kind}:${e.id}`,
        kind: e.kind,
        title: e.title,
        thumb: e.thumbnailUrl,
        caption: [e.kind === 'anime' ? 'Anime' : e.kind === 'tv' ? 'TV' : 'Movie', e.year]
          .filter(Boolean)
          .join(' · '),
        href: mediaHref(e.kind, e.id),
      });
    if (gen === this.#libGen) this.libraryHits = hits;
  }

  /** Library and every online provider. Re-running the same query within a few minutes reuses the answer. */
  async run(q: string, opts: { force?: boolean; scope?: SearchScope } = {}) {
    const term = q.trim();
    const scope = opts.scope ?? 'all';
    const key = `${scope}:${term}`;
    if (!opts.force && key === this.#ranFor && Date.now() - this.#at < FRESH_MS) return;
    const gen = ++this.#gen;
    this.query = term;
    this.scope = scope;
    this.#ranFor = key;
    this.#at = Date.now();
    this.mediaRows = [];
    this.sourceRows = [];
    this.mediaError = null;
    this.pending = 0;
    void this.searchLibrary(term, scope);
    if (!term) return;
    const en = this.enabled(scope);
    const modes = [...(en.anime ? (['anime'] as const) : []), ...(en.movie ? (['movies'] as const) : [])];
    this.pending += modes.length;
    const media = modes.map((mode) =>
      mediaApi
        .searchAll(mode, term)
        .then((rows) => {
          if (gen === this.#gen) this.mediaRows = [...this.mediaRows, ...rows];
        })
        .catch((e) => {
          if (gen === this.#gen) this.mediaError = String((e as { message?: string })?.message ?? e);
        })
        .finally(() => gen === this.#gen && this.pending--),
    );
    let manga: Promise<unknown>[] = [];
    if (en.manga) {
      const list = (sources.loaded ? sources.list : await sources.load()).filter((s) => !s.isLocal);
      if (gen !== this.#gen) return;
      this.sourceRows = list.map((source) => ({ source, state: 'loading', items: [], error: null }));
      this.pending += list.length;
      manga = list.map((s, i) => this.runSource(s, i, term, gen));
    }
    await Promise.all([...media, ...manga]);
  }

  /** One manga source again (after a Cloudflare check). */
  retrySource(i: number) {
    const r = this.sourceRows[i];
    if (!r) return;
    this.sourceRows[i] = { ...r, state: 'loading', error: null };
    this.pending++;
    void this.runSource(r.source, i, this.query, this.#gen);
  }

  private async runSource(s: SourceInfo, i: number, term: string, gen: number) {
    try {
      const res = await api.search(s.id, 1, term, null);
      if (gen !== this.#gen) return;
      this.sourceRows[i] = { source: s, state: 'done', items: res.mangas.slice(0, 24), error: null };
    } catch (e) {
      if (gen !== this.#gen) return;
      this.sourceRows[i] = { source: s, state: 'error', items: [], error: e };
    } finally {
      if (gen === this.#gen) this.pending--;
    }
  }

  remember(q: string) {
    this.history = addQuery(this.history, q);
    save(this.history);
  }

  forget(q: string) {
    this.history = removeQuery(this.history, q);
    save(this.history);
  }

  clearHistory() {
    this.history = [];
    save([]);
  }
}

function load(): string[] {
  try {
    return parseHistory(localStorage.getItem(HISTORY_KEY));
  } catch {
    return [];
  }
}

function loadShowLibrary(): boolean {
  try {
    return localStorage.getItem(SHOW_LIBRARY_KEY) !== '0';
  } catch {
    return true;
  }
}

function save(list: string[]) {
  try {
    localStorage.setItem(HISTORY_KEY, JSON.stringify(list));
  } catch {
    // Private mode or storage off: history just doesn't persist.
  }
}

export const globalSearch = new GlobalSearch();
