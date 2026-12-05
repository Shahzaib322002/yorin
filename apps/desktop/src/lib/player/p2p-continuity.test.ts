import { describe, expect, it } from 'vitest';
import type { StreamOption, StreamTags } from '$lib/media/types';
import {
  classifyFailure,
  didStart,
  fits,
  FREE_SPACE_MARGIN,
  newAttempts,
  p2pLoadingLine,
  p2pRetryStep,
  p2pStartCheck,
  P2P_START_MS,
  providerName,
  releaseGroup,
  retryNotice,
  sameSourceOrder,
  sameSourcePick,
  startDeadlineMs,
  traitOf,
  type P2PAttempts,
} from './p2p-continuity';

const GB = 1024 ** 3;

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

const stream = (
  id: string,
  o: Partial<StreamOption> & { size?: number; res?: string; p2p?: boolean } = {},
): StreamOption => {
  const { size, res, ...rest } = o;
  const p2p = o.p2p ?? false;
  return {
    id,
    providerId: 'addon:Seeder',
    providerName: 'Seeder',
    quality: res ?? '1080p',
    container: 'mkv',
    kind: 'raw',
    audioLang: null,
    label: null,
    subtitles: 0,
    bingeGroup: null,
    blocked: null,
    raw: null,
    audioMatch: 'unknown',
    rank: 0,
    ...rest,
    p2p,
    tags: tags({ resolution: res ?? '1080p', sizeBytes: size ?? null, source: p2p ? 'p2p' : 'debrid' }),
  };
};

const comet = (id: string, o: Partial<StreamOption> & { size?: number; res?: string } = {}) =>
  stream(id, { providerId: 'addon:Comet', providerName: 'Comet', ...o });

describe('names', () => {
  it('a P2P offer counts as its add-on', () => {
    expect(providerName('Seeder · P2P')).toBe('Seeder');
    expect(providerName(' Seeder ')).toBe('Seeder');
    expect(providerName('')).toBeNull();
  });

  it('finds release groups in fansub and scene names', () => {
    expect(releaseGroup('[SubsPlease] Show - 02 (1080p).mkv')).toBe('subsplease');
    expect(releaseGroup('Show.S01E02.1080p.WEB-DL.x264-NTb.mkv')).toBe('ntb');
    expect(releaseGroup('Show - 05')).toBeNull();
    expect(releaseGroup('Show.S01E02.WEB-DL')).toBeNull();
  });
});

describe('rule 1: the next episode keeps the source and kind', () => {
  const played = stream('ep1', {
    p2p: true,
    size: 2 * GB,
    raw: 'Seeder\n1080p\nShow.S01E01.1080p.WEB-DL.x264-NTb.mkv',
  });
  const prev = traitOf(played);

  it('the same add-on and kind first, closest first: resolution, group, size', () => {
    const list = [
      comet('web-4k', { res: '2160p' }),
      stream('tio-debrid', { res: '1080p' }),
      stream('tio-p2p-4k', { p2p: true, res: '2160p', size: 2 * GB }),
      stream('tio-p2p-other-group', {
        p2p: true,
        size: 2 * GB,
        raw: 'Seeder\nShow.S01E02.1080p.WEB-DL-Other.mkv',
      }),
      stream('tio-p2p-big', { p2p: true, size: 8 * GB, raw: 'Show.S01E02.1080p.WEB-DL.x264-NTb.mkv' }),
      stream('tio-p2p-same', { p2p: true, size: 2.1 * GB, raw: 'Show.S01E02.1080p.WEB-DL.x264-NTb.mkv' }),
      comet('web-1080'),
    ];
    expect(sameSourceOrder(list, prev, 100 * GB).map((s) => s.id)).toEqual([
      'tio-p2p-same',
      'tio-p2p-big',
      'tio-p2p-other-group',
      'tio-p2p-4k',
      'tio-debrid',
      'web-4k',
      'web-1080',
    ]);
    expect(sameSourcePick(list, prev, 100 * GB)?.id).toBe('tio-p2p-same');
  });

  it('a "Seeder · P2P" name counts as Seeder', () => {
    const list = [
      comet('web'),
      stream('p2p', { p2p: true, providerId: 'other-id', providerName: 'Seeder · P2P' }),
    ];
    expect(sameSourcePick(list, prev)?.id).toBe('p2p');
  });

  it('a torrent that cannot start (needs a VPN) is skipped: the add-on’s other kind', () => {
    const list = [comet('web'), stream('p2p', { p2p: true, blocked: 'Needs a VPN' }), stream('tio-debrid')];
    expect(sameSourcePick(list, prev)?.id).toBe('tio-debrid');
  });

  it('nothing from the add-on: no pick (Play’s own order)', () => {
    expect(sameSourcePick([comet('a'), comet('b')], prev)).toBeNull();
  });

  it('a web stream played: web of the same add-on first, its torrents after', () => {
    const web = traitOf(stream('w', { res: '720p' }));
    const list = [stream('p', { p2p: true }), comet('c'), stream('d720', { res: '720p' })];
    expect(sameSourceOrder(list, web).map((s) => s.id)).toEqual(['d720', 'p', 'c']);
  });
});

