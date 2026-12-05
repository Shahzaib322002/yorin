import { SvelteMap } from 'svelte/reactivity';
import { isApiError } from '$lib/api/errors';
import type { LibraryServer, ServerHealth } from './library-sources';
import { serversApi, type ServersApi } from './servers';

/** How long a server's counts stay fresh before the Library asks again (one request per server). */
export const HEALTH_TTL_MS = 5 * 60_000;

/** A failed request that means "can't reach" (no answer at all), not an answer the server gave. */
export function unreachable(e: unknown): boolean {
  return isApiError(e) && (e.kind === 'Network' || e.kind === 'Timeout');
}

/**
 * What the last request to each server said (the Library's status lines): the strip asks a media server for its
 * counts at most every `HEALTH_TTL_MS`; the server and share pages report their own requests, so "Can't reach"
 * follows the last real failure. Kept for the app session only.
 */
export class ServerHealthStore {
  #map = new SvelteMap<string, ServerHealth & { at: number }>();
  // eslint-disable-next-line svelte/prefer-svelte-reactivity -- requests in flight, never rendered.
  #asking = new Set<string>();

  constructor(
    private api: Pick<ServersApi, 'status'>,
    private now = () => Date.now(),
  ) {}

  get(sourceId: string): ServerHealth | undefined {
    return this.#map.get(sourceId);
  }

  /** A request to the server answered (`true`) or never reached it (`false`); counts stay as they were. */
  report(sourceId: string, reachable: boolean) {
    const old = this.#map.get(sourceId);
    if (old?.reachable === reachable) return;
    this.#map.set(sourceId, { ...old, reachable, at: old?.at ?? 0 });
  }

  /** Reports a failure's meaning: only a network error or a timeout marks the server unreachable. */
  failed(sourceId: string, e: unknown) {
    if (unreachable(e)) this.report(sourceId, false);
  }

  /** Asks a signed-in media server for its counts unless a fresh answer is known (shares have none). */
  async refresh(s: LibraryServer) {
    if (s.share || !s.signedIn || this.#asking.has(s.sourceId)) return;
    const old = this.#map.get(s.sourceId);
    if (old && old.reachable && this.now() - old.at < HEALTH_TTL_MS) return;
    this.#asking.add(s.sourceId);
    try {
      const st = await this.api.status(s.sourceId);
      this.#map.set(s.sourceId, {
        reachable: st.reachable,
        movies: st.movies,
        shows: st.shows,
        at: this.now(),
      });
    } catch (e) {
      if (unreachable(e)) this.#map.set(s.sourceId, { ...old, reachable: false, at: this.now() });
    } finally {
      this.#asking.delete(s.sourceId);
    }
  }
}

export const serverHealth = new ServerHealthStore(serversApi);
