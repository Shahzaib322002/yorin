import { describe, expect, it } from 'vitest';
import {
  bestMatch,
  continueWith,
  decidePlayPress,
  emptySelection,
  failedNote,
  facets,
  filter,
  groups,
  languages,
  matchesQuery,
  PREVIEW,
  qualityBucket,
  rememberedIn,
  resolveRemembered,
  SEARCH_FROM,
  stillSearching,
  subDub,
  toggle,
  typeOf,
  visible,
} from './picker';
import type { StreamList, StreamOption, StreamProvider, StreamTags } from './types';

const tags = (t: Partial<StreamTags> = {}): StreamTags => ({
  resolution: null,
  hdr: [],
  sizeBytes: null,
  source: 'http',
  debrid: null,
  cached: null,
  codec: null,
  audioFormat: null,
  release: null,
  audioLangs: [],
  multiAudio: false,
  dualAudio: false,
  subLangs: [],
  seeders: null,
  ...t,
});

let n = 0;
const stream = (o: Partial<StreamOption> = {}): StreamOption => ({
  id: `s${n++}`,
  providerId: 'addon:a',
  providerName: 'A',
  quality: '1080p',
  container: 'mkv',
  kind: 'raw',
  audioLang: null,
  label: null,
  subtitles: 0,
  bingeGroup: null,
  raw: null,
  tags: tags(),
  audioMatch: 'unknown',
  rank: 0,
  p2p: false,
  blocked: null,
  ...o,
});

const provider = (id: string, name: string): StreamProvider => ({
  id,
  name,
  iconUrl: null,
  qualities: [],
  matchedTitle: null,
  count: 0,
  error: null,
  remembered: false,
  p2p: false,
  timedOut: false,
});

describe('reading a stream', () => {
  it('buckets quality into 4K, 1080p, 720p and Other', () => {
    expect(qualityBucket(stream({ quality: '2160p' }))).toBe('4k');
    expect(qualityBucket(stream({ quality: 'auto', tags: tags({ resolution: '4320p' }) }))).toBe('4k');
    expect(qualityBucket(stream({ quality: '1080p' }))).toBe('1080p');
    expect(qualityBucket(stream({ quality: '720p' }))).toBe('720p');
    expect(qualityBucket(stream({ quality: '480p' }))).toBe('other');
    expect(qualityBucket(stream({ quality: 'auto' }))).toBe('other');
  });

  it('tells Web, Debrid and P2P apart', () => {
    expect(typeOf(stream())).toBe('web');
    expect(typeOf(stream({ tags: tags({ source: 'debrid', debrid: 'RD' }) }))).toBe('debrid');
    expect(typeOf(stream({ tags: tags({ debrid: 'TB', cached: true }) }))).toBe('debrid');
    expect(typeOf(stream({ p2p: true, tags: tags({ source: 'p2p' }) }))).toBe('p2p');
  });

  it('names audio and subtitle languages, never "multi"', () => {
    expect(
      languages(stream({ tags: tags({ audioLangs: ['ja'], subLangs: ['en', 'multi', 'ja'] }) })),
    ).toEqual(['ja', 'en']);
    expect(languages(stream({ audioLang: 'English' }))).toEqual(['en']);
    expect(languages(stream())).toEqual([]);
  });

  it('reads Sub/Dub, dual audio counting as both', () => {
    expect(subDub(stream({ kind: 'sub' }))).toEqual(['sub']);
    expect(subDub(stream({ kind: 'dub' }))).toEqual(['dub']);
    expect(subDub(stream({ kind: 'dub', tags: tags({ dualAudio: true }) }))).toEqual(['sub', 'dub']);
    expect(subDub(stream({ kind: 'raw' }))).toEqual([]);
  });
});

