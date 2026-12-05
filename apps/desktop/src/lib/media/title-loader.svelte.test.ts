import { describe, expect, it } from 'vitest';
import { TitleLoader } from './title-loader.svelte';
import type { Episode, MediaDetails } from './types';

const ep = (n: number) => ({ id: n, number: n }) as unknown as Episode;
const range = (n: number) => Array.from({ length: n }, (_, i) => ep(i + 1));

function deferred<T>() {
  let resolve!: (v: T) => void;
  let reject!: (e: unknown) => void;
  const promise = new Promise<T>((res, rej) => {
    resolve = res;
    reject = rej;
  });
  return { promise, resolve, reject };
}

const tick = () => new Promise((r) => setTimeout(r, 0));

/** An in-memory backend: rows by id, with `refresh` scripted per call. */
class FakeApi {
  rows = new Map<number, { initialized: boolean; episodes: Episode[]; metaStale?: boolean }>();
  refreshes: number[] = [];
  next: Array<() => Promise<number>> = [];
  episodeGate: Promise<void> | null = null;

  async details(id: number) {
    const r = this.rows.get(id)!;
    return {
      id,
      title: `T${id}`,
      initialized: r.initialized,
      metaStale: r.metaStale ?? false,
    } as unknown as MediaDetails;
  }
  async episodes(id: number) {
    const snapshot = [...this.rows.get(id)!.episodes];
    if (this.episodeGate) await this.episodeGate;
    return snapshot;
  }
  refresh(id: number) {
    this.refreshes.push(id);
    const step = this.next.shift();
    return step ? step() : Promise.resolve(0);
  }
}

describe('show page loader', () => {
  it('fetches a title stored before cast photos, logos and season art once, quietly', async () => {
    const api = new FakeApi();
    api.rows.set(1, { initialized: true, episodes: range(3), metaStale: true });
    api.next.push(async () => {
      api.rows.set(1, { initialized: true, episodes: range(3), metaStale: false });
      return 0;
    });
    const loader = new TitleLoader(api);
    await loader.show(1);
    await tick();
    await tick();
    expect(api.refreshes).toEqual([1]);
    expect(loader.details?.metaStale).toBe(false);
    await loader.load(true);
    expect(api.refreshes).toEqual([1]);
  });

  it('fetches an unfetched title even when sync already gave it a few episodes', async () => {
    // E1 and E6 come from another device's watch state (sync), so a non-empty list doesn't mean "fetched".
    const api = new FakeApi();
    api.rows.set(1, { initialized: false, episodes: [ep(1), ep(6)] });
    const gate = deferred<number>();
    api.next.push(() => gate.promise);
    const loader = new TitleLoader(api);
    await loader.show(1);
    expect(loader.episodes.map((e) => e.number)).toEqual([1, 6]);
    expect(loader.refreshing).toBe(true);
    api.rows.set(1, { initialized: true, episodes: range(25) });
    gate.resolve(23);
    await tick();
    await tick();
    expect(loader.refreshing).toBe(false);
    expect(loader.episodes).toHaveLength(25);
    expect(api.refreshes).toEqual([1]);
  });

  it('retries once when sync adds episodes after a failed first fetch, and reports the failure', async () => {
    // The reported bug: the first fetch failed silently, sync then added E1 and E6, and the quiet reload settled for
    // those two until the app restarted.
    const api = new FakeApi();
    api.rows.set(1, { initialized: false, episodes: [] });
    api.next.push(() => Promise.reject(new Error('TestMedia is busy')));
    const loader = new TitleLoader(api, (e) => (e as Error).message);
    await loader.show(1);
    await tick();
    expect(loader.fetchError).toBe('TestMedia is busy');
    expect(loader.refreshing).toBe(false);

    // Sync adds E1 and E6 and fires media-changed: a quiet load fetches again instead of settling for two.
    api.rows.set(1, { initialized: false, episodes: [ep(1), ep(6)] });
    api.next.push(async () => {
      api.rows.set(1, { initialized: true, episodes: range(25) });
      return 23;
    });
    await loader.load(true);
    await tick();
    await tick();
    expect(loader.episodes).toHaveLength(25);
    expect(loader.fetchError).toBeNull();
    expect(api.refreshes).toEqual([1, 1]);

    // Bounded: a title that keeps failing doesn't loop on every change event.
    api.rows.set(1, { initialized: false, episodes: [] });
    await loader.load(true);
    await tick();
    expect(api.refreshes).toEqual([1, 1]);
  });

  it("doesn't let another title's running fetch block this one", async () => {
    const api = new FakeApi();
    api.rows.set(1, { initialized: false, episodes: [] });
    api.rows.set(2, { initialized: false, episodes: [ep(1), ep(6)] });
    const first = deferred<number>();
    api.next.push(() => first.promise);
    api.next.push(async () => {
      api.rows.set(2, { initialized: true, episodes: range(25) });
      return 23;
    });
    const loader = new TitleLoader(api);
    await loader.show(1);
    expect(loader.refreshing).toBe(true);
    await loader.show(2);
    await tick();
    await tick();
    expect(api.refreshes).toEqual([1, 2]);
    expect(loader.episodes).toHaveLength(25);
    // Title 1's fetch finishing later doesn't touch title 2's page.
    api.rows.set(1, { initialized: true, episodes: range(3) });
    first.resolve(3);
    await tick();
    await tick();
    expect(loader.id).toBe(2);
    expect(loader.episodes).toHaveLength(25);
  });

  it('drops a load that resolves after a newer one', async () => {
    const api = new FakeApi();
    api.rows.set(1, { initialized: true, episodes: [ep(1), ep(6)] });
    const loader = new TitleLoader(api);
    await loader.show(1);
    const gate = deferred<void>();
    api.episodeGate = gate.promise;
    const stale = loader.load(true);
    api.episodeGate = null;
    api.rows.set(1, { initialized: true, episodes: range(25) });
    await loader.load(true);
    expect(loader.episodes).toHaveLength(25);
    gate.resolve();
    await stale;
    expect(loader.episodes).toHaveLength(25);
  });

  it('keeps the old behaviour for a fetched title with no episodes: one fetch on open, none on quiet loads', async () => {
    const api = new FakeApi();
    api.rows.set(1, { initialized: true, episodes: [] });
    const loader = new TitleLoader(api);
    await loader.show(1);
    await tick();
    expect(api.refreshes).toEqual([1]);
    await loader.load(true);
    await tick();
    expect(api.refreshes).toEqual([1]);
  });

  it('a manual refresh throws its error and returns null while a fetch is running', async () => {
    const api = new FakeApi();
    api.rows.set(1, { initialized: true, episodes: range(2) });
    const loader = new TitleLoader(api);
    await loader.show(1);
    api.next.push(() => Promise.reject(new Error('offline')));
    await expect(loader.refresh()).rejects.toThrow('offline');
    expect(loader.fetchError).toBeNull();
    const gate = deferred<number>();
    api.next.push(() => gate.promise);
    const running = loader.refresh();
    expect(await loader.refresh()).toBeNull();
    gate.resolve(0);
    expect(await running).toBe(0);
  });
});
