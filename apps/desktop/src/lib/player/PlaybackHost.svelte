<script lang="ts">
  import Maximize2 from '@lucide/svelte/icons/maximize-2';
  import PictureInPicture2 from '@lucide/svelte/icons/picture-in-picture-2';
  import Pause from '@lucide/svelte/icons/pause';
  import Play from '@lucide/svelte/icons/play';
  import SkipForward from '@lucide/svelte/icons/skip-forward';
  import X from '@lucide/svelte/icons/x';
  import { untrack } from 'svelte';
  import { goto } from '$app/navigation';
  import { page } from '$app/state';
  import { commands } from '$lib/ipc/bindings';
  import { isTauri } from '$lib/platform';
  import { isPopout, playback } from './playback.svelte';

  /**
   * Where playback shows, in the root layout so it outlives pages (plan §1.5, §3.3). It owns the `<video>` hls.js
   * plays into (never moved in the DOM) and the corner mini player: `full` lays the video under `/watch`'s controls,
   * `mini` puts a 320×180 card in a corner of the app with hover controls (play/pause, seek, next, expand, pop out,
   * close). With mpv the frames come from the native surface under the page: the core moves it into the card's
   * rectangle (`player_surface`) and the app around it gets a transparent hole there (`html.mini-hole`, a clip path
   * on the shell), so the card's controls draw over the video as in the full player.
   */
  const W = 320;
  const H = 180;
  const MARGIN = 18;
  type Corner = 'br' | 'bl' | 'tr' | 'tl';
  const stored = (() => {
    try {
      return localStorage.getItem('yorin.mini.corner');
    } catch {
      return null;
    }
  })();
  let corner = $state<Corner>(['br', 'bl', 'tr', 'tl'].includes(stored ?? '') ? (stored as Corner) : 'br');
  let box = $state<HTMLDivElement>();
  let videoEl = $state<HTMLVideoElement>();
  let drag = $state<{ dx: number; dy: number } | null>(null);
  let dragFrom: { x: number; y: number; id: number } | null = null;
  let hover = $state(false);
  let vw = $state(typeof window !== 'undefined' ? window.innerWidth : 1280);
  let vh = $state(typeof window !== 'undefined' ? window.innerHeight : 800);

  const m = playback.model;
  const path = $derived(page.url.pathname);
  /** Pages the corner player stays off (they have no shell to cut a hole in, or are the player itself). */
  const hiddenHere = $derived(
    path.startsWith('/watch') || path.startsWith('/reader') || path.startsWith('/welcome'),
  );
  const mini = $derived(playback.mode === 'mini');
  const miniShown = $derived(mini && !hiddenHere);
  const mpv = $derived(playback.engineKind === 'mpv');

  $effect(() => {
    playback.init();
  });
  $effect(() => {
    playback.video = videoEl ?? null;
  });

  /** The card's rectangle in page pixels. */
  const rect = $derived.by(() => {
    const x = corner.endsWith('l') ? MARGIN : vw - W - MARGIN;
    const y = corner.startsWith('t') ? MARGIN + 36 : vh - H - MARGIN;
    return { x: x + (drag?.dx ?? 0), y: y + (drag?.dy ?? 0), width: W, height: H };
  });

  // The page classes: `video-under` (mpv full: the page is transparent), `video-full` (hls.js full: black), and
  // `mini-hole` with the clip path that leaves the card's rectangle open for the native video.
  // Only classes this host set are taken back (the debug `/dev/player` sets `video-under` itself).
  let owned = false;
  $effect(() => {
    const root = document.documentElement;
    if (playback.mode === 'off' && !owned) return;
    owned = playback.mode !== 'off';
    const full = playback.mode === 'full';
    root.classList.toggle('video-under', full && mpv);
    root.classList.toggle('video-full', full && !mpv);
    const hole = miniShown && mpv;
    root.classList.toggle('mini-hole', hole);
    // mpv still has its window under the page but nothing should show (the card is hidden): an opaque page. Windows
    // needs it: its page is otherwise transparent (Mica) and mpv's black window would show through.
    root.classList.toggle('video-behind', mpv && playback.mode !== 'off' && !full && !hole);
    if (hole) {
      const r = rect;
      const rad = 12;
      const ring = `M0 0H${vw}V${vh}H0Z`;
      const cut =
        `M${r.x + rad} ${r.y}h${r.width - 2 * rad}a${rad} ${rad} 0 0 1 ${rad} ${rad}v${r.height - 2 * rad}` +
        `a${rad} ${rad} 0 0 1 -${rad} ${rad}h-${r.width - 2 * rad}a${rad} ${rad} 0 0 1 -${rad} -${rad}` +
        `v-${r.height - 2 * rad}a${rad} ${rad} 0 0 1 ${rad} -${rad}Z`;
      root.style.setProperty('--mini-hole', `path(evenodd, "${ring} ${cut}")`);
    } else root.style.removeProperty('--mini-hole');
  });

  // The native surface follows the card (or fills the window again), throttled to a frame.
  let raf = 0;
  $effect(() => {
    if (!isTauri || !mpv || playback.mode === 'off') return;
    const target = miniShown ? { ...rect } : mini ? { x: -W * 2, y: -H * 2, width: W, height: H } : null;
    void m.phase; // a new session (next episode, failover) gets the rectangle again
    untrack(() => {
      cancelAnimationFrame(raf);
      raf = requestAnimationFrame(() => void commands.playerSurface(target).catch(() => {}));
    });
  });

  function down(e: PointerEvent) {
    if ((e.target as HTMLElement).closest('button, .seek')) return;
    dragFrom = { x: e.clientX, y: e.clientY, id: e.pointerId };
    box?.setPointerCapture(e.pointerId);
  }
  function move(e: PointerEvent) {
    if (!dragFrom || e.pointerId !== dragFrom.id) return;
    const dx = e.clientX - dragFrom.x;
    const dy = e.clientY - dragFrom.y;
    if (drag || Math.hypot(dx, dy) > 4) drag = { dx, dy };
  }
  function up(e: PointerEvent) {
    if (!dragFrom) return;
    const moved = drag;
    dragFrom = null;
    if (!moved) {
      // A plain click on the video toggles play, as in the full player.
      if (!(e.target as HTMLElement).closest('button, .seek')) void m.togglePause();
      return;
    }
    const cx = rect.x + W / 2;
    const cy = rect.y + H / 2;
    corner = `${cy < vh / 2 ? 't' : 'b'}${cx < vw / 2 ? 'l' : 'r'}` as Corner;
    drag = null;
    try {
      localStorage.setItem('yorin.mini.corner', corner);
    } catch {
      /* private mode */
    }
  }

  // The mini seek bar: click or drag to seek.
  let seekEl = $state<HTMLDivElement>();
  let scrub = $state<number | null>(null);
  let now = $state(0);
  $effect(() => {
    if (!miniShown || m.paused || m.phase !== 'ready') return;
    // A quarter-second step is enough for a 320 px bar.
    const timer = setInterval(() => (now = performance.now()), 250);
    return () => clearInterval(timer);
  });
  const fraction = $derived(
    m.duration > 0 ? Math.min(1, (scrub ?? m.livePosition(now || performance.now())) / m.duration) : 0,
  );
  function seekAt(e: PointerEvent) {
    const r = seekEl!.getBoundingClientRect();
    return Math.max(0, Math.min(1, (e.clientX - r.left) / r.width)) * m.duration;
  }

  // Window-level hand-overs: the pop-out asks its page to close; the main window takes playback back ("expand"),
  // and notifications route here.
  $effect(() => {
    if (!isTauri) return;
    let gone = false;
    const offs: (() => void)[] = [];
    void import('@tauri-apps/api/event').then(async ({ listen }) => {
      const add = async (name: string, fn: (payload: unknown) => void) => {
        const un = await listen(name, (e) => fn(e.payload));
        if (gone) un();
        else offs.push(un);
      };
      if (isPopout) {
        await add('popout-close', async () => {
          await playback.stop();
          await commands.playerPopoutClose(true).catch(() => {});
        });
      } else {
        await add('player-expand', (q) => void goto(`/watch?${String(q)}`));
      }
    });
    return () => {
      gone = true;
      offs.forEach((f) => f());
    };
  });
