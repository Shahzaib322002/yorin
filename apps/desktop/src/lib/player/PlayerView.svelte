<script lang="ts">
  import Captions from '@lucide/svelte/icons/captions';
  import ChevronLeft from '@lucide/svelte/icons/chevron-left';
  import Gauge from '@lucide/svelte/icons/gauge';
  import Info from '@lucide/svelte/icons/info';
  import Maximize from '@lucide/svelte/icons/maximize';
  import Minimize from '@lucide/svelte/icons/minimize';
  import Pause from '@lucide/svelte/icons/pause';
  import Play from '@lucide/svelte/icons/play';
  import RotateCcw from '@lucide/svelte/icons/rotate-ccw';
  import RotateCw from '@lucide/svelte/icons/rotate-cw';
  import Speaker from '@lucide/svelte/icons/speaker';
  import Volume2 from '@lucide/svelte/icons/volume-2';
  import VolumeX from '@lucide/svelte/icons/volume-x';
  import type { Snippet } from 'svelte';
  import { keys } from '$lib/keys/scopes.svelte';
  import { isMac, isTauri } from '$lib/platform';
  import { settings } from '$lib/settings/settings.svelte';
  import { outputIcons } from './output-icons';
  import { audioOutputs } from './output.svelte';
  import PlayerMenu, { type MenuItem } from './PlayerMenu.svelte';
  import SeekBar from './SeekBar.svelte';
  import SubtitleOverlay from './SubtitleOverlay.svelte';
  import TracksPanel from './TracksPanel.svelte';
  import type { SubtitleTools } from './subtitle-tools';
  import type { PlayerModel } from './model.svelte';

  /**
   * The player chrome, the approved iOS design on desktop (plan §3.3): top and bottom scrims, back + title on the
   * left and a glass capsule of tools on the right, big centred transport, the seek bar with elapsed and
   * remaining, and the action row. It draws nothing behind the video: with mpv the page is transparent and the
   * frames come from the native layer underneath.
   */
  let {
    model,
    title,
    subtitle = '',
    ontitle,
    onclose,
    video,
    tools,
    tracksOpen = $bindable(false),
    statsOpen = $bindable(false),
    actions,
    overlay,
    tracksExtra,
    subtitleTools,
    marks = [],
    keepAwake = false,
    loading = false,
  }: {
    model: PlayerModel;
    title: string;
    subtitle?: string;
    /** Clicking the title opens the title's page (playback continues in the corner player). */
    ontitle?: () => void;
    onclose?: () => void;
    video?: Snippet;
    tools?: Snippet;
    tracksOpen?: boolean;
    statsOpen?: boolean;
    /** More buttons in the action row (Episodes, Sources…). */
    actions?: Snippet;
    /** Always-visible layer over the video (skip pill, resume prompt, up next). */
    overlay?: Snippet;
    /** Extra rows at the end of the Audio & Subtitles panel ("More subtitles…"). */
    tracksExtra?: Snippet;
    /** Online subtitle searches and "Load subtitle file…" for the panel (the session's playback). */
    subtitleTools?: SubtitleTools;
    /** Skip segments drawn as notches on the seek bar (seconds). */
    marks?: { start: number; end: number; label: string }[];
    /** Keep the chrome up (a panel of the page is open). */
    keepAwake?: boolean;
    /** The page's loading screen is up: only the top bar (back, title) shows over it. */
    loading?: boolean;
  } = $props();

  const speeds = [0.5, 0.75, 1, 1.25, 1.5, 1.75, 2];
  let speedOpen = $state(false);
  let outputOpen = $state(false);
  let chrome = $state(true);
  let fullscreen = $state(false);
  let idle: ReturnType<typeof setTimeout> | undefined;
  let stats = $state<Record<string, string>>({});
  let muted = $state(false);
  let volumeBefore = 100;

  const keepChrome = $derived(
    model.paused || tracksOpen || speedOpen || outputOpen || keepAwake || model.phase !== 'ready',
  );

  function wake() {
    chrome = true;
    clearTimeout(idle);
    idle = setTimeout(() => {
      if (!keepChrome) chrome = false;
    }, 2500);
  }

  $effect(() => {
    if (keepChrome) chrome = true;
    else wake();
  });

  async function toggleFullscreen() {
    if (!isTauri) {
      if (document.fullscreenElement) await document.exitFullscreen();
      else await document.documentElement.requestFullscreen();
      fullscreen = !!document.fullscreenElement;
      return;
    }
    const { getCurrentWindow } = await import('@tauri-apps/api/window');
    const w = getCurrentWindow();
    fullscreen = !(await w.isFullscreen());
    await w.setFullscreen(fullscreen);
  }

  function toggleMute() {
    if (model.volume > 0) {
      volumeBefore = model.volume;
      muted = true;
      void model.setVolume(0);
    } else {
      muted = false;
      void model.setVolume(volumeBefore || 100);
    }
  }

  const speedItems = $derived<MenuItem[]>(
    speeds.map((s) => ({
      key: String(s),
      label: s === 1 ? 'Normal' : `${s}×`,
      tag: s === 1 ? '1×' : null,
      selected: model.speed === s,
    })),
  );

  // Sound output (Settings › Audio output, the same choice): only mpv can pick one, the webview plays to the system.
  const canPickOutput = $derived(model.engine?.kind === 'mpv');
  const outputItems = $derived<MenuItem[]>(
    audioOutputs.rows.map((r) => ({
      key: r.key,
      label: r.title,
      detail: r.detail,
      icon: outputIcons[r.kind],
      selected: r.selected,
      inert: r.missing,
    })),
  );
  function toggleMenu(which: 'speed' | 'output') {
    speedOpen = which === 'speed' ? !speedOpen : false;
    outputOpen = which === 'output' ? !outputOpen : false;
    if (outputOpen) void audioOutputs.refresh();
  }

  // Player shortcuts (plan §1.4): Space/K play, ←/→ 10 s, ↑/↓ volume, F full screen, C subtitles panel, I stats.
  $effect(() =>
    keys.push('player', [
      { combo: 'Space', run: () => void model.togglePause(), label: 'Play / pause' },
      { combo: 'K', run: () => void model.togglePause() },
      { combo: 'ArrowLeft', run: () => void model.seek(-10, true), label: 'Back 10 s' },
      { combo: 'ArrowRight', run: () => void model.seek(10, true), label: 'Forward 10 s' },
      { combo: 'ArrowUp', run: () => void model.setVolume(model.volume + 5), label: 'Volume up' },
      { combo: 'ArrowDown', run: () => void model.setVolume(model.volume - 5), label: 'Volume down' },
      { combo: 'F', run: () => void toggleFullscreen(), label: 'Full screen' },
      { combo: 'C', run: () => (tracksOpen = !tracksOpen), label: 'Audio & subtitles' },
      { combo: 'I', run: () => (statsOpen = !statsOpen), label: 'Stats' },
      { combo: 'Escape', run: () => (fullscreen ? void toggleFullscreen() : onclose?.()) },
    ]),
  );

  $effect(() => {
    if (!statsOpen || !model.engine) return;
    const engine = model.engine;
    const poll = async () => {
      stats = await engine.stats().catch(() => ({}));
    };
    void poll();
    const t = setInterval(poll, 1000);
    return () => clearInterval(t);
  });

  function stageClick(e: MouseEvent) {
    if (e.target === e.currentTarget) void model.togglePause();
  }
