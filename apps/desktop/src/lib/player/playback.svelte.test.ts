import { beforeEach, describe, expect, it, vi } from 'vitest';
import type { PlaybackSession } from '$lib/media/types';

const api = vi.hoisted(() => ({
  play: vi.fn(),
  playIntro: vi.fn(() => Promise.reject(new Error('no intro'))),
  episodes: vi.fn(() => Promise.resolve([])),
  endSession: vi.fn(() => Promise.resolve()),
  reportProgress: vi.fn(() => Promise.resolve()),
  // The Sources panel's live lookup after Play (batch A): nothing more arrives here.
  streamsLive: vi.fn(() => Promise.resolve()),
}));
vi.mock('$app/navigation', () => ({ goto: vi.fn() }));
vi.mock('$lib/media', () => ({ mediaApi: api }));

const { createPlayback } = await import('./playback.svelte');

function deferred<T>() {
  let resolve!: (v: T) => void;
  const promise = new Promise<T>((r) => (resolve = r));
  return { promise, resolve };
}

const flush = async () => {
  for (let i = 0; i < 10; i++) await new Promise((r) => setTimeout(r, 0));
};

const session = (episodeId: number): PlaybackSession =>
  ({
    sessionId: `s${episodeId}`,
    mediaId: 7,
    episodeId,
    kind: 'tv',
    title: 'Show',
    stream: {
      id: `st${episodeId}`,
      providerName: 'Home server',
      quality: '1080p',
      tags: { audioLangs: [], subLangs: [], hdr: [] },
    },
    alternatives: [],
    subtitles: [],
    skips: [],
    resumeMs: 0,
    proxyUrl: 'http://127.0.0.1/x',
    mpv: { url: 'http://server/x', headers: {} },
  }) as unknown as PlaybackSession;

/** A playback whose engine and close write are under the test's control. */
function setup() {
  const pb = createPlayback();
  pb.video = document.createElement('video');
  const opened: string[] = [];
  vi.spyOn(pb.model, 'open').mockImplementation(async () => {
    opened.push(pb.session!.sessionId);
  });
  vi.spyOn(pb.model, 'close').mockResolvedValue();
  return { pb, opened };
}

beforeEach(() => {
  vi.clearAllMocks();
  api.play.mockImplementation((id: number) => Promise.resolve(session(id)));
});

describe('playback start and stop', () => {
  it('a slow close of the last player never switches off the playback started after it', async () => {
    // Leave /watch without its close button (the page's cleanup stops without waiting), then Resume from Continue
    // watching at once: the old close write is still out when the new start begins.
    const { pb, opened } = setup();
    await pb.start({ episodeId: 1 });
    expect(pb.fatal).toBeNull();
    expect(pb.mode).toBe('full');

    const slowClose = deferred<void>();
    const report = vi.spyOn(pb, 'report');
    report.mockImplementationOnce(() => slowClose.promise).mockResolvedValue();
    const leaving = pb.stop();
    const resuming = pb.start({ episodeId: 2 });
    await resuming;
    expect(pb.mode).toBe('full');
    expect(pb.session?.sessionId).toBe('s2');

    slowClose.resolve();
    await leaving;
    await flush();
    // Before the fix the late close set the mode to "off": audio played under an opaque page (solid blue).
    expect(pb.mode).toBe('full');
    expect(pb.session?.sessionId).toBe('s2');
    expect(opened).toEqual(['s1', 's2']);
  });

  it('a stream that answers after the player was closed is ended, not played', async () => {
    const { pb, opened } = setup();
    const slow = deferred<PlaybackSession>();
    api.play.mockImplementationOnce(() => slow.promise);
    const starting = pb.start({ episodeId: 3 });
    await flush();
    await pb.stop();
    slow.resolve(session(3));
    await starting;
    expect(pb.mode).toBe('off');
    expect(pb.session).toBeNull();
    expect(opened).toEqual([]);
    expect(api.endSession).toHaveBeenCalledWith('s3');
  });

  it('a second start while the first is loading plays only the second', async () => {
    const { pb, opened } = setup();
    const slow = deferred<PlaybackSession>();
    api.play.mockImplementationOnce(() => slow.promise);
    const first = pb.start({ episodeId: 4 });
    await flush();
    await pb.start({ episodeId: 5 });
    slow.resolve(session(4));
    await first;
    expect(pb.mode).toBe('full');
    expect(pb.session?.sessionId).toBe('s5');
    expect(opened).toEqual(['s5']);
  });
});

describe('the next episode (P2P rule 1)', () => {
  const opt = (id: string, providerId: string, p2p: boolean) =>
    ({
      id,
      providerId,
      providerName: providerId.replace('addon:', ''),
      quality: '1080p',
      p2p,
      blocked: null,
      raw: null,
      label: null,
      tags: { resolution: '1080p', sizeBytes: null, audioLangs: [], subLangs: [], hdr: [] },
    }) as unknown as PlaybackSession['stream'];

  type OnList = (list: unknown) => void;
  const live = (list: unknown) =>
    api.streamsLive.mockImplementationOnce(((_id: number, _c: unknown, _a: unknown, on: OnList) => {
      on(list);
      return Promise.resolve();
    }) as never);

  it('starts with the same add-on and kind the last episode played on', async () => {
    const { pb } = setup();
    api.play.mockImplementationOnce((id: number) =>
      Promise.resolve({ ...session(id), stream: opt('tio-p2p-1', 'addon:Seeder', true) }),
    );
    await pb.start({ episodeId: 1, streamId: 'tio-p2p-1' });
    live({
      providers: [{ id: 'addon:Comet' }, { id: 'addon:Seeder' }],
      streams: [
        opt('comet-web', 'addon:Comet', false),
        opt('tio-debrid', 'addon:Seeder', false),
        opt('tio-p2p-2', 'addon:Seeder', true),
      ],
      complete: false,
      pending: [],
    });
    await pb.playEpisode(2);
    expect(api.play).toHaveBeenLastCalledWith(2, 'tio-p2p-2', null, undefined, expect.anything());
  });

  it('Play’s own order when the add-on has nothing for it', async () => {
    const { pb } = setup();
    await pb.start({ episodeId: 1 });
    live({ providers: [], streams: [opt('comet-web', 'addon:Comet', false)], complete: true, pending: [] });
    await pb.playEpisode(2);
    expect(api.play).toHaveBeenLastCalledWith(2, null, null, undefined, expect.anything());
  });
});