describe('filters', () => {
  const list = [
    stream({ quality: '2160p', tags: tags({ audioLangs: ['ja'], subLangs: ['en'] }), kind: 'sub' }),
    stream({
      quality: '1080p',
      tags: tags({ audioLangs: ['en'], source: 'debrid', debrid: 'RD' }),
      kind: 'dub',
    }),
    stream({ quality: '720p', p2p: true, tags: tags({ source: 'p2p', audioLangs: ['ja'] }), kind: 'sub' }),
    stream({ quality: 'auto', kind: 'sub' }),
  ];

  it('offers only facets with two values or more', () => {
    const f = facets(list);
    expect(f.quality).toEqual(['4k', '1080p', '720p', 'other']);
    expect(f.language).toEqual(['en', 'ja']);
    expect(f.type).toEqual(['web', 'debrid', 'p2p']);
    expect(f.subDub).toEqual(['sub', 'dub']);
    const plain = facets([stream(), stream()]);
    expect(plain).toEqual({ quality: [], language: [], type: [], subDub: [] });
  });

  it('ORs chips within a facet and ANDs facets', () => {
    let sel = toggle(emptySelection(), 'quality', '4k');
    sel = toggle(sel, 'quality', '720p');
    expect(filter(list, sel)).toEqual([list[0], list[2]]);
    sel = toggle(sel, 'type', 'p2p');
    expect(filter(list, sel)).toEqual([list[2]]);
    sel = toggle(sel, 'type', 'p2p');
    sel = toggle(sel, 'language', 'en');
    expect(filter(list, sel)).toEqual([list[0]]);
    expect(filter(list, emptySelection())).toEqual(list);
    expect(filter(list, toggle(emptySelection(), 'subDub', 'dub'))).toEqual([list[1]]);
  });
});

describe('best match and groups', () => {
  const a = provider('addon:a', 'A');
  const b = provider('source:1', 'B');
  const list = [
    stream({ providerId: 'addon:a', rank: 3, quality: '2160p' }),
    stream({ providerId: 'addon:a', rank: 0, quality: '720p', blocked: 'Needs a VPN', p2p: true }),
    stream({ providerId: 'source:1', providerName: 'B', rank: 1, quality: '1080p' }),
    stream({ providerId: 'addon:late', providerName: 'Late', rank: 2, quality: '1080p' }),
  ];

  it('is Play’s first stream that can start, among the filtered ones', () => {
    expect(bestMatch(list, emptySelection())?.rank).toBe(1);
    expect(bestMatch(list, toggle(emptySelection(), 'quality', '4k'))?.rank).toBe(3);
    expect(bestMatch([list[1]!], emptySelection())).toBeNull();
  });

  it('is never a torrent, and moves as better streams arrive', () => {
    const torrent = stream({ providerId: 'addon:t', rank: 0, p2p: true });
    expect(bestMatch([torrent], emptySelection())).toBeNull();
    expect(bestMatch([torrent, list[0]!], emptySelection())?.rank).toBe(3);
    expect(bestMatch([torrent, list[0]!, list[2]!], emptySelection())?.rank).toBe(1);
  });

  it('never picks a plugin stream while an add-on stream can play, unless the plugin was picked before', () => {
    const plugin = stream({ providerId: 'plugin:https://r.example/m.json#castle', rank: 0 });
    const addon = stream({ providerId: 'addon:comet', rank: 4 });
    expect(bestMatch([plugin, addon], emptySelection())).toBe(addon);
    expect(bestMatch([plugin], emptySelection())).toBe(plugin);
    expect(bestMatch([plugin, addon], emptySelection(), plugin.providerId)).toBe(plugin);
  });

  it('continues with the remembered provider’s best stream', () => {
    const a = stream({ providerId: 'addon:a', rank: 0 });
    const b1 = stream({ providerId: 'addon:b', rank: 3 });
    const b2 = stream({ providerId: 'addon:b', rank: 2 });
    const blocked = stream({ providerId: 'addon:b', rank: 1, blocked: 'Needs a VPN' });
    const prov = (id: string, remembered: boolean) => ({ ...provider(id, id), remembered });
    expect(continueWith([a, b1, b2, blocked], [prov('addon:a', false), prov('addon:b', true)])).toBe(b2);
    expect(continueWith([a, b1], [prov('addon:a', false), prov('addon:b', false)])).toBeNull();
    expect(continueWith([a], [prov('addon:b', true)])).toBeNull();
  });

  it('names the providers still searching', () => {
    expect(stillSearching(['A'])).toBe('A');
    expect(stillSearching(['A', 'B', 'C'])).toBe('A, B and C');
    expect(stillSearching(['A', 'B', 'C', 'D', 'E'])).toBe('A, B and 3 more');
  });

  it('groups in the providers’ order, late providers appended, Play’s order inside', () => {
    const g = groups(list, [b, a]);
    expect(g.map((x) => x.provider.name)).toEqual(['B', 'A', 'Late']);
    expect(g[1]!.streams.map((s) => s.rank)).toEqual([0, 3]);
    // A provider that hasn't answered yet has no group; it appears once its streams arrive.
    expect(groups([], [a, b])).toEqual([]);
  });
});

