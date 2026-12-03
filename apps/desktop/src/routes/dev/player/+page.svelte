<script lang="ts">
  import Clapperboard from '@lucide/svelte/icons/clapperboard';
  import { onMount } from 'svelte';
  import { goto } from '$app/navigation';
  import { page } from '$app/state';
  import PlayerView from '$lib/player/PlayerView.svelte';
  import { HlsJsEngine, MpvEngine, mpvSupport } from '$lib/player/engines';
  import { PlayerModel, type Engine } from '$lib/player/model.svelte';
  import type { PlayRequest } from '$lib/player/types';
  import { isTauri } from '$lib/platform';

  /**
   * The player spike (plan §3.1), dev and debug builds only. Test streams run through `scripts/dev-stream-server.py`
   * (port 8765), which rejects requests without the `X-Yorin-Test` header, so playing anything proves the headers
   * reach every request. Query: `?src=hls|headers|tracks|mp4&engine=mpv|hls.js`; `&shot=<name>&dir=<abs dir>`
   * writes a window snapshot once playback is under way (`&panel=tracks` opens the tracks panel first).
   */
  const proxy = 'http://127.0.0.1:8765';
  const testHeaders = { 'X-Yorin-Test': 'spike' };
  const subtitles = [
    { url: `${proxy}/files/yorin-test.en.vtt`, title: 'Yorin test (VTT)', lang: 'en' },
    { url: `${proxy}/files/yorin-test.fr.srt`, title: 'Yorin test (SRT)', lang: 'fr' },
  ];
  type Source = { label: string; subtitle: string; mpv: string; web: string };
  const sources = {
    hls: {
      label: 'Big Buck Bunny',
      subtitle: 'Mux test stream · HLS',
      mpv: 'https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8',
      web: `${proxy}/mux/x36xhzz/x36xhzz.m3u8`,
    },
    headers: {
      label: 'Big Buck Bunny',
      subtitle: 'HLS through the header-checking proxy',
      mpv: `${proxy}/mux/x36xhzz/x36xhzz.m3u8`,
      web: `${proxy}/mux/x36xhzz/x36xhzz.m3u8`,
    },
    tracks: {
      label: 'Bipbop',
      subtitle: 'Apple advanced HLS · 3 audio renditions + subtitles',
      mpv: `${proxy}/apple/img_bipbop_adv_example_fmp4/master.m3u8`,
      web: `${proxy}/apple/img_bipbop_adv_example_fmp4/master.m3u8`,
    },
    mp4: {
      label: 'Sintel (trailer)',
      subtitle: 'Blender Foundation · MP4',
      mpv: `${proxy}/blender/durian/trailer/sintel_trailer-720p.mp4`,
      web: `${proxy}/blender/durian/trailer/sintel_trailer-720p.mp4`,
    },
  } satisfies Record<string, Source>;
  const pick = (key: string): Source => (sources as Record<string, Source>)[key] ?? sources.hls;

  const model = new PlayerModel();
  let videoEl = $state<HTMLVideoElement>();
  let menuOpen = $state(false);
  let tracksOpen = $state(false);
  let statsOpen = $state(false);
  let note = $state('');
  let srcKey = $state(page.url.searchParams.get('src') ?? 'hls');
  let engineKind = $state<'mpv' | 'hls.js'>('hls.js');
  const source = $derived(pick(srcKey));

  let mpv: MpvEngine | null = null;
  let web: HlsJsEngine | null = null;

  function engineFor(kind: 'mpv' | 'hls.js'): Engine {
    if (kind === 'mpv') return (mpv ??= new MpvEngine());
    return (web ??= new HlsJsEngine(videoEl!));
  }

  async function play(key = srcKey, kind = engineKind) {
    srcKey = key;
    engineKind = kind;
    menuOpen = false;
    const s = pick(key);
    document.documentElement.classList.toggle('video-under', kind === 'mpv');
    const request: PlayRequest = {
      url: kind === 'mpv' ? s.mpv : s.web,
      headers: testHeaders,
      userAgent: 'Yorin/0.0.1 (player spike)',
      referrer: 'https://yorin.app/',
      subtitles,
    };
    await model.open(engineFor(kind), request);
  }

  async function close() {
    await model.close();
    document.documentElement.classList.remove('video-under');
    void goto('/');
  }

  onMount(() => {
    // Like /dev/ds: dev and debug builds only.
    if (!(import.meta.env.DEV || import.meta.env.TAURI_ENV_DEBUG === 'true')) {
      void goto('/', { replaceState: true });
      return;
    }
    let cancelled = false;
    void (async () => {
      const wanted = page.url.searchParams.get('engine');
      const support = isTauri ? await mpvSupport() : null;
      const mpvOk = !!(support?.mpv && support.surface);
      if (!mpvOk && support) note = `hls.js fallback: ${support.reason ?? 'libmpv unavailable'}`;
      if (cancelled) return;
      await play(srcKey, wanted === 'hls.js' || !mpvOk ? 'hls.js' : 'mpv');
      void scriptedShot();
    })();
    return () => {
      cancelled = true;
      void model.close();
      document.documentElement.classList.remove('video-under');
    };
  });

  /** Scripted check: wait for playback, optionally pick tracks / open the panel, snapshot the window. */
  async function scriptedShot() {
    const q = page.url.searchParams;
    const shot = q.get('shot');
    const dir = q.get('dir');
    if (!shot || !dir || !isTauri) return;
    const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));
    for (let i = 0; i < 240 && !(model.phase === 'ready' && model.position > Number(q.get('at') ?? 6)); i++) {
      await sleep(250);
    }
    if (q.get('seek')) {
      await model.seek(Number(q.get('seek')));
      await sleep(2500);
    }
    if (q.get('audio')) await model.setAudio(Number(q.get('audio')));
    if (q.get('sub')) await model.setSubtitle(Number(q.get('sub')));
    if (q.get('stats')) statsOpen = true;
    if (q.get('panel') === 'tracks') tracksOpen = true;
    if (q.get('pause')) await model.togglePause();
    await sleep(1200);
    // Show the chrome as a pointer move would, so the shot has the controls.
    if (q.get('chrome'))
      document.querySelector('.player')?.dispatchEvent(new PointerEvent('pointermove', { bubbles: true }));
    await sleep(400);
    const { commands } = await import('$lib/ipc/bindings');
    const stats = await model.engine?.stats().catch(() => ({}));
    const state = {
      phase: model.phase,
      position: model.position,
      paused: model.paused,
      error: model.error,
      panel: !!document.querySelector('aside.panel'),
    };
    await commands.devLog(`${shot} ${JSON.stringify({ ...state, tracks: model.tracks, stats })}`);
    await commands.devSnapshot(`${dir}/${shot}.png`).catch((e) => console.error('snapshot', e));
  }
