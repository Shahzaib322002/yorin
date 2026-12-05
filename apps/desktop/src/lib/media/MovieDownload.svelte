<script lang="ts">
  import { goto } from '$app/navigation';
  import Icon from '$lib/ds/components/Icon.svelte';
  import ProgressRing from '$lib/ds/components/ProgressRing.svelte';
  import { menuState, type MenuItem } from '$lib/ds/components/contextmenu.svelte';
  import { tooltip } from '$lib/ds/components/tooltip.svelte';
  import { downloads, formatBytes } from '$lib/downloads/store.svelte';
  import { downloadSourceLabel } from './download-streams';
  import { watchHref } from './format';
  import { downloadFlow } from './download-flow.svelte';
  import type { MediaKind } from './types';

  /**
   * The movie page's download control, next to Play: one pill that shows every state — Download, Queued,
   * Downloading 42 % (a ring), Paused, Downloaded · 1.4 GB, Failed — and opens the matching menu. A failed
   * download says why under the pill with Retry and "Choose source". The first download asks "Download from…";
   * the remembered source shows as a quiet line with "Change".
   */
  let {
    mediaId,
    kind,
    episodeId,
    title,
  }: { mediaId: number; kind: MediaKind; episodeId: number; title: string } = $props();

  const dl = $derived(downloads.of('episode', episodeId));
  const heading = $derived(`Download ${title} from…`);
  let source = $state<{ providerName: string; quality: string | null } | null>(null);
  $effect(() => {
    void downloadFlow.sources[mediaId];
    void downloadFlow.source(mediaId).then((s) => (source = s));
  });

  const label = $derived.by(() => {
    if (!dl) return 'Download';
    switch (dl.state) {
      case 'done':
        return dl.bytes ? `Downloaded · ${formatBytes(dl.bytes)}` : 'Downloaded';
      case 'failed':
        return 'Download failed';
      case 'downloading':
        return `Downloading · ${Math.round((dl.progress ?? 0) * 100)}%`;
      case 'paused':
        return `Paused · ${Math.round((dl.progress ?? 0) * 100)}%`;
      case 'preparing':
        return 'Preparing…';
      default:
        return dl.waiting ? `Waiting · ${dl.waiting}` : 'Queued';
    }
  });

  function menu(): MenuItem[] {
    const d = dl;
    if (!d) return [];
    const change = {
      label: 'Download from another source…',
      icon: 'layers',
      run: () => downloadFlow.choose(mediaId, [episodeId], heading),
    };
    if (d.state === 'done')
      return [
        { label: 'Play offline', icon: 'play', run: () => void goto(watchHref(episodeId)) },
        { label: 'Show in folder', icon: 'folder', run: () => downloads.reveal(d.id) },
        { label: 'Delete download', icon: 'trash', danger: true, run: () => downloads.remove([d.id]) },
      ];
    return [
      d.state === 'paused' || d.state === 'failed'
        ? {
            label: d.state === 'failed' ? 'Retry' : 'Resume',
            icon: 'play',
            run: () => downloads.resume([d.id]),
          }
        : { label: 'Pause', icon: 'pause', run: () => downloads.pause([d.id]) },
      change,
      { label: 'Cancel download', icon: 'close', danger: true, run: () => downloads.remove([d.id]) },
    ];
  }

  function click(e: MouseEvent) {
    if (!dl) {
      void downloadFlow.start(mediaId, kind, [episodeId], heading);
      return;
    }
    const r = (e.currentTarget as HTMLElement).getBoundingClientRect();
    menuState.show(menu(), r.left, r.bottom + 4);
  }
</script>