describe('free space', () => {
  it('a torrent fits with 1 GiB to spare; web streams and unknowns always fit', () => {
    expect(fits(stream('a', { p2p: true, size: 4 * GB }), 4 * GB + FREE_SPACE_MARGIN)).toBe(true);
    expect(fits(stream('a', { p2p: true, size: 4 * GB }), 4 * GB + FREE_SPACE_MARGIN - 1)).toBe(false);
    expect(fits(stream('a', { size: 40 * GB }), GB)).toBe(true);
    expect(fits(stream('a', { p2p: true }), GB)).toBe(true);
    expect(fits(stream('a', { p2p: true, size: 40 * GB }), null)).toBe(true);
  });

  it('a torrent that can’t fit is never preferred nor picked', () => {
    const prev = traitOf(stream('ep1', { p2p: true, size: 20 * GB }));
    const list = [
      comet('web'),
      stream('huge', { p2p: true, size: 20 * GB }),
      stream('small', { p2p: true, size: GB }),
    ];
    const free = 5 * GB;
    expect(sameSourceOrder(list, prev, free).map((s) => s.id)).toEqual(['small', 'web', 'huge']);
    expect(
      sameSourcePick([comet('web'), stream('huge', { p2p: true, size: 20 * GB })], prev, free),
    ).toBeNull();
    // Nor started by the retry rule.
    const step = p2pRetryStep({
      failed: stream('first', { p2p: true }),
      failure: 'other',
      attempts: didStart(newAttempts(), 'first', 'Seeder'),
      candidates: [stream('huge', { p2p: true, size: 20 * GB }), stream('small', { p2p: true, size: GB })],
      free,
    });
    expect(step).toEqual({ kind: 'next', stream: expect.objectContaining({ id: 'small' }) });
  });
});

describe('rule 2: a P2P start always gets the torrent deadline', () => {
  it('100 s for torrents, the web timeout for the rest', () => {
    expect(P2P_START_MS).toBe(100_000);
    expect(startDeadlineMs(true, 20_000)).toBe(100_000);
    expect(startDeadlineMs(false, 20_000)).toBe(20_000);
  });

  // The deadline counts from the torrent's own start, whichever path opened it.
  for (const path of ['play', 'pick', 'next episode', 'autoplay', 'failover', 'retry']) {
    it(`no failure before 100 s when started by ${path}`, () => {
      const startedAt = 1_000_000;
      const base = { startedAt, progressAt: startedAt, peers: 0, len: 0 };
      expect(p2pStartCheck({ ...base, now: startedAt + 20_000, playerError: false })).toBeNull();
      expect(p2pStartCheck({ ...base, now: startedAt + 99_999, playerError: true })).toBeNull();
      expect(p2pStartCheck({ ...base, now: startedAt + 100_000, playerError: false })).toBe('no-peers');
    });
  }

  it('past the deadline it waits while data still arrives; the engine failing ends it at once', () => {
    const t = 0;
    expect(
      p2pStartCheck({
        startedAt: t,
        now: 110_000,
        progressAt: 100_000,
        peers: 4,
        len: 1e9,
        playerError: false,
      }),
    ).toBeNull();
    expect(
      p2pStartCheck({
        startedAt: t,
        now: 130_000,
        progressAt: 100_000,
        peers: 4,
        len: 1e9,
        playerError: false,
      }),
    ).toBe('other');
    expect(
      p2pStartCheck({
        startedAt: t,
        now: 5_000,
        progressAt: 0,
        peers: 0,
        len: 0,
        playerError: false,
        engineError: 'No peers found for this torrent',
      }),
    ).toBe('no-peers');
  });

  it('the loading line: torrent info → finding peers → buffering', () => {
    const size = (b: number) => `${(b / GB).toFixed(1)} GB`;
    expect(p2pLoadingLine(null, size)).toBe('Getting torrent info…');
    expect(p2pLoadingLine({ phase: 'finding-peers', peers: 0, have: 0, len: 0, buffered: 0 }, size)).toBe(
      'Getting torrent info…',
    );
    expect(
      p2pLoadingLine({ phase: 'finding-peers', peers: 3, have: 0, len: 2 * GB, buffered: 0 }, size),
    ).toBe('Finding peers (3)…');
    expect(
      p2pLoadingLine({ phase: 'streaming', peers: 5, have: GB / 5, len: 2 * GB, buffered: 0.1 }, size),
    ).toBe('Buffering 10% of 2.0 GB');
  });
});