</script>

<div
  class="player"
  class:hidden={!chrome}
  class:mac={isMac}
  class:loading
  role="application"
  aria-label="Video player"
  onpointermove={wake}
>
  {@render video?.()}

  <div class="scrim" aria-hidden="true"></div>

  <SubtitleOverlay {model} style={settings.value.player.subtitles} lifted={chrome} />

  <!-- svelte-ignore a11y_click_events_have_key_events, a11y_no_static_element_interactions -->
  <div class="stage" onclick={stageClick} ondblclick={() => void toggleFullscreen()}>
    {#if model.phase === 'error'}
      <div class="message">
        <strong>Couldn't play this</strong>
        <span>{model.error}</span>
      </div>
    {:else}
      <div class="transport">
        <button class="side" aria-label="Back 10 seconds" onclick={() => model.seek(-10, true)}>
          <RotateCcw size={26} strokeWidth={2.2} /><small>10</small>
        </button>
        <button class="play" aria-label={model.paused ? 'Play' : 'Pause'} onclick={() => model.togglePause()}>
          {#if model.waiting}
            <span class="spinner" aria-label="Loading"></span>
          {:else if model.paused || model.phase === 'ended'}
            <Play size={30} fill="currentColor" strokeWidth={0} />
          {:else}
            <Pause size={30} fill="currentColor" strokeWidth={0} />
          {/if}
        </button>
        <button class="side" aria-label="Forward 10 seconds" onclick={() => model.seek(10, true)}>
          <RotateCw size={26} strokeWidth={2.2} /><small>10</small>
        </button>
      </div>
    {/if}
  </div>

  {@render overlay?.()}

  <header class="top" data-tauri-drag-region>
    <button class="icon" aria-label="Close player" onclick={() => onclose?.()}>
      <ChevronLeft size={20} strokeWidth={2.4} />
    </button>
    <div class="titles" data-tauri-drag-region>
      {#if ontitle}
        <button class="titlelink" title="Open the title page" onclick={() => ontitle?.()}>
          <strong>{title}</strong>
        </button>
      {:else}
        <strong>{title}</strong>
      {/if}
      {#if subtitle}<span>{subtitle}</span>{/if}
    </div>
    <div class="capsule">
      {@render tools?.()}
      <button
        class="icon plain"
        aria-label="Stats"
        aria-pressed={statsOpen}
        onclick={() => (statsOpen = !statsOpen)}
      >
        <Info size={18} strokeWidth={2.2} />
      </button>
    </div>
  </header>

  <footer class="bottom">
    <SeekBar {model} live={chrome} {marks} />
    <div class="actions">
      <div class="capsule">
        <div class="anchor">
          <button
            class="icon plain"
            class:wide={model.speed !== 1}
            aria-label="Playback speed"
            aria-haspopup="menu"
            aria-expanded={speedOpen}
            aria-pressed={speedOpen}
            title="Playback speed"
            onclick={() => toggleMenu('speed')}
          >
            <Gauge size={18} strokeWidth={2.2} />
            {#if model.speed !== 1}<span class="speed">{model.speed}×</span>{/if}
          </button>
          <PlayerMenu
            bind:open={speedOpen}
            title="Playback speed"
            items={speedItems}
            onpick={(k) => void model.setSpeed(Number(k))}
          />
        </div>
        {#if canPickOutput}
          <div class="anchor">
            <button
              class="icon plain"
              aria-label="Sound output"
              aria-haspopup="menu"
              aria-expanded={outputOpen}
              aria-pressed={outputOpen}
              title="Sound output"
              onclick={() => toggleMenu('output')}
            >
              <Speaker size={18} strokeWidth={2.2} />
            </button>
            <PlayerMenu
              bind:open={outputOpen}
              title="Sound output"
              items={outputItems}
              onpick={(k) => audioOutputs.pick(k)}
              wide
              note="Also in Settings › Anime, Movies & TV."
            />
          </div>
        {/if}
        <button
          class="icon plain"
          aria-label="Audio and subtitles"
          aria-pressed={tracksOpen}
          onclick={() => (tracksOpen = !tracksOpen)}
        >
          <Captions size={19} strokeWidth={2.2} />
        </button>
      </div>
      {@render actions?.()}
      <span class="engine">{model.engine?.kind ?? ''}</span>
      <div class="spacer"></div>
      <div class="capsule volume">
        <button class="icon plain" aria-label={muted ? 'Unmute' : 'Mute'} onclick={toggleMute}>
          {#if model.volume === 0}<VolumeX size={18} strokeWidth={2.2} />{:else}<Volume2
              size={18}
              strokeWidth={2.2}
            />{/if}
        </button>
        <input
          type="range"
          min="0"
          max={model.engine?.kind === 'mpv' ? 200 : 100}
          value={model.volume}
          aria-label="Volume"
          oninput={(e) => model.setVolume(+e.currentTarget.value)}
          style:--v="{(model.volume / (model.engine?.kind === 'mpv' ? 200 : 100)) * 100}%"
        />
        <button class="icon plain" aria-label="Full screen" onclick={toggleFullscreen}>
          {#if fullscreen}<Minimize size={17} strokeWidth={2.2} />{:else}<Maximize
              size={17}
              strokeWidth={2.2}
            />{/if}
        </button>
      </div>
    </div>
  </footer>

  {#if statsOpen}
    <dl class="stats" aria-label="Playback stats">
      {#each Object.entries(stats) as [k, v] (k)}
        <dt>{k}</dt>
        <dd>{v}</dd>
      {/each}
    </dl>
  {/if}

  <TracksPanel {model} bind:open={tracksOpen} extra={tracksExtra} tools={subtitleTools} />
</div>

<style>
  .player {
    position: fixed;
    inset: 0;
    overflow: hidden;
    color: #fff;
    font-family: var(--font-sans);
    user-select: none;
  }
  .player.hidden {
    cursor: none;
  }
  .scrim,
  .top,
  .bottom,
  .transport {
    transition: opacity var(--dur-base) var(--ease-out);
  }
  .hidden .scrim,
  .hidden .top,
  .hidden .bottom,
  .hidden .transport,
  .loading .bottom {
    opacity: 0;
    pointer-events: none;
  }
  /* The iOS scrims: dark top 150 px, a light veil, dark bottom 190 px (gradients, not blur). */
  .scrim {
    position: absolute;
    inset: 0;
    pointer-events: none;
    background:
      linear-gradient(to bottom, rgb(0 0 0 / 0.7), transparent 150px),
      linear-gradient(to top, rgb(0 0 0 / 0.8), transparent 190px), rgb(0 0 0 / 0.18);
  }
  .stage {
    position: absolute;
    inset: 0;
    display: grid;
    place-items: center;
  }
  .transport {
    display: flex;
    align-items: center;
    gap: 72px;
  }
  .play {
    display: grid;
    place-items: center;
    width: 76px;
    height: 76px;
    border-radius: 50%;
    border: 1px solid rgb(255 255 255 / 0.12);
    background: rgb(28 28 34 / 0.55);
    box-shadow: 0 4px 24px rgb(0 0 0 / 0.35);
    color: #fff;
    cursor: pointer;
    transition: transform var(--dur-fast) var(--ease-spring);
  }
  .play:hover {
    transform: scale(1.06);
  }
  .play:active {
    transform: scale(0.96);
  }
  .side {
    position: relative;
    display: grid;
    place-items: center;
    width: 52px;
    height: 52px;
    border: 0;
    background: transparent;
    color: #fff;
    cursor: pointer;
  }
  .side small {
    position: absolute;
    font: 700 9px/1 var(--font-sans);
    padding-top: 2px;
  }
  .spinner {
    width: 30px;
    height: 30px;
    border-radius: 50%;
    border: 3px solid rgb(255 255 255 / 0.25);
    border-top-color: #fff;
    animation: spin 0.8s linear infinite;
  }
  @keyframes spin {
    to {
      transform: rotate(360deg);
    }
  }
  .message {
    display: grid;
    gap: 6px;
    max-width: 420px;
    padding: 18px 22px;
    border-radius: 18px;
    background: rgb(16 16 20 / 0.84);
    border: 1px solid rgb(255 255 255 / 0.12);
    text-align: center;
    font-size: 14px;
  }
  .message span {
    color: rgb(255 255 255 / 0.7);
  }
  .top {
    position: absolute;
    top: 0;
    left: 0;
    right: 0;
    display: flex;
    align-items: center;
    gap: 10px;
    padding: 16px 28px;
  }
  .mac .top {
    padding-left: 92px; /* clear of the traffic lights */
  }
  .titles {
    flex: 1;
    min-width: 0;
    display: grid;
    gap: 2px;
  }
  .titles strong {
    font: 650 15px/1.2 var(--font-sans);
    white-space: nowrap;
    overflow: hidden;
    text-overflow: ellipsis;
  }
  .titles span {
    font: 500 12px/1.2 var(--font-sans);
    color: rgb(255 255 255 / 0.7);
  }
  .capsule {
    display: flex;
    align-items: center;
    gap: 2px;
    padding: 0 4px;
    border-radius: 999px;
    background: rgb(28 28 34 / 0.55);
    border: 1px solid rgb(255 255 255 / 0.12);
  }
  .icon {
    display: grid;
    place-items: center;
    width: 40px;
    height: 40px;
    border-radius: 50%;
    border: 1px solid rgb(255 255 255 / 0.12);
    background: rgb(28 28 34 / 0.55);
    color: #fff;
    cursor: pointer;
  }
  .icon.plain {
    width: 38px;
    height: 38px;
    border: 0;
    background: transparent;
  }
  .icon.plain:hover,
  .icon[aria-pressed='true'] {
    background: rgb(255 255 255 / 0.12);
  }
  /* A control-bar button with a menu above it (speed, sound output). */
  .anchor {
    position: relative;
  }
  /* The speed button says the speed when it isn't normal. */
  .icon.plain.wide {
    display: flex;
    gap: 6px;
    width: auto;
    padding: 0 12px 0 10px;
    border-radius: 999px;
  }
  .speed {
    font: 700 13px/1 var(--font-sans);
    font-variant-numeric: tabular-nums;
  }
  .bottom {
    position: absolute;
    left: 0;
    right: 0;
    bottom: 0;
    display: grid;
    gap: 10px;
    padding: 0 28px 14px;
  }
  .actions {
    display: flex;
    align-items: center;
    gap: 10px;
  }
  .spacer {
    flex: 1;
  }
  .engine {
    padding: 6px 10px;
    border-radius: 999px;
    font: 600 12px/1 var(--font-sans);
    font-variant-numeric: tabular-nums;
    color: rgb(255 255 255 / 0.45);
  }
  .volume input {
    width: 96px;
    height: 4px;
    margin: 0 6px;
    appearance: none;
    border-radius: 2px;
    background: linear-gradient(to right, #fff var(--v), rgb(255 255 255 / 0.25) var(--v));
    cursor: pointer;
  }
  .volume input::-webkit-slider-thumb {
    appearance: none;
    width: 12px;
    height: 12px;
    border-radius: 50%;
    background: #fff;
  }
  .stats {
    position: absolute;
    top: 76px;
    left: 28px;
    display: grid;
    grid-template-columns: auto auto;
    gap: 3px 12px;
    margin: 0;
    padding: 12px 14px;
    border-radius: 14px;
    background: rgb(10 10 12 / 0.78);
    border: 1px solid rgb(255 255 255 / 0.1);
    font: 500 11.5px/1.35 var(--font-mono);
  }
  .stats dt {
    color: rgb(255 255 255 / 0.55);
  }
  .stats dd {
    margin: 0;
  }
  .titlelink {
    all: unset;
    cursor: pointer;
    text-align: left;
  }
  .titlelink:hover strong {
    text-decoration: underline;
  }
</style>
