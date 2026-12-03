/** What a placeholder is tinted for: a mode or a media kind. */
export type PosterKind = 'manga' | 'anime' | 'tv' | 'movie' | 'movies' | 'person' | 'source';

/** Per-kind accents (iOS `MediaKind` colours); manga follows the theme accent. */
export const posterAccent: Record<PosterKind, string> = {
  manga: 'var(--color-primary)',
  anime: '#FF2D55',
  tv: '#AF52DE',
  movie: '#E5B045',
  movies: '#E5B045',
  person: 'var(--color-text-3)',
  source: 'var(--color-primary)',
};

export const posterIcon: Record<PosterKind, string> = {
  manga: 'manga',
  anime: 'anime',
  tv: 'movies',
  movie: 'film',
  movies: 'movies',
  person: 'user',
  source: 'puzzle',
};

/** Up to two initials from a title ("Sousou no Frieren" → "SF", "86" → "86"); empty without letters or digits. */
export function initials(title: string | null | undefined): string {
  const words = (title ?? '')
    .replace(/[([{].*?[)\]}]/g, ' ')
    .split(/[\s\-–—:·/_,!?]+/)
    .filter((w) => /[\p{L}\p{N}]/u.test(w));
  const skip = new Set(['the', 'a', 'an', 'no', 'of', 'wa', 'ga', 'to']);
  const main = words.filter((w) => !skip.has(w.toLowerCase()));
  const picked = main.length ? main : words;
  const first = picked[0];
  if (!first) return '';
  // Numbers read as themselves ("86"); CJK titles as one character.
  if (/^\p{N}+$/u.test(first)) return first.slice(0, 3);
  const lead = (w: string) => w.match(/[\p{L}\p{N}]/u)?.[0] ?? '';
  if (/[\p{Script=Han}\p{Script=Hiragana}\p{Script=Katakana}\p{Script=Hangul}]/u.test(lead(first)))
    return lead(first);
  return picked.slice(0, 2).map(lead).join('').toUpperCase();
}

/** True when a URL could be an image at all (empty strings and "null" never are). */
export function usableSrc(src: string | null | undefined): src is string {
  if (!src) return false;
  const s = src.trim();
  return s !== '' && s !== 'null' && s !== 'undefined';
}
