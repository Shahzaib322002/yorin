<script lang="ts">
  import Check from '@lucide/svelte/icons/check';
  import Layers from '@lucide/svelte/icons/layers';
  import ListVideo from '@lucide/svelte/icons/list-video';
  import Maximize2 from '@lucide/svelte/icons/maximize-2';
  import Minimize2 from '@lucide/svelte/icons/minimize-2';
  import PictureInPicture2 from '@lucide/svelte/icons/picture-in-picture-2';
  import SkipForward from '@lucide/svelte/icons/skip-forward';
  import { onMount } from 'svelte';
  import { goto } from '$app/navigation';
  import { page } from '$app/state';
  import { keys } from '$lib/keys/scopes.svelte';
  import SourcePicker from '$lib/media/SourcePicker.svelte';
  import StreamList from '$lib/media/StreamList.svelte';
  import EpisodesPanel from '$lib/player/EpisodesPanel.svelte';
  import IntroScreen from '$lib/player/IntroScreen.svelte';
  import PlayerView from '$lib/player/PlayerView.svelte';
  import SidePanel from '$lib/player/SidePanel.svelte';
  import { formatTime } from '$lib/player/model.svelte';
  import { isPopout, playback } from '$lib/player/playback.svelte';
  import { skipLabel } from '$lib/player/logic';
  import { isSubtitleFile } from '$lib/player/subtitle-langs';
  import { isTauri } from '$lib/platform';
  import { mediaApi } from '$lib/media';
  import type { WatchChoices } from '$lib/media/types';

  /**
   * The player for an episode or a movie: `/watch?episode=<id>[&stream=<id>][&category=sub|dub][&t=<seconds>]`. The
   * approved iOS controls (PlayerView) over the window's playback (`playback.svelte.ts`, which keeps the media flow:
   * resume, skips, the watched rule and progress writes, failover, sub/dub, up next, media keys). Leaving with
   * "Mini player" keeps it playing in a corner of the app; "Pop out" moves it into its own always-on-top window
   * (`&popout=1` is that window, whose "Expand" hands it back to the main window).
   */
  const query = page.url.searchParams;
  const p = playback;
  const model = p.model;

  // The logo screen covers the player until the stream's first frame; a failover to another stream (a new session)
  // brings it back. Pausing later never does: it's latched per session.
  let startedSession = $state<string | null>(null);
  $effect(() => {
    if (p.session && model.ticking) startedSession = p.session.sessionId;
  });
  const intro = $derived(
    !p.fatal &&
      (model.phase !== 'error' || p.p2pHolding) &&
      (!p.session || startedSession !== p.session.sessionId),
  );

  let tracksOpen = $state(false);
  let statsOpen = $state(false);
  let episodesOpen = $state(false);
  let sourcesOpen = $state(false);
  /** "Switch source for this show" (anime): loaded when Sources opens. */
  let watch = $state<WatchChoices | null>(null);
  let switching = $state<string | null>(null);
  $effect(() => {
    const id = p.session?.mediaId;
    if (!sourcesOpen || id == null) return;
    void mediaApi
      .watchChoices(id)
      .then((w) => (watch = w))
      .catch(() => (watch = null));
  });

  async function switchSource(key: string) {
    if (switching || key === watch?.current) return;
    switching = key;
    await p.switchSource(key);
    switching = null;
    sourcesOpen = false;
  }
  /** Leaving for the corner player or the pop-out: the playback outlives this page. */
  let handingOver = false;

  async function close() {
    const href = p.leaveHref();
    await p.stop();
    if (isPopout) {
      if (isTauri) {
        const { commands } = await import('$lib/ipc/bindings');
        await commands.playerPopoutClose(true).catch(() => {});
      }
      return;
    }
    if (history.length > 1) history.back();
    else void goto(href);
  }

  function minimize() {
    handingOver = true;
    p.minimize();
  }

  /** The title in the top bar: its page, with playback carried on in the corner player. */
  function openTitle() {
    handingOver = true;
    p.minimize(true);
  }

  async function popOut() {
    handingOver = true;
    await p.popOut();
  }

  // Where to watch over the player (Play pressed with "Always ask", or the last source had nothing or failed).
  let askOpen = $state(false);
  $effect(() => {
    if (p.ask) askOpen = true;
  });

  function openSources() {
    tracksOpen = false;
    p.langNotice = null;
    sourcesOpen = true;
  }

  // A subtitle file dropped on the player loads like "Load subtitle file…" (Tauri gives real paths).
  let dropping = $state(false);
  $effect(() => {
    if (!isTauri) return;
    let off: (() => void) | undefined;
    let gone = false;
    void import('@tauri-apps/api/webview').then(async ({ getCurrentWebview }) => {
      const un = await getCurrentWebview().onDragDropEvent((e) => {
        const d = e.payload;
        if (d.type === 'enter') dropping = d.paths.some(isSubtitleFile);
        else if (d.type === 'leave') dropping = false;
        else if (d.type === 'drop') {
          dropping = false;
          const file = d.paths.find(isSubtitleFile);
          if (file) void p.loadSubtitleFile(file);
        }
      });
      if (gone) un();
      else off = un;
    });
    return () => {
      gone = true;
      off?.();
    };
  });

  $effect(() =>
    keys.push('watch', [
      { combo: 'N', run: () => p.goNext(), label: 'Next episode' },
      { combo: 'S', run: p.skipNow, label: 'Skip opening / ending' },
      { combo: 'E', run: () => !p.isMovie && (episodesOpen = !episodesOpen), label: 'Episodes' },
      ...(isPopout
        ? []
        : [
            { combo: 'M', run: minimize, label: 'Mini player' },
            { combo: 'Shift+Mod+P', run: () => void popOut(), label: 'Pop out the player' },
          ]),
    ]),
  );

  onMount(() => {
    const id = Number(query.get('episode') ?? 0);
    const t = query.get('t');
    if (p.active && p.episodeId === id) {
      // Back from the corner player: the same playback, now full size.
      p.mode = 'full';
    } else {
      void p.start({
        episodeId: id,
        streamId: query.get('stream'),
        category: (query.get('category') as 'sub' | 'dub' | null) ?? null,
        at: t != null && t !== '' ? Number(t) : null,
        engine: query.get('engine'),
        press: (query.get('press') as 'play' | 'ask' | null) ?? null,
        mediaId: query.get('media') ? Number(query.get('media')) : null,
      });
    }
    return () => {
      if (!handingOver && p.mode === 'full') void p.stop();
    };
  });
