import { sameLanguage } from '$lib/media/languages';
import type { Track } from './types';

/**
 * Quick play memory, per title (a show's episodes share it): the subtitle (a track by language and title, an
 * external one such as OpenSubtitles, or Off), the audio track and the subtitle delay the user chose last. The next
 * play of the title, the next episode included, starts with them. The stream itself is remembered by the core
 * (`desktop_media_pref.release`).
 */
export type SubtitleChoice =
  { off: true } | { off?: false; lang: string | null; title: string | null; external: boolean };
export type AudioChoice = { lang: string | null; title: string | null };
export type TitleMemory = { sub?: SubtitleChoice; audio?: AudioChoice; subDelay?: number; at: number };

const KEY = 'yorin.playMemory.v1';
const LIMIT = 400;

const norm = (s: string | null | undefined) => (s ?? '').trim().toLowerCase();
/** `eng`/`en`/`en-US`/"English" read as the same language. */
const sameLang = (a: string | null | undefined, b: string | null | undefined) => sameLanguage(a, b);

export function subtitleChoice(track: Track | null | undefined): SubtitleChoice {
  if (!track) return { off: true };
  return { lang: track.lang ?? null, title: track.title ?? null, external: track.external };
}

export function audioChoice(track: Track): AudioChoice {
  return { lang: track.lang ?? null, title: track.title ?? null };
}

/**
 * The subtitle track for a remembered choice: `null` for Off, a track id, or `undefined` when nothing matches (yet:
 * external subtitles join the list a moment after the file loads). Language and title first, then the language
 * (the same kind, built-in or external, first).
 */
export function pickSubtitle(tracks: Track[], choice: SubtitleChoice | undefined): number | null | undefined {
  if (!choice) return undefined;
  if (choice.off) return null;
  const subs = tracks.filter((t) => t.type === 'sub');
  const exact = subs.find((t) => sameLang(t.lang, choice.lang) && norm(t.title) === norm(choice.title));
  if (exact) return exact.id;
  if (!choice.lang) {
    const titled = choice.title ? subs.find((t) => norm(t.title) === norm(choice.title)) : undefined;
    return titled?.id;
  }
  const byLang = subs.filter((t) => sameLang(t.lang, choice.lang));
  return (byLang.find((t) => t.external === choice.external) ?? byLang[0])?.id;
}

/** The audio track for a remembered choice: language and title, then the language. */
export function pickRememberedAudio(tracks: Track[], choice: AudioChoice | undefined): number | undefined {
  if (!choice) return undefined;
  const audio = tracks.filter((t) => t.type === 'audio');
  const exact = audio.find((t) => sameLang(t.lang, choice.lang) && norm(t.title) === norm(choice.title));
  if (exact) return exact.id;
  return choice.lang ? audio.find((t) => sameLang(t.lang, choice.lang))?.id : undefined;
}

class PlayMemory {
  #map = new Map<number, TitleMemory>();
  #loaded = false;

  #load() {
    if (this.#loaded) return;
    this.#loaded = true;
    try {
      const raw = globalThis.localStorage?.getItem(KEY);
      if (raw)
        for (const [k, v] of Object.entries(JSON.parse(raw) as Record<string, TitleMemory>))
          this.#map.set(Number(k), v);
    } catch {
      /* private mode or bad JSON: start empty */
    }
  }

  get(mediaId: number): TitleMemory | undefined {
    this.#load();
    return this.#map.get(mediaId);
  }

  update(mediaId: number, change: Partial<Omit<TitleMemory, 'at'>>) {
    this.#load();
    this.#map.set(mediaId, { ...this.#map.get(mediaId), ...change, at: Date.now() });
    try {
      const entries = [...this.#map.entries()].sort((a, b) => b[1].at - a[1].at).slice(0, LIMIT);
      globalThis.localStorage?.setItem(KEY, JSON.stringify(Object.fromEntries(entries)));
    } catch {
      /* storage full or unavailable */
    }
  }
}

export const playMemory = new PlayMemory();