describe('rule 3: retry, then the next torrent of the same add-on', () => {
  const t = (id: string, o: Partial<StreamOption> & { size?: number } = {}) =>
    stream(id, { p2p: true, ...o });
  const list = [t('a'), comet('web'), t('b'), comet('c-p2p', { p2p: true }), t('c'), t('d')];

  it('classifies the engine’s messages', () => {
    expect(classifyFailure('No peers found for this torrent')).toBe('no-peers');
    expect(classifyFailure('Not enough free space for this video (23.4 GB, 8.1 GB free).')).toBe('no-space');
    expect(classifyFailure('Needs a VPN: connect your VPN')).toBe('blocked');
    expect(classifyFailure('Torrent streaming is turned off')).toBe('blocked');
    expect(classifyFailure('This torrent has no video file')).toBe('other');
  });

  it('retry once, then the add-on’s next torrents, 3 at most, then other sources', () => {
    let attempts: P2PAttempts = didStart(newAttempts(), 'a', 'Seeder');
    const steps: string[] = [];
    let failed = list[0]!;
    for (;;) {
      const step = p2pRetryStep({ failed, failure: 'no-peers', attempts, candidates: list });
      steps.push(step.kind === 'fall-back' ? 'fall-back' : `${step.kind}:${step.stream.id}`);
      if (step.kind === 'fall-back') break;
      if (step.kind === 'retry') attempts = { ...attempts, retried: true };
      else {
        expect(retryNotice(step, 'Seeder · P2P')).toBe('Trying the next Seeder stream…');
        failed = step.stream;
      }
      attempts = didStart(attempts, failed.id, 'Seeder');
      if (steps.length > 10) break;
    }
    // The retry doesn't count; another add-on's torrent ("c-p2p") is never started on its own.
    expect(steps).toEqual(['retry:a', 'next:b', 'next:c', 'fall-back']);
    expect(retryNotice({ kind: 'retry', stream: list[0]! }, 'Seeder')).toBe('No peers yet · retrying…');
  });

  it('only one retry per episode: a later torrent with no peers goes straight to the next', () => {
    const attempts = {
      ...didStart(didStart(newAttempts(), 'a', 'Seeder'), 'b', 'Seeder'),
      retried: true,
    };
    const step = p2pRetryStep({ failed: list[2]!, failure: 'no-peers', attempts, candidates: list });
    expect(step).toEqual({ kind: 'next', stream: expect.objectContaining({ id: 'c' }) });
  });

  it('no space or another failure: the next one without a retry', () => {
    const attempts = didStart(newAttempts(), 'a', 'Seeder');
    for (const failure of ['no-space', 'other'] as const)
      expect(p2pRetryStep({ failed: list[0]!, failure, attempts, candidates: list })).toEqual({
        kind: 'next',
        stream: expect.objectContaining({ id: 'b' }),
      });
  });

  it('blocked (off, needs a VPN, not accepted) stops P2P', () => {
    const attempts = didStart(newAttempts(), 'a', 'Seeder');
    expect(p2pRetryStep({ failed: list[0]!, failure: 'blocked', attempts, candidates: list })).toEqual({
      kind: 'fall-back',
    });
  });

  it('the add-on has no other torrent: other sources', () => {
    const attempts = { ...didStart(newAttempts(), 'a', 'Seeder'), retried: true };
    const step = p2pRetryStep({
      failed: list[0]!,
      failure: 'no-peers',
      attempts,
      candidates: [comet('web')],
    });
    expect(step).toEqual({ kind: 'fall-back' });
    expect(retryNotice(step, 'Seeder')).toBeNull();
  });

  it('rule 4: a movie (any P2P that played) follows the same steps', () => {
    const movie = t('m1', { kind: 'raw' });
    const attempts = didStart(newAttempts(), 'm1', 'Seeder');
    expect(
      p2pRetryStep({ failed: movie, failure: 'no-peers', attempts, candidates: [movie, t('m2')] }),
    ).toEqual({
      kind: 'retry',
      stream: movie,
    });
  });
});