</script>

<svelte:window bind:innerWidth={vw} bind:innerHeight={vh} />

<div
  bind:this={box}
  class="pb"
  class:full={playback.mode === 'full'}
  class:mini={miniShown}
  class:away={mini && hiddenHere}
  class:dragging={!!drag}
  class:mpv
  style:left={miniShown ? `${rect.x}px` : null}
  style:top={miniShown ? `${rect.y}px` : null}
  role="region"
  aria-label={miniShown ? 'Mini player' : undefined}
  onpointerenter={() => (hover = true)}
  onpointerleave={() => (hover = false)}
  onpointerdown={miniShown ? down : undefined}
  onpointermove={miniShown ? move : undefined}
  onpointerup={miniShown ? up : undefined}
>
  <video bind:this={videoEl} class="pb-video" class:off={mpv} crossorigin="anonymous" playsinline></video>

  {#if miniShown}
    <div class="chrome" class:on={hover || m.paused || m.waiting}>
      <div class="top">
        <span class="title" title={playback.seriesTitle}>{playback.shortLabel}</span>
        {#if isTauri}
          <button class="ic" aria-label="Pop out" title="Pop out" onclick={() => void playback.popOut()}>
            <PictureInPicture2 size={15} strokeWidth={2.2} />
          </button>
        {/if}
        <button class="ic" aria-label="Expand" title="Expand" onclick={() => playback.expand()}>
          <Maximize2 size={15} strokeWidth={2.2} />
        </button>
        <button class="ic" aria-label="Close player" title="Close" onclick={() => void playback.stop()}>
          <X size={16} strokeWidth={2.4} />
        </button>
      </div>
      <div class="mid">
        <button class="play" aria-label={m.paused ? 'Play' : 'Pause'} onclick={() => void m.togglePause()}>
          {#if m.waiting}
            <span class="spin" aria-label="Loading"></span>
          {:else if m.paused || m.phase === 'ended'}
            <Play size={22} fill="currentColor" strokeWidth={0} />
          {:else}
            <Pause size={22} fill="currentColor" strokeWidth={0} />
          {/if}
        </button>
        {#if !playback.isMovie && playback.session?.next}
          <button class="ic big" aria-label="Next episode" title="Next episode" onclick={playback.goNext}>
            <SkipForward size={18} strokeWidth={2.2} />
          </button>
        {/if}
      </div>
      <div
        bind:this={seekEl}
        class="seek"
        role="slider"
        tabindex="-1"
        aria-label="Seek"
        aria-valuemin={0}
        aria-valuemax={Math.round(m.duration)}
        aria-valuenow={Math.round(m.position)}
        onpointerdown={(e) => {
          if (!m.duration) return;
          seekEl!.setPointerCapture(e.pointerId);
          scrub = seekAt(e);
        }}
        onpointermove={(e) => scrub != null && (scrub = seekAt(e))}
        onpointerup={() => {
          if (scrub != null) void m.seek(scrub);
          scrub = null;
        }}
      >
        <div class="bar"><div class="fill" style:width="{fraction * 100}%"></div></div>
      </div>
      {#if playback.p2pText}
        <span class="p2p tabular" class:warn={playback.p2pWarn}>{playback.p2pText}</span>
      {/if}
    </div>
    {#if playback.fatal}
      <div class="dead">{playback.fatal}</div>
    {/if}
  {/if}
</div>

<style>
  :global(html.video-under),
  :global(html.video-under body),
  :global(html.mini-hole),
  :global(html.mini-hole body) {
    background: transparent !important;
  }
  :global(html.video-behind body) {
    background: var(--color-bg) !important;
  }
  :global(html.video-full body) {
    background: #000;
  }
  /* The app's own background with the card's rectangle cut out, behind everything. */
  :global(html.mini-hole body::before) {
    content: '';
    position: fixed;
    inset: 0;
    z-index: -1;
    background: var(--color-bg);
    clip-path: var(--mini-hole);
  }
  :global(html.mini-hole .hole-host) {
    clip-path: var(--mini-hole);
  }

  .pb {
    display: none;
  }
  .pb.full {
    display: block;
    position: fixed;
    inset: 0;
    z-index: 0;
  }
  .pb.away {
    display: block;
    position: fixed;
    width: 1px;
    height: 1px;
    left: -10px;
    top: -10px;
    overflow: hidden;
  }
  .pb.mini {
    display: block;
    position: fixed;
    z-index: 60;
    width: 320px;
    height: 180px;
    border-radius: 12px;
    overflow: hidden;
    background: #000;
    box-shadow: 0 18px 50px rgb(0 0 0 / 0.45);
    cursor: grab;
    color: #fff;
    font-family: var(--font-sans);
    user-select: none;
    transition:
      left var(--dur-base) var(--ease-out),
      top var(--dur-base) var(--ease-out);
  }
  .pb.mini.mpv {
    /* The native video is under this rectangle. */
    background: transparent;
    box-shadow: none;
    outline: 1px solid rgb(255 255 255 / 0.08);
  }
  .pb.mini.dragging {
    transition: none;
    cursor: grabbing;
  }
  .pb-video {
    position: absolute;
    inset: 0;
    width: 100%;
    height: 100%;
    background: #000;
  }
  .pb-video.off {
    display: none;
  }
  .chrome {
    position: absolute;
    inset: 0;
    display: grid;
    grid-template-rows: auto 1fr auto;
    opacity: 0;
    transition: opacity var(--dur-base) var(--ease-out);
    background:
      linear-gradient(to bottom, rgb(0 0 0 / 0.65), transparent 56px),
      linear-gradient(to top, rgb(0 0 0 / 0.7), transparent 60px);
  }
  .chrome.on {
    opacity: 1;
  }
  .top {
    display: flex;
    align-items: center;
    gap: 2px;
    padding: 6px 6px 0 12px;
  }
  .title {
    flex: 1;
    min-width: 0;
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
    font: 600 12.5px/1.2 var(--font-sans);
  }
  .mid {
    display: flex;
    align-items: center;
    justify-content: center;
    gap: 14px;
  }
  .ic {
    display: grid;
    place-items: center;
    width: 30px;
    height: 30px;
    border: 0;
    border-radius: 50%;
    background: transparent;
    color: #fff;
    cursor: pointer;
  }
  .ic:hover {
    background: rgb(255 255 255 / 0.16);
  }
  .ic.big {
    width: 38px;
    height: 38px;
    background: rgb(28 28 34 / 0.55);
  }
  .play {
    display: grid;
    place-items: center;
    width: 48px;
    height: 48px;
    border-radius: 50%;
    border: 1px solid rgb(255 255 255 / 0.18);
    background: rgb(28 28 34 / 0.6);
    color: #fff;
    cursor: pointer;
  }
  .play:hover {
    background: rgb(255 255 255 / 0.92);
    color: #111;
  }
  .spin {
    width: 20px;
    height: 20px;
    border-radius: 50%;
    border: 2.5px solid rgb(255 255 255 / 0.3);
    border-top-color: #fff;
    animation: spin 0.9s linear infinite;
  }
  @keyframes spin {
    to {
      transform: rotate(360deg);
    }
  }
  .p2p {
    position: absolute;
    left: 10px;
    bottom: 26px;
    max-width: calc(100% - 20px);
    padding: 3px 8px;
    border-radius: 999px;
    background: rgb(28 28 34 / 0.6);
    color: rgb(255 255 255 / 0.85);
    font: 600 11px/1.2 var(--font-sans);
    white-space: nowrap;
    overflow: hidden;
    text-overflow: ellipsis;
  }
  .p2p.warn {
    color: #ffcc66;
  }
  .seek {
    padding: 10px 12px 10px;
    cursor: pointer;
  }
  .bar {
    height: 4px;
    border-radius: 2px;
    background: rgb(255 255 255 / 0.28);
    overflow: hidden;
  }
  .fill {
    height: 100%;
    background: #fff;
  }
  .dead {
    position: absolute;
    inset: auto 8px 30px;
    padding: 6px 10px;
    border-radius: 8px;
    background: rgb(16 16 20 / 0.9);
    font-size: 12px;
  }
</style>
