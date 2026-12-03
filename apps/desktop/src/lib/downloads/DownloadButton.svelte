<script lang="ts">
  import Icon from '$lib/ds/components/Icon.svelte';
  import ProgressRing from '$lib/ds/components/ProgressRing.svelte';
  import { menuState, type MenuItem } from '$lib/ds/components/contextmenu.svelte';
  import { tooltip } from '$lib/ds/components/tooltip.svelte';
  import { downloads, formatBytes, phaseLabel } from './store.svelte';

  /**
   * The download button of a chapter or episode row (iOS `MediaDownloadButton`): a dim arrow until something
   * happens, a ring while queued/downloading, a dim ring when paused, a red mark when failed and a filled check in
   * the accent when downloaded. Once started, a click opens the menu with the phase's actions.
   */
  let {
    kind,
    targetId,
    label,
    accent = 'var(--color-primary)',
    size = 30,
  }: {
    kind: 'chapter' | 'episode';
    targetId: number;
    label: string;
    accent?: string;
    size?: number;
  } = $props();

  const RING = 22;
  const item = $derived(downloads.of(kind, targetId));

  function actions(): MenuItem[] {
    const d = item;
    if (!d) return [];
    const list: MenuItem[] = [];
    if (d.state === 'paused' || d.state === 'failed')
      list.push({
        label: d.state === 'failed' ? 'Retry' : 'Resume',
        icon: 'play',
        run: () => downloads.resume([d.id]),
      });
    if (d.waiting)
      list.push({ label: 'Download now', icon: 'download', run: () => downloads.resume([d.id]) });
    if (d.state === 'queued' || d.state === 'downloading' || d.state === 'preparing')
      list.push({ label: 'Pause', icon: 'pause', run: () => downloads.pause([d.id]) });
    if (d.state === 'done') {
      list.push({ label: 'Show in folder', icon: 'folder', run: () => downloads.reveal(d.id) });
      list.push({
        label: 'Delete download',
        icon: 'trash',
        danger: true,
        run: () => downloads.remove([d.id]),
      });
    } else {
      list.push({
        label: 'Cancel download',
        icon: 'close',
        danger: true,
        run: () => downloads.remove([d.id]),
      });
    }
    return list;
  }

  function click(e: MouseEvent) {
    e.stopPropagation();
    e.preventDefault();
    if (!item) {
      downloads.start();
      void downloads.enqueue(kind, [targetId]);
      return;
    }
    const r = (e.currentTarget as HTMLElement).getBoundingClientRect();
    menuState.show(actions(), r.left, r.bottom + 4);
  }

  const tip = $derived(
    !item
      ? `Download ${label}`
      : item.state === 'done'
        ? `Downloaded · ${formatBytes(item.bytes)}`
        : phaseLabel(item),
  );
</script>

<button
  type="button"
  class="dl {item?.state ?? 'none'}"
  style:--accent={accent}
  style:--s="{size}px"
  aria-label={tip}
  use:tooltip={{ text: tip }}
  onclick={click}
>
  <!-- Every state is the same 22 px circle, so the button never jumps: outline arrow → ring → soft check. -->
  <span class="face">
    {#if !item}
      <span class="idle"><Icon name="arrow-down" size={13} stroke={2.4} /></span>
    {:else if item.state === 'done'}
      <span class="done"><Icon name="check" size={12} stroke={3} /></span>
    {:else if item.state === 'failed'}
      <span class="failed-mark"><Icon name="alert" size={13} stroke={2.4} /></span>
    {:else if item.state === 'downloading'}
      <ProgressRing value={item.progress ?? 0} size={RING} stroke={2.4} color={accent}>
        <span class="stop"></span>
      </ProgressRing>
    {:else if item.state === 'paused'}
      <ProgressRing value={item.progress ?? 0} size={RING} stroke={2.4} color="var(--color-text-3)">
        <Icon name="arrow-down" size={11} stroke={2.6} />
      </ProgressRing>
    {:else}
      <ProgressRing value={0.25} size={RING} stroke={2.4} color={accent} indeterminate />
    {/if}
  </span>
</button>

<style>
  .dl {
    flex: none;
    width: var(--s);
    height: var(--s);
    display: grid;
    place-items: center;
    border-radius: 50%;
    color: var(--color-text-3);
    transition:
      background var(--dur-fast),
      color var(--dur-fast);
  }
  .dl:hover {
    background: var(--color-hover);
    color: var(--color-text);
  }
  .face {
    width: 22px;
    height: 22px;
    display: grid;
    place-items: center;
  }
  .face > :global(*) {
    grid-area: 1 / 1;
  }
  .idle,
  .done,
  .failed-mark {
    width: 22px;
    height: 22px;
    border-radius: 50%;
    display: grid;
    place-items: center;
  }
  .idle {
    box-shadow: inset 0 0 0 1.6px currentColor;
  }
  .done {
    background: color-mix(in srgb, var(--accent) 18%, transparent);
    color: var(--accent);
  }
  .failed-mark {
    background: color-mix(in srgb, var(--color-danger, #e5484d) 16%, transparent);
    color: var(--color-danger, #e5484d);
  }
  .stop {
    width: 7px;
    height: 7px;
    border-radius: 1.5px;
    background: var(--accent);
  }
</style>