<div class="wrap">
  <button
    type="button"
    class="pill is-{dl?.state ?? 'none'}"
    onclick={click}
    use:tooltip={{ text: dl?.state === 'failed' && dl.error ? dl.error : label }}
  >
    <span class="face">
      {#if !dl}
        <Icon name="download" size={17} stroke={2.2} />
      {:else if dl.state === 'done'}
        <span class="check"><Icon name="check" size={12} stroke={3} /></span>
      {:else if dl.state === 'failed'}
        <Icon name="alert" size={17} stroke={2.2} />
      {:else if dl.state === 'downloading' || dl.state === 'paused'}
        <ProgressRing
          value={dl.progress ?? 0}
          size={20}
          stroke={2.4}
          color={dl.state === 'paused' ? 'var(--color-text-3)' : 'var(--mode-accent)'}
        />
      {:else}
        <ProgressRing value={0.25} size={20} stroke={2.4} color="var(--mode-accent)" indeterminate />
      {/if}
    </span>
    <span class="text">{label}</span>
    {#if dl && dl.state !== 'done' && dl.state !== 'failed'}
      <span class="line" style:width="{(dl.progress ?? 0) * 100}%"></span>
    {/if}
  </button>
</div>

{#if dl?.state === 'failed'}
  <div class="failnote" role="alert">
    <Icon name="alert" size={15} />
    <span class="why">{dl.error ?? 'The download stopped.'}</span>
    <button type="button" class="act" onclick={() => downloads.resume([dl.id])}>Retry</button>
    <button type="button" class="act" onclick={() => downloadFlow.choose(mediaId, [episodeId], heading)}>
      Choose source
    </button>
  </div>
{:else if source && kind !== 'anime'}
  <p class="src">
    Downloads from {downloadSourceLabel(source)} ·
    <button
      type="button"
      class="act"
      onclick={() => downloadFlow.changeSource(mediaId, [episodeId], heading)}
    >
      Change
    </button>
  </p>
{/if}

<style>
  .wrap {
    display: contents;
  }
  .pill {
    position: relative;
    overflow: hidden;
    flex: 0 0 auto;
    display: flex;
    align-items: center;
    justify-content: center;
    gap: 9px;
    height: 54px;
    padding: 0 20px;
    border-radius: 14px;
    border: 1px solid var(--color-hairline);
    background: var(--color-fill);
    color: var(--color-text);
    font-weight: 600;
    font-size: 14.5px;
    white-space: nowrap;
    transition:
      background var(--dur-fast),
      border-color var(--dur-fast);
  }
  .pill:hover {
    background: var(--color-hover);
  }
  /* State classes are `is-*`: a bare `.done` also matched the inner check's rule and squashed the pill into a
     20 px ellipse next to Sources. */
  .pill.is-done {
    color: var(--mode-accent);
  }
  .pill.is-failed {
    color: var(--color-danger, #e5484d);
    border-color: color-mix(in srgb, var(--color-danger, #e5484d) 40%, transparent);
  }
  .face {
    display: grid;
    place-items: center;
    width: 20px;
    height: 20px;
  }
  .check {
    display: grid;
    place-items: center;
    width: 20px;
    height: 20px;
    border-radius: 50%;
    background: color-mix(in srgb, var(--mode-accent) 18%, transparent);
  }
  .text {
    font-variant-numeric: tabular-nums;
  }
  .line {
    position: absolute;
    left: 0;
    bottom: 0;
    height: 3px;
    background: var(--mode-accent);
    transition: width 300ms linear;
  }
  .failnote {
    flex-basis: 100%;
    display: flex;
    align-items: center;
    gap: 8px;
    padding: 9px 12px;
    border-radius: 12px;
    background: color-mix(in srgb, var(--color-danger, #e5484d) 10%, transparent);
    color: var(--color-text);
    font-size: 13px;
  }
  .failnote :global(svg) {
    flex: none;
    color: var(--color-danger, #e5484d);
  }
  .why {
    flex: 1;
    min-width: 0;
  }
  .src {
    flex-basis: 100%;
    margin: 0;
    font-size: 12.5px;
    color: var(--color-text-3);
  }
  .act {
    border: none;
    background: none;
    padding: 2px 4px;
    font: inherit;
    font-weight: 600;
    color: var(--mode-accent);
    cursor: pointer;
    white-space: nowrap;
  }
  .act:hover {
    text-decoration: underline;
  }
</style>