describe('a group’s rows', () => {
  const many = Array.from({ length: 120 }, (_, i) =>
    stream({
      rank: i,
      quality: i % 2 ? '1080p' : '720p',
      label: i === 77 ? 'Server Vidplay HD' : `Mirror ${i}`,
    }),
  );
  const group = { provider: provider('addon:a', 'A'), streams: many };

  it('collapses to the best 3 with Show all N (N after filters)', () => {
    const v = visible(group, emptySelection(), false);
    expect(v.rows.map((s) => s.rank)).toEqual([0, 1, 2]);
    expect(v.rows).toHaveLength(PREVIEW);
    expect(v.canExpand).toBe(true);
    expect(v.matching).toBe(120);
    const only1080 = visible(group, toggle(emptySelection(), 'quality', '1080p'), false);
    expect(only1080.matching).toBe(60);
    expect(only1080.rows.map((s) => s.rank)).toEqual([1, 3, 5]);
  });

  it('expands lazily, a window at a time', () => {
    const v = visible(group, emptySelection(), true, '', 60);
    expect(v.rows).toHaveLength(60);
    expect(v.more).toBe(60);
    expect(visible(group, emptySelection(), true, '', 180).more).toBe(0);
  });

  it('searches big groups by every word', () => {
    expect(group.streams.length).toBeGreaterThan(SEARCH_FROM);
    const v = visible(group, emptySelection(), true, 'vidplay hd');
    expect(v.searchable).toBe(true);
    expect(v.rows.map((s) => s.rank)).toEqual([77]);
    expect(matchesQuery(stream({ raw: 'Seeder\n4K HDR' }), '4k seeder')).toBe(true);
    expect(matchesQuery(stream({ raw: 'Seeder' }), 'seeder 720p')).toBe(false);
    const small = { provider: group.provider, streams: many.slice(0, 10) };
    expect(visible(small, emptySelection(), true, 'nothing').rows).toHaveLength(10);
    expect(visible(small, emptySelection(), true).searchable).toBe(false);
    expect(visible(small, emptySelection(), false).canExpand).toBe(true);
  });
});

describe('When I press Play', () => {
  const seeder = { id: 'addon:seeder', name: 'Seeder' };

  it('decides by the setting, the remembered source and the secondary action', () => {
    expect(decidePlayPress('continue', seeder)).toEqual({ kind: 'source', source: seeder });
    expect(decidePlayPress('continue', null)).toEqual({ kind: 'ask' });
    expect(decidePlayPress('ask', seeder)).toEqual({ kind: 'ask' });
    expect(decidePlayPress('best', seeder)).toEqual({ kind: 'best' });
    expect(decidePlayPress('best', null)).toEqual({ kind: 'best' });
    // Where to watch… (right-click) always asks.
    for (const b of ['continue', 'ask', 'best'] as const)
      expect(decidePlayPress(b, seeder, true)).toEqual({ kind: 'ask' });
  });

  it('plays the remembered source’s best stream, never another source’s', () => {
    const other = stream({ providerId: 'addon:comet', rank: 0 });
    const t2 = stream({ providerId: seeder.id, providerName: 'Seeder', rank: 4 });
    const t1 = stream({ providerId: seeder.id, providerName: 'Seeder', rank: 2 });
    const blocked = stream({ providerId: seeder.id, rank: 1, blocked: 'Needs a VPN', p2p: true });
    expect(resolveRemembered([other, t2, t1, blocked], seeder)).toEqual({ kind: 'play', stream: t1 });
    expect(resolveRemembered([other, blocked], seeder)).toEqual({
      kind: 'ask',
      note: "Seeder doesn't have this episode",
    });
    expect(failedNote('Seeder')).toBe("Seeder couldn't play it");
  });

  it('waits for the remembered source to answer', () => {
    const list = (o: Partial<StreamList>): StreamList => ({
      providers: [],
      streams: [],
      hiddenTorrents: 0,
      links: [],
      matches: [],
      pending: [],
      complete: false,
      rememberedProvider: seeder.id,
      ...o,
    });
    expect(rememberedIn(list({ rememberedProvider: null }))).toBeNull();
    expect(rememberedIn(list({ pending: [seeder] }))).toBe('waiting');
    expect(rememberedIn(list({ providers: [provider(seeder.id, 'Seeder')] }))).toEqual(seeder);
    // Errored or empty, it answered: the episode isn't there.
    expect(
      rememberedIn(list({ providers: [{ ...provider(seeder.id, 'Seeder'), error: 'Timed out' }] })),
    ).toEqual(seeder);
    // Not installed any more: like having none.
    expect(rememberedIn(list({ complete: true }))).toBeNull();
  });
});
