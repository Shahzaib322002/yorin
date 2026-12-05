import { describe, expect, it } from 'vitest';
import { downloadChoices, downloadSourceLabel } from './download-streams';
import type { StreamList, StreamOption, StreamProvider } from './types';

const stream = (id: string, providerId: string, p2p: boolean): StreamOption =>
  ({
    id,
    providerId,
    providerName: providerId,
    quality: '1080p',
    p2p,
    blocked: null,
  }) as unknown as StreamOption;
const provider = (id: string, extra: Partial<StreamProvider> = {}): StreamProvider =>
  ({ id, name: id, p2p: false, error: null, ...extra }) as unknown as StreamProvider;
const list = (streams: StreamOption[], providers: StreamProvider[], hiddenTorrents = 0): StreamList =>
  ({
    streams,
    providers,
    hiddenTorrents,
    links: [],
    matches: [],
    pending: [],
    complete: true,
    rememberedProvider: null,
  }) as StreamList;

describe('download streams', () => {
  it('keeps web and debrid streams, never torrents', () => {
    const c = downloadChoices(
      list(
        [stream('a', 'addon:web', false), stream('b', 'torbox:x', false), stream('c', 'addon:p2p', true)],
        [provider('addon:web'), provider('torbox:x'), provider('addon:p2p', { p2p: true })],
        2,
      ),
    );
    expect(c.streams.map((s) => s.id)).toEqual(['a', 'b']);
    expect(c.providers.map((p) => p.id)).toEqual(['addon:web', 'torbox:x']);
    expect(c.torrents).toBe(3);
    expect(c.reason).toBeNull();
  });

  it('explains when only torrents were found', () => {
    const c = downloadChoices(
      list([stream('c', 'addon:p2p', true)], [provider('addon:p2p', { p2p: true })], 4),
    );
    expect(c.streams).toEqual([]);
    expect(c.reason).toMatch(/^Only torrent streams were found \(5\)/);
  });

  it('explains failed sources and empty lists', () => {
    expect(downloadChoices(list([], [provider('addon:x', { error: 'timed out' })])).reason).toBe(
      'addon:x: timed out',
    );
    expect(downloadChoices(list([], [])).reason).toMatch(/^No source has a stream/);
  });

  it('labels the remembered source', () => {
    expect(downloadSourceLabel({ providerName: 'Seeder', quality: '1080p' })).toBe('Seeder · 1080p');
    expect(downloadSourceLabel({ providerName: 'Web', quality: 'auto' })).toBe('Web');
  });
});
