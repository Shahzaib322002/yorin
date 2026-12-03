import type { ModeId } from '$lib/ds/tokens/tokens.ts';
import type { Kind } from '$lib/types/title';

/** Sidebar sections (plan §1.2), in order. `Mod+1…7` jumps to them. */
export const sections = [
  { id: 'home', label: 'Home', href: '/', icon: 'home' },
  { id: 'library', label: 'Library', href: '/library', icon: 'library' },
  { id: 'discover', label: 'Discover', href: '/discover', icon: 'discover' },
  { id: 'search', label: 'Search', href: '/search', icon: 'search' },
  { id: 'updates', label: 'Updates', href: '/updates', icon: 'updates' },
  { id: 'downloads', label: 'Downloads', href: '/downloads', icon: 'downloads' },
] as const;

/** Second-level destinations drawn under their parent in the sidebar (plan §1.2); History shows in manga mode only. */
export const subsections = [
  { id: 'history', parent: 'home', label: 'History', href: '/history', icon: 'history', shortcut: 'Mod+Y' },
  { id: 'tracking', parent: 'home', label: 'Tracking', href: '/tracking', icon: 'list-checks', shortcut: '' },
  { id: 'sources', parent: 'library', label: 'Sources', href: '/sources', icon: 'puzzle', shortcut: '' },
] as const;

export type SectionId =
  (typeof sections)[number]['id'] | (typeof subsections)[number]['id'] | 'settings' | 'friends';

export const modes: { id: ModeId; label: string; short: string; verb: string; noun: string }[] = [
  { id: 'manga', label: 'Manga', short: 'Manga', verb: 'Reading', noun: 'chapters' },
  { id: 'anime', label: 'Anime', short: 'Anime', verb: 'Watching', noun: 'episodes' },
  { id: 'movies', label: 'Movies & TV', short: 'Movies & TV', verb: 'Watching', noun: 'episodes' },
];

export function modeInfo(id: ModeId) {
  return modes.find((m) => m.id === id)!;
}

export function titleHref(kind: Kind, id: string): string {
  return `/title/${kind}/${id}`;
}

export function sectionFor(pathname: string): SectionId | null {
  if (pathname === '/') return 'home';
  if (pathname.startsWith('/settings')) return 'settings';
  if (pathname.startsWith('/friends')) return 'friends';
  if (pathname.startsWith('/title') || pathname.startsWith('/manga')) return 'library';
  const sub = subsections.find((s) => pathname.startsWith(s.href));
  if (sub) return sub.id;
  return sections.find((s) => s.href !== '/' && pathname.startsWith(s.href))?.id ?? null;
}

/** Pages that show one mode's item (a title, a manga, a source's catalogue) and make no sense after a switch. */
export function leavesOnModeSwitch(pathname: string): boolean {
  return /^\/(title|manga)\//.test(pathname) || /^\/sources\/[^/]+/.test(pathname);
}
