import type { Activity, Friend, SharedKind } from './types';

/**
 * A remote image (a friend's avatar, a shared cover) through the app's image route: the CSP allows no remote
 * hosts. In the browser build the URL is used as is.
 */
export function remoteImg(url: string | null | undefined, tauri: boolean, windows: boolean): string | null {
  if (!url) return null;
  if (!tauri || !/^https?:\/\//.test(url)) return url;
  return `${windows ? 'http://yorin.localhost/' : 'yorin://localhost/'}img?u=${encodeURIComponent(url)}`;
}

/** "just now", "5 min ago", "3 h ago", "2 d ago", then the date. */
export function ago(ms: number | null | undefined, now = Date.now()): string {
  if (!ms) return 'never';
  const min = Math.round((now - ms) / 60000);
  if (min < 1) return 'just now';
  if (min < 60) return `${min} min ago`;
  if (min < 60 * 24) return `${Math.round(min / 60)} h ago`;
  if (min < 60 * 24 * 7) return `${Math.round(min / 60 / 24)} d ago`;
  return new Date(ms).toLocaleDateString();
}

/** `ABCD2345` → `ABCD 2345` for reading aloud; input is compared without spaces. */
export function prettyCode(code: string): string {
  const c = code.replace(/\s/g, '').toUpperCase();
  return c.length === 8 ? `${c.slice(0, 4)} ${c.slice(4)}` : c;
}

/** What someone typed as a friend code: letters and digits only, upper case, at most 8. */
export function normaliseCode(input: string): string {
  return input
    .replace(/[^a-z0-9]/gi, '')
    .toUpperCase()
    .slice(0, 8);
}

export function platformLabel(p: string): string {
  return { ios: 'iPhone or iPad', android: 'Android', tv: 'TV', desktop: 'Computer' }[p] ?? p;
}

export function platformIcon(p: string): string {
  return p === 'desktop' ? 'monitor' : p === 'tv' ? 'tv' : 'phone';
}

export function kindLabel(kind: SharedKind | string | null | undefined): string {
  return { manga: 'Manga', anime: 'Anime', movie: 'Movie', tv: 'TV show' }[kind ?? ''] ?? 'Title';
}

/** Poster kinds (`Poster` colours by kind). */
export function posterKind(kind: string | null | undefined): 'manga' | 'anime' | 'movie' | 'tv' {
  return kind === 'anime' || kind === 'movie' || kind === 'tv' ? kind : 'manga';
}

/** "finished Berserk", "added Severance". */
export function activityVerb(a: Activity): string {
  return { added: 'added', finished: 'finished', started: 'started', rated: 'rated' }[a.kind] ?? a.kind;
}

/** Names by user id: friends, plus "You". */
export function names(friends: Friend[], me: string | null): Map<string, string> {
  const m = new Map(friends.map((f) => [f.userId, f.displayName || 'A friend']));
  if (me) m.set(me, 'You');
  return m;
}

export function initials(name: string): string {
  const parts = name.trim().split(/\s+/).filter(Boolean);
  return (parts.length > 1 ? parts[0]![0]! + parts[1]![0]! : (parts[0] ?? '?').slice(0, 2)).toUpperCase();
}
