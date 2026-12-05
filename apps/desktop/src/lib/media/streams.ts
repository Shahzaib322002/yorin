import { sameLanguage, shortLang } from './languages';
import type { AudioMatch, AudioPreference, StreamOption, StreamTags } from './types';

/**
 * The stream rows' logic (SourcePicker, the player's Sources panel): chips from the core's parsed tags and the
 * player's "1080p · EN · Example RD" badge. Filters, groups and the Best match live in `picker.ts`.
 */

export type Tone = 'accent' | 'good' | 'warn' | 'plain';
export type StreamChip = { text: string; tone: Tone; title?: string };

/** "7.9 GB", "650 MB". */
export function formatSize(bytes: number | null | undefined): string | null {
  if (!bytes || bytes <= 0) return null;
  const gb = bytes / 1024 ** 3;
  if (gb >= 1) return `${gb >= 100 ? gb.toFixed(0) : gb.toFixed(1)} GB`;
  return `${Math.round(bytes / 1024 ** 2)} MB`;
}

/** "4K", "1080p", "Auto": the stream's resolution as the big label. */
export function qualityLabel(s: StreamOption): string {
  const q = s.tags.resolution ?? s.quality;
  if (!q || q === 'auto') return 'Auto';
  if (q === '2160p') return '4K';
  if (q === '4320p') return '8K';
  return q;
}

/** The audio languages a stream names, falling back to the source's own `audioLang`. */
export function audioLangs(s: StreamOption): string[] {
  if (s.tags.audioLangs.length) return s.tags.audioLangs;
  return s.audioLang ? [s.audioLang] : [];
}

/** Play's order (0 is what Play picks). */
export const byRank = (a: StreamOption, b: StreamOption) => a.rank - b.rank;

/** "Example RD", "Example RD (not cached)" for the badge. */
export function sourceName(s: StreamOption): string {
  return [s.providerName, s.tags.debrid].filter(Boolean).join(' ');
}

/**
 * The chips for a row, in reading order: HDR, size, source (Debrid ⚡ / HTTP / P2P), codec, audio format,
 * release type, audio languages, subtitles, seeders. Quality is the row's big label, not a chip.
 */
export function streamChips(s: StreamOption): StreamChip[] {
  const t = s.tags;
  const out: StreamChip[] = [];
  for (const h of t.hdr) out.push({ text: h, tone: 'accent', title: h === 'DV' ? 'Dolby Vision' : h });
  const size = formatSize(t.sizeBytes);
  if (size) out.push({ text: size, tone: 'plain', title: 'File size' });
  if (t.source === 'debrid')
    out.push(
      t.cached === false
        ? { text: `${t.debrid ?? 'Debrid'} ⏳`, tone: 'warn', title: 'Debrid, not cached yet: may not start' }
        : {
            text: `${t.debrid ?? 'Debrid'}${t.cached ? ' ⚡' : ''}`,
            tone: 'good',
            title: t.cached ? 'Debrid, cached: starts right away' : 'Debrid',
          },
    );
  else if (t.source === 'p2p') out.push({ text: 'P2P', tone: 'plain', title: 'Peer to peer (torrent)' });
  else if (t.source === 'http') out.push({ text: 'HTTP', tone: 'plain', title: 'Direct link' });
  if (t.codec) out.push({ text: t.codec, tone: 'plain', title: 'Video codec' });
  if (t.audioFormat) out.push({ text: t.audioFormat, tone: 'plain', title: 'Audio' });
  if (t.release)
    out.push({ text: t.release, tone: t.release === 'CAM' ? 'warn' : 'plain', title: 'Release' });
  const langs = audioLangs(s);
  const langTone: Tone =
    s.audioMatch === 'preferred' || s.audioMatch === 'ok'
      ? 'good'
      : s.audioMatch === 'other'
        ? 'warn'
        : 'plain';
  if (langs.length) {
    const shown = langs.slice(0, 6).map(shortLang).join(' · ');
    const more = langs.length > 6 ? ` +${langs.length - 6}` : '';
    out.push({
      text: `🔊 ${shown}${more}`,
      tone: langTone,
      title: `Audio: ${langs.map(shortLang).join(', ')}`,
    });
  }
  if (t.dualAudio || t.multiAudio)
    out.push({
      text: t.dualAudio ? 'Dual audio' : 'Multi audio',
      tone: s.audioMatch === 'multi' ? 'good' : 'plain',
      title: 'Several audio tracks: pick one in Audio & Subtitles',
    });
  if (t.subLangs.length)
    out.push({
      text: `CC ${t.subLangs.map(shortLang).join(' · ')}`,
      tone: 'plain',
      title: 'Subtitles in the file',
    });
  else if (s.subtitles > 0) out.push({ text: `CC ${s.subtitles}`, tone: 'plain', title: 'Subtitles' });
  if (t.seeders != null) out.push({ text: `👤 ${t.seeders}`, tone: 'plain', title: 'Seeders' });
  return out;
}

/** The player's top-bar badge: "1080p · EN · Example RD". `audio` is the playing track's language when known. */
export function streamBadge(s: StreamOption, audio?: string | null): string {
  const lang = audio ?? (s.tags.multiAudio || s.tags.dualAudio ? null : audioLangs(s)[0]);
  return [qualityLabel(s), lang ? shortLang(lang) : null, sourceName(s)].filter(Boolean).join(' · ');
}

/**
 * The core's bucket rule (`yorin_media_core::audio::audio_match`) for the browser mock: names the preferred
 * language, an "also OK" one, multi/dual audio, says nothing, other languages.
 */
export function audioMatchFor(tags: StreamTags, pref: AudioPreference | null | undefined): AudioMatch {
  if (!pref?.preferred) return 'unknown';
  const has = (code: string) => tags.audioLangs.some((l) => sameLanguage(l, code));
  if (has(pref.preferred)) return 'preferred';
  if (pref.alsoOk.some(has)) return 'ok';
  if (tags.multiAudio || tags.dualAudio) return 'multi';
  if (!tags.audioLangs.length) return 'unknown';
  return 'other';
}

const MATCH_ORDER = ['preferred', 'ok', 'multi', 'unknown', 'other'];
export const matchOrder = (m: AudioMatch) => {
  const i = MATCH_ORDER.indexOf(m);
  return i < 0 ? MATCH_ORDER.length : i;
};

/** "EN · ES · IT" across streams: the languages named, most common first (multi and unknown left out). */
export function availableLanguages(streams: StreamOption[]): string[] {
  const counts = new Map<string, number>();
  for (const s of streams) for (const l of audioLangs(s)) counts.set(l, (counts.get(l) ?? 0) + 1);
  return [...counts.entries()].sort((a, b) => b[1] - a[1] || a[0].localeCompare(b[0])).map(([l]) => l);
}