</script>

<svelte:head><title>{p.seriesTitle || 'Player'} · Yorin</title></svelte:head>

<PlayerView
  {model}
  title={p.seriesTitle || p.intro?.title || ''}
  loading={intro}
  subtitle={p.fatal ? '' : p.subtitleLabel}
  ontitle={isPopout ? undefined : openTitle}
  onclose={close}
  marks={p.marks}
  keepAwake={episodesOpen || sourcesOpen || p.countdown != null}
  bind:tracksOpen
  bind:statsOpen
  subtitleTools={p}
>
  {#snippet tools()}
    {#if isPopout}
      <button
        class="tool"
        aria-label="Back to the main window"
        title="Expand"
        onclick={() => void p.expandFromPopout()}
      >
        <Maximize2 size={17} strokeWidth={2.2} />
      </button>
    {:else}
      <button class="tool" aria-label="Mini player" title="Mini player (M)" onclick={minimize}>
        <Minimize2 size={17} strokeWidth={2.2} />
      </button>
      {#if isTauri}
        <button class="tool" aria-label="Pop out" title="Pop out (⇧⌘P)" onclick={() => void popOut()}>
          <PictureInPicture2 size={17} strokeWidth={2.2} />
        </button>
      {/if}
    {/if}
  {/snippet}

  {#snippet actions()}
    <div class="capsule">
      {#if !p.isMovie}
        <button
          class="tool"
          aria-label="Episodes"
          aria-pressed={episodesOpen}
          onclick={() => (episodesOpen = !episodesOpen)}
        >
          <ListVideo size={18} strokeWidth={2.2} />
        </button>
      {/if}
      <button
        class="tool"
        aria-label="Sources and quality"
        aria-pressed={sourcesOpen}
        onclick={() => (sourcesOpen = !sourcesOpen)}
      >
        <Layers size={18} strokeWidth={2.2} />
      </button>
      {#if !p.isMovie && p.session?.next}
        <button class="tool" aria-label="Next episode" onclick={p.goNext}>
          <SkipForward size={18} strokeWidth={2.2} />
        </button>
      {/if}
    </div>
    {#if p.session}
      <span class="quality" title={p.session.stream.raw ?? ''}>{p.badge}</span>
      {#if p.p2pText}
        <span
          class="p2pchip tabular"
          class:warn={p.p2pWarn}
          title="Peer-to-peer: downloaded from other people while you watch; your IP address is visible to them"
        >
          {p.p2pText}
        </span>
      {/if}
    {/if}
  {/snippet}

  {#snippet overlay()}
    {#if intro}
      <IntroScreen
        title={p.seriesTitle || p.intro?.title || ''}
        logoUrl={p.intro?.logoUrl}
        backdropUrl={p.intro?.backdropUrl}
        status={p.p2pLoading ?? p.p2pText}
      />
    {/if}
    {#if p.fatal}
      <div class="dead">
        <strong>Couldn't play this</strong>
        <span>{p.fatal}</span>
        <button class="btn" onclick={close}>Close</button>
      </div>
    {/if}
    {#if p.resumedAt != null}
      <div class="toast left">
        <span>Resumed at {formatTime(p.resumedAt)}</span>
        <button class="btn" onclick={() => void model.seek(0)}>Start over</button>
      </div>
    {:else if p.notice}
      <div class="toast left"><span>{p.notice}</span></div>
    {/if}
    {#if p.langNotice}
      <div class="toast lang" role="status">
        <span>{p.langNotice}</span>
        <button class="btn" onclick={openSources}>Sources</button>
      </div>
    {/if}
    {#if p.countdown != null && p.session?.next}
      <div class="upnext">
        <span class="lbl">Up next in {p.countdown}</span>
        <strong>{p.session.next.label}</strong>
        <div class="row">
          <button class="btn primary" onclick={p.goNext}>Play now</button>
          <button class="btn" onclick={p.cancelCountdown}>Cancel</button>
        </div>
      </div>
    {:else if p.pill}
      <button class="pill" onclick={p.skipNow}>
        {skipLabel(p.pill.type)}
        <SkipForward size={15} strokeWidth={2.4} />
      </button>
    {:else if p.showNext && p.session?.next}
      <button class="pill" onclick={p.goNext}>
        Next episode <SkipForward size={15} strokeWidth={2.4} />
      </button>
    {/if}
  {/snippet}

  {#snippet tracksExtra()}
    <section class="more">
      <h3>Source</h3>
      <button class="prow" onclick={openSources}>
        <Layers size={16} />
        <span>Switch source…</span>
        <span class="cur">{p.badge}</span>
      </button>
    </section>
  {/snippet}
</PlayerView>

{#if p.ask}
  <SourcePicker
    bind:open={askOpen}
    mediaId={p.ask.mediaId}
    episodeId={p.episodeId}
    heading={p.intro?.title ? `Where to watch ${p.intro.title}` : 'Where to watch'}
    category={p.category}
    autoplay={p.ask.autoplay}
    note={p.ask.note}
    onchoose={(s) => p.chooseFromSheet(s)}
    ondismiss={() => void close()}
  />
{/if}

{#if dropping}
  <div class="subdrop" aria-hidden="true">
    <div>
      <strong>Drop to load subtitles</strong><span>.srt, .vtt, .ass, .ssa, .sub or a zipped .srt</span>
    </div>
  </div>
{/if}

<SidePanel bind:open={episodesOpen} title="Episodes" width={420}>
  <EpisodesPanel
    episodes={p.episodes}
    playingId={p.episodeId}
    onplay={(id) => {
      episodesOpen = false;
      void p.playEpisode(id);
    }}
  />
</SidePanel>

<SidePanel bind:open={sourcesOpen} title="Sources" width={520}>
  {#if p.hasDub && !p.isMovie}
    <div class="seg" role="radiogroup" aria-label="Audio">
      {#each ['sub', 'dub'] as const as c (c)}
        <button
          role="radio"
          aria-checked={(p.category ?? 'sub') === c}
          class:on={(p.category ?? 'sub') === c}
          onclick={() => void p.switchCategory(c)}
        >
          {c === 'sub' ? 'Sub' : 'Dub'}
        </button>
      {/each}
    </div>
  {/if}
  {#if p.session}
    <StreamList
      streams={p.allStreams}
      providers={p.sourceProviders}
      pending={p.sourcesPending}
      onretry={() => p.refreshSources()}
      currentId={p.session.stream.id}
      tone="glass"
      onchoose={(s) => {
        if (s.id === p.session?.stream.id) return;
        sourcesOpen = false;
        void p.switchStream(s);
      }}
    />
  {/if}
  {#if watch?.choices.length}
    <h3 class="switch-head">Switch source for this show</h3>
    <div class="switch">
      {#each watch.choices as c (c.key)}
        <button
          class="switch-row"
          class:on={c.key === watch.current}
          disabled={switching != null}
          onclick={() => void switchSource(c.key)}
        >
          <span>{c.name}</span>
          {#if switching === c.key}<span class="hint">
              Switching…
            </span>{:else if c.key === watch.current}<Check size={16} />{/if}
        </button>
      {/each}
    </div>
  {/if}
</SidePanel>

<style>
  .subdrop {
    position: fixed;
    inset: 0;
    z-index: 50;
    display: grid;
    place-items: center;
    background: rgb(0 0 0 / 0.55);
    pointer-events: none;
  }
  .subdrop div {
    display: flex;
    flex-direction: column;
    align-items: center;
    gap: 6px;
    padding: 28px 40px;
    border: 2px dashed rgb(255 255 255 / 0.6);
    border-radius: 22px;
    color: #fff;
    font: 500 13px/1.3 var(--font-sans);
  }
  .subdrop strong {
    font-size: 18px;
  }
  .switch-head {
    margin: 18px 4px 6px;
    font-size: 12px;
    font-weight: 600;
    text-transform: uppercase;
    letter-spacing: 0.04em;
    color: rgb(255 255 255 / 0.55);
  }
  .switch {
    display: grid;
    gap: 2px;
  }
  .switch-row {
    display: flex;
    align-items: center;
    justify-content: space-between;
    padding: 10px 12px;
    border: 0;
    border-radius: 10px;
    background: transparent;
    color: inherit;
    font: inherit;
    text-align: left;
    cursor: pointer;
  }
  .switch-row:hover,
  .switch-row.on {
    background: rgb(255 255 255 / 0.08);
  }
  .switch-row .hint {
    color: rgb(255 255 255 / 0.6);
    font-size: 13px;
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
  .tool[aria-pressed='true'] {
    background: rgb(255 255 255 / 0.12);
  }
  .p2pchip {
    padding: 6px 10px;
    border-radius: 999px;
    background: rgb(28 28 34 / 0.55);
    border: 1px solid rgb(255 255 255 / 0.12);
    color: rgb(255 255 255 / 0.85);
    font: 600 12px/1 var(--font-sans);
    white-space: nowrap;
  }
  .p2pchip.warn {
    color: #ffcc66;
  }
  .quality {
    padding: 6px 10px;
    border-radius: 999px;
    background: rgb(28 28 34 / 0.55);
    border: 1px solid rgb(255 255 255 / 0.12);
    font: 700 12px/1 var(--font-sans);
  }
  .pill {
    position: absolute;
    right: 28px;
    bottom: 110px;
    z-index: 3;
    display: inline-flex;
    align-items: center;
    gap: 8px;
    height: 44px;
    padding: 0 20px;
    border-radius: 22px;
    border: 1px solid rgb(255 255 255 / 0.18);
    background: rgb(20 20 24 / 0.82);
    color: #fff;
    font: 650 14px/1 var(--font-sans);
    cursor: pointer;
    box-shadow: 0 10px 30px rgb(0 0 0 / 0.4);
  }
  .pill:hover {
    background: rgb(255 255 255 / 0.92);
    color: #111;
  }
  .toast {
    position: absolute;
    bottom: 110px;
    z-index: 3;
    display: flex;
    align-items: center;
    gap: 12px;
    padding: 8px 8px 8px 16px;
    border-radius: 16px;
    background: rgb(20 20 24 / 0.84);
    border: 1px solid rgb(255 255 255 / 0.12);
    color: #fff;
    font: 550 13.5px/1.2 var(--font-sans);
  }
  .toast.left {
    left: 28px;
  }
  .toast.lang {
    top: 84px;
    bottom: auto;
    left: 50%;
    transform: translateX(-50%);
  }
  .more .cur {
    margin-left: auto;
    font-size: 12px;
    color: rgb(255 255 255 / 0.55);
    white-space: nowrap;
  }
  .toast:not(:has(button)) {
    padding: 10px 16px;
  }
  .upnext {
    position: absolute;
    left: 28px;
    bottom: 110px;
    z-index: 3;
    display: grid;
    gap: 8px;
    width: 300px;
    padding: 16px;
    border-radius: 18px;
    background: rgb(20 20 24 / 0.9);
    border: 1px solid rgb(255 255 255 / 0.14);
    color: #fff;
  }
  .upnext .lbl {
    font: 600 12px/1 var(--font-sans);
    color: rgb(255 255 255 / 0.6);
    text-transform: uppercase;
    letter-spacing: 0.04em;
  }
  .upnext strong {
    font: 650 15px/1.3 var(--font-sans);
  }
  .row {
    display: flex;
    gap: 8px;
  }
  .btn {
    height: 34px;
    padding: 0 14px;
    border-radius: 17px;
    border: 1px solid rgb(255 255 255 / 0.16);
    background: rgb(255 255 255 / 0.1);
    color: #fff;
    font: 600 13px/1 var(--font-sans);
    cursor: pointer;
  }
  .btn.primary {
    background: #fff;
    color: #111;
    border-color: transparent;
  }
  .dead {
    position: absolute;
    top: 50%;
    left: 50%;
    transform: translate(-50%, -50%);
    z-index: 6;
    display: grid;
    justify-items: center;
    gap: 8px;
    max-width: 420px;
    padding: 20px 24px;
    border-radius: 18px;
    background: rgb(16 16 20 / 0.92);
    border: 1px solid rgb(255 255 255 / 0.12);
    color: #fff;
    text-align: center;
    font-size: 14px;
  }
  .dead span {
    color: rgb(255 255 255 / 0.7);
  }
  .seg {
    display: flex;
    gap: 4px;
    padding: 4px;
    margin: 0 6px 6px;
    border-radius: 12px;
    background: rgb(255 255 255 / 0.08);
  }
  .seg button {
    flex: 1;
    height: 30px;
    border: 0;
    border-radius: 9px;
    background: transparent;
    color: #fff;
    font: 600 13px/1 var(--font-sans);
    cursor: pointer;
  }
  .seg button.on {
    background: rgb(255 255 255 / 0.9);
    color: #111;
  }
  .more :global(.prow) {
    display: flex;
    align-items: center;
    gap: 10px;
    width: 100%;
    padding: 9px 10px;
    border: 0;
    border-radius: 12px;
    background: transparent;
    color: #fff;
    text-align: left;
    cursor: pointer;
    font: 500 14px/1.3 var(--font-sans);
  }
  .more :global(.prow:hover) {
    background: rgb(255 255 255 / 0.08);
  }
  .more h3 {
    margin: 14px 8px 6px;
    font: 600 12px/1 var(--font-sans);
    letter-spacing: 0.04em;
    text-transform: uppercase;
    color: rgb(255 255 255 / 0.55);
  }
</style>
