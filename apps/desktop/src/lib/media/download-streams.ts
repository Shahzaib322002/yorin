import type { StreamList, StreamOption, StreamProvider } from './types';

/**
 * "Download from…" (the stream picker in download mode): only streams a download can fetch — web (HTTP, HLS)
 * and debrid (TorBox, links resolved when the download starts) — never peer-to-peer torrents. When nothing is
 * left, `reason` says why in words.
 */
export type DownloadChoices = {
  streams: StreamOption[];
  providers: StreamProvider[];
  /** Torrent streams left out (listed ones plus the ones the list already hid). */
  torrents: number;
  reason: string | null;
};

export function isDownloadable(s: StreamOption): boolean {
  return !s.p2p;
}

export function downloadChoices(list: StreamList): DownloadChoices {
  const streams = list.streams.filter(isDownloadable);
  const ids = new Set(streams.map((s) => s.providerId));
  const providers = list.providers.filter((p) => ids.has(p.id) || (p.error && !p.p2p));
  const torrents = list.streams.length - streams.length + list.hiddenTorrents;
  return { streams, providers, torrents, reason: streams.length ? null : noDownloadReason(list, torrents) };
}

/** Why nothing can be downloaded: only torrents, sources that failed, or no source at all. */
export function noDownloadReason(list: StreamList, torrents: number): string {
  if (torrents > 0)
    return `Only torrent streams were found (${torrents}), and torrents can't be downloaded. Connect TorBox or add an add-on with web streams to download this.`;
  const failed = list.providers.filter((p) => p.error);
  if (failed.length) return failed.map((p) => `${p.name}: ${p.error}`).join(' · ');
  return 'No source has a stream for this yet. Install a media source or a Stremio add-on in Sources.';
}

/** "Downloads from Seeder · 1080p". */
export function downloadSourceLabel(s: { providerName: string; quality: string | null }): string {
  return [s.providerName, s.quality && s.quality !== 'auto' ? s.quality : null].filter(Boolean).join(' · ');
}