</script>

<svelte:head><title>Player · Yorin</title></svelte:head>

<PlayerView
  {model}
  title={source.label}
  subtitle={source.subtitle}
  onclose={close}
  bind:tracksOpen
  bind:statsOpen
>
  {#snippet video()}
    <video
      bind:this={videoEl}
      class="video"
      class:off={engineKind === 'mpv'}
      crossorigin="anonymous"
      playsinline
    ></video>
  {/snippet}
  {#snippet tools()}
    <div class="menu-wrap">
      <button
        class="tool"
        aria-label="Test streams"
        aria-expanded={menuOpen}
        onclick={() => (menuOpen = !menuOpen)}
      >
        <Clapperboard size={18} strokeWidth={2.2} />
      </button>
      {#if menuOpen}
        <div class="menu" role="menu">
          <p>Stream</p>
          {#each Object.entries(sources) as [key, s] (key)}
            <button role="menuitemradio" aria-checked={key === srcKey} onclick={() => play(key)}>
              <strong>{key}</strong><span>{s.subtitle}</span>
            </button>
          {/each}
          <p>Engine</p>
          {#each ['mpv', 'hls.js'] as const as kind (kind)}
            <button
              role="menuitemradio"
              aria-checked={kind === engineKind}
              onclick={() => play(srcKey, kind)}
            >
              <strong>{kind}</strong><span>
                {kind === 'mpv' ? 'native layer under the page' : 'MSE in the webview'}
              </span>
            </button>
          {/each}
          {#if note}<small>{note}</small>{/if}
        </div>
      {/if}
    </div>
  {/snippet}
</PlayerView>

<style>
  /* With mpv the frames are on a native layer below the webview: every page layer must stay transparent. */
  :global(html.video-under),
  :global(html.video-under body) {
    background: transparent !important;
  }
  :global(body:has(.video)) {
    background: #000;
  }
  .video {
    position: absolute;
    inset: 0;
    width: 100%;
    height: 100%;
    background: #000;
  }
  .video.off {
    display: none;
  }
  .menu-wrap {
    position: relative;
  }
  .tool {
    display: grid;
    place-items: center;
    width: 38px;
    height: 38px;
    border: 0;
    border-radius: 50%;
    background: transparent;
    color: #fff;
    cursor: pointer;
  }
  .tool:hover,
  .tool[aria-expanded='true'] {
    background: rgb(255 255 255 / 0.12);
  }
  .menu {
    position: absolute;
    top: 46px;
    right: -4px;
    z-index: 6;
    width: 300px;
    padding: 8px;
    border-radius: 16px;
    background: rgb(16 16 20 / 0.92);
    border: 1px solid rgb(255 255 255 / 0.12);
    box-shadow: 0 18px 50px rgb(0 0 0 / 0.5);
  }
  .menu p {
    margin: 8px 8px 4px;
    font: 600 11px/1 var(--font-sans);
    letter-spacing: 0.04em;
    text-transform: uppercase;
    color: rgb(255 255 255 / 0.5);
  }
  .menu button {
    display: grid;
    gap: 2px;
    width: 100%;
    padding: 8px 10px;
    border: 0;
    border-radius: 10px;
    background: transparent;
    color: #fff;
    text-align: left;
    cursor: pointer;
  }
  .menu button:hover,
  .menu button[aria-checked='true'] {
    background: rgb(255 255 255 / 0.1);
  }
  .menu strong {
    font: 650 13px/1.2 var(--font-sans);
  }
  .menu span,
  .menu small {
    font: 500 12px/1.3 var(--font-sans);
    color: rgb(255 255 255 / 0.6);
  }
  .menu small {
    display: block;
    padding: 6px 10px 2px;
  }
</style>
