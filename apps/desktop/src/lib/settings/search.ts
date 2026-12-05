import type { SettingsPageId } from '$lib/commands';
import { fuzzyScore } from '$lib/palette/fuzzy';

/**
 * What each settings page holds, for "Find a setting": the page names alone found nothing for "torrent" or
 * "subtitles". A term can point at an anchor on its page.
 */
const terms: Record<SettingsPageId, (string | [string, string])[]> = {
  general: [
    'Language',
    'App language',
    'Check for updates',
    'Modes',
    'Manga',
    'Anime',
    'Movies & TV',
    'Tray',
    'Startup',
  ],
  appearance: [
    'Theme',
    'Dark mode',
    'Light mode',
    'Pure black',
    'OLED',
    'Translucent sidebar',
    'Mica',
    'Accent colour',
    'Text size',
    'Font size',
    'Density',
    'Cover size',
    'Grid',
    'Reduce motion',
    'Animations',
  ],
  library: [
    ['Categories', 'categories'],
    ['Edit categories', 'categories'],
    ['Smart categories', 'categories'],
    ['New smart category', 'categories'],
    ['Binge-ready', 'categories'],
    ['Stalled', 'categories'],
    ['Show in library', 'categories'],
    ['Hide Default when smart categories cover it', 'categories'],
    ['Default category', 'categories'],
    ['Category layout', 'categories'],
    ['Sections', 'categories'],
    ['Title only', 'categories'],
    ['Anime categories', 'categories'],
    ['Movies & TV categories', 'categories'],
    ['Anime smart categories', 'categories'],
    'Update library',
    'Global update',
    'Smart update',
    'Refresh metadata',
    'Skip completed',
    'Skip unread',
    'English titles',
  ],
  reader: [
    'Reading mode',
    'Long strip',
    'Webtoon',
    'Paged',
    'Page layout',
    'Double page',
    'Reading direction',
    'Right to left',
    'Zoom',
    'Fit',
    'Background colour',
  ],
  player: [
    'Video player',
    'Subtitles',
    'Audio language',
    'Sub',
    'Dub',
    'Quality',
    'Autoplay',
    'Next episode',
    'Skip intro',
    'Playback speed',
    'Sound output',
    'Streams',
    'When I press Play',
    'Where to watch',
    'Continue with last source',
    'Last source',
    'Always ask',
    'Ask where to watch',
    'Play the best stream',
    'Stremio add-ons',
    ['Debrid', 'torbox'],
    ['TorBox', 'torbox'],
    ['API key', 'torbox'],
    ['Torrent streaming', 'torrents'],
    ['Torrents', 'torrents'],
    ['P2P', 'torrents'],
    ['Magnet links', 'torrents'],
    ['VPN', 'torrents'],
    ['Torrent cache', 'torrents'],
  ],
  tracking: ['Trackers', 'AniList', 'MyAnimeList', 'MAL', 'Trakt', 'Simkl', 'Sync progress to trackers'],
  downloads: ['Download folder', 'Storage', 'Offline', 'Delete after reading', 'Concurrent downloads'],
  notifications: ['New chapters', 'New episodes', 'Alerts'],
  account: [
    'Yorin account',
    'Sign in',
    'Log in',
    'Sync',
    'Friends',
    'QR code',
    'Devices',
    'Invite code',
    'Waitlist',
    'Beta',
  ],
  sync: ['Backup', 'Restore', 'Export', 'Import', 'Mihon backup', 'Tachiyomi backup', 'Automatic backups'],
  keyboard: ['Shortcuts', 'Hotkeys', 'Keys'],
  advanced: ['Cache', 'Clear cache', 'Logs', 'Debug'],
  about: [
    'Version',
    'Software update',
    'Update channel',
    'Test builds',
    "What's new",
    'Welcome screens',
    'Discord',
    'GitHub',
    'Licences',
    'Acknowledgements',
    'Reset all settings',
  ],
};

export type SettingsHit = {
  id: SettingsPageId;
  label: string;
  match: string | null;
  anchor: string | null;
  score: number;
};

/** Pages matching `query` by their name or anything on them, best first; `match` names the setting that matched. */
export function searchSettings(
  pages: readonly { id: SettingsPageId; label: string }[],
  query: string,
): SettingsHit[] {
  const hits: SettingsHit[] = [];
  for (const p of pages) {
    let best: SettingsHit | null = null;
    const byName = fuzzyScore(query, p.label);
    if (byName != null) best = { id: p.id, label: p.label, match: null, anchor: null, score: byName + 50 };
    for (const t of terms[p.id] ?? []) {
      const [term, anchor] = typeof t === 'string' ? [t, null] : t;
      const s = fuzzyScore(query, term);
      if (s != null && (!best || s > best.score))
        best = { id: p.id, label: p.label, match: term, anchor, score: s };
    }
    if (best) hits.push(best);
  }
  return hits.sort((a, b) => b.score - a.score);
}
