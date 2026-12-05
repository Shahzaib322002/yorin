import { api, errorText } from '$lib/api';
import type { Category, LibraryEntry, LibraryUpdateProgress, SourceInfo } from '$lib/api/types';
import { settings } from '$lib/settings/settings.svelte';
import { ui } from '$lib/stores/ui.svelte';
import { downloads } from '$lib/downloads/store.svelte';
import { libraryDefaults, type LibraryPrefs } from './library';
import type { SmartContext } from './smart';
import { plural } from './format';

/**
 * Shared manga state: the library (entries + categories), installed sources, the library update job and
 * which backup sheet is open. Loaded once, refreshed whenever the core says library data changed.
 */
class LibraryStore {
  entries = $state<LibraryEntry[]>([]);
  categories = $state<Category[]>([]);
  loaded = $state(false);
  error = $state<string | null>(null);
  #started = false;
  #pending: Promise<void> | null = null;

  init() {
    if (this.#started || typeof window === 'undefined') return;
    this.#started = true;
    void this.load();
    void api.onLibraryChanged(() => void this.load());
  }

  load(): Promise<void> {
    // Coalesce bursts of change events into one reload.
    this.#pending ??= (async () => {
      try {
        const [entries, categories] = await Promise.all([api.library(), api.categories()]);
        this.entries = entries;
        this.categories = categories;
        this.error = null;
      } catch (e) {
        this.error = errorText(e);
      } finally {
        this.loaded = true;
        this.#pending = null;
      }
    })();
    return this.#pending;
  }

  byId(id: number): LibraryEntry | undefined {
    return this.entries.find((e) => e.id === id);
  }
}

export const library = new LibraryStore();

class SourcesStore {
  list = $state<SourceInfo[]>([]);
  loaded = $state(false);

  async load() {
    try {
      this.list = await api.sources();
    } catch (e) {
      console.warn('sources:', e);
    }
    this.loaded = true;
    return this.list;
  }
}

export const sources = new SourcesStore();

class UpdateJob {
  progress = $state<LibraryUpdateProgress | null>(null);
  #started = false;

  get running() {
    return !!this.progress?.running;
  }

  init() {
    if (this.#started || typeof window === 'undefined') return;
    this.#started = true;
    void api.libraryUpdateStatus().then((p) => (this.progress ??= p));
    void api.onLibraryUpdate((p) => {
      const finished = this.progress?.running && !p.running;
      this.progress = p;
      if (finished) {
        ui.toast({
          title: p.newChapters ? `${plural(p.newChapters, 'new chapter')}` : 'Your library is up to date',
          detail: p.errors.length ? `${plural(p.errors.length, 'title')} couldn't be checked` : undefined,
          tone: p.errors.length ? 'default' : 'success',
        });
      }
    });
  }

  /** Checks the titles that are due (Settings › Library › Global update); `everything` checks them all. */
  async start(categoryId: number | null = null, everything = false) {
    this.init();
    if (this.running) return;
    try {
      await api.startLibraryUpdate(categoryId, everything);
    } catch (e) {
      ui.toast({ title: 'The update could not start', detail: errorText(e), tone: 'danger' });
    }
  }
}

export const updateJob = new UpdateJob();

class BackupUi {
  /** The backup being previewed in the restore sheet. */
  restorePath = $state<string | null>(null);
  restoreOpen = $state(false);
  createOpen = $state(false);

  /** Opens the restore sheet for a path, or asks for a file first. */
  async openRestore(path?: string) {
    const p = path ?? (await api.pickFile('Restore from backup', ['tachibk', 'gz']));
    if (!p) return;
    this.restorePath = p;
    this.restoreOpen = true;
  }

  openCreate() {
    this.createOpen = true;
  }
}

export const backupUi = new BackupUi();

/** The persisted library preferences, and a setter that patches them. */
export function libraryPrefs(): LibraryPrefs {
  return settings.value.library ?? libraryDefaults;
}

export function setLibraryPrefs(patch: Partial<LibraryPrefs>) {
  settings.set('library', { ...$state.snapshot(settings.value.library), ...patch });
}

/** What smart category rules check besides the title: now, finished chapter downloads and category names. */
export function smartContext(): SmartContext {
  return {
    now: Date.now(),
    // eslint-disable-next-line svelte/prefer-svelte-reactivity -- a fresh snapshot per call, never mutated.
    downloadedIds: new Set(
      downloads.items.filter((d) => d.kind === 'chapter' && d.state === 'done').map((d) => d.ownerId),
    ),
    // eslint-disable-next-line svelte/prefer-svelte-reactivity -- a fresh snapshot per call, never mutated.
    categoryNames: new Map(library.categories.map((c) => [c.id, c.name])),
  };
}

/** Opens the reader at a chapter. */
export function readerHref(mangaId: number, chapterId: number): string {
  return `/reader?manga=${mangaId}&chapter=${chapterId}`;
}

export function mangaHref(id: number): string {
  return `/manga/${id}`;
}
