import { SvelteMap } from 'svelte/reactivity';
import { availableLanguages } from './streams';
import type { StreamOption } from './types';
import type { StreamTrait } from '$lib/player/p2p-continuity';

const KEY = 'yorin.streamLanguages.v1';
const LIMIT = 400;

type Entry = { langs: string[]; at: number; trait?: StreamTrait };

/**
 * "Available in: EN · ES · IT" on title and episode pages: the audio languages the last stream list named, kept
 * per title and per episode (local storage, newest 400). Known only after streams were asked for once.
 */
class StreamMemory {
  #map = new SvelteMap<string, Entry>();

  constructor() {
    try {
      const raw = globalThis.localStorage?.getItem(KEY);
      if (raw)
        for (const [k, v] of Object.entries(JSON.parse(raw) as Record<string, Entry>)) this.#map.set(k, v);
    } catch {
      /* private mode or bad JSON: start empty */
    }
  }

  /** Records what a stream list (or a session's streams) said for an episode of a title. */
  record(mediaId: number, episodeId: number, streams: StreamOption[]) {
    const langs = availableLanguages(streams);
    if (!langs.length) return;
    const at = Date.now();
    this.#map.set(`e${episodeId}`, { langs, at });
    const prev = this.#map.get(`m${mediaId}`)?.langs ?? [];
    this.#map.set(`m${mediaId}`, { langs: [...new Set([...langs, ...prev])], at });
    this.#save();
  }

  /** A stream of this title played or was chosen from the list. */
  markPicked(mediaId: number) {
    this.#map.set(`p${mediaId}`, { langs: [], at: Date.now() });
    this.#save();
  }

  /** The stream that last played for this title (its add-on, kind, resolution…): "Continue with" starts near it. */
  rememberTrait(mediaId: number, trait: StreamTrait) {
    this.#map.set(`t${mediaId}`, { langs: [], at: Date.now(), trait });
    this.#save();
  }

  lastTrait(mediaId: number): StreamTrait | null {
    return this.#map.get(`t${mediaId}`)?.trait ?? null;
  }

  picked(mediaId: number): boolean {
    return this.#map.has(`p${mediaId}`);
  }

  title(mediaId: number): string[] {
    return this.#map.get(`m${mediaId}`)?.langs ?? [];
  }

  episode(episodeId: number): string[] {
    return this.#map.get(`e${episodeId}`)?.langs ?? [];
  }

  #save() {
    try {
      const entries = [...this.#map.entries()].sort((a, b) => b[1].at - a[1].at).slice(0, LIMIT);
      globalThis.localStorage?.setItem(KEY, JSON.stringify(Object.fromEntries(entries)));
    } catch {
      /* storage full or unavailable */
    }
  }
}

export const streamMemory = new StreamMemory();
