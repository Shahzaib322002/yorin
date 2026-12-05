<script lang="ts">
  import { errorText } from '$lib/api';
  import Button from '$lib/ds/components/Button.svelte';
  import Icon from '$lib/ds/components/Icon.svelte';
  import { ui } from '$lib/stores/ui.svelte';
  import TrackerMark from './TrackerMark.svelte';
  import TrackingSheet from './TrackingSheet.svelte';
  import { trackingApi } from './index';
  import type { Owner, TitleTracking } from './types';

  /**
   * Tracker chips under a title's actions ("[AL] Watching · 5/28 · ★8 ✓"), with synced / queued / failed states.
   * Opening the page runs the two-way pull; a tracker ahead of the app asks once whether to catch up.
   */
  let {
    owner,
    localId,
    sheet = $bindable(false),
    linked = $bindable(0),
    oncaughtup,
  }: {
    owner: Owner;
    localId: number;
    sheet?: boolean;
    /** How many trackers this title is linked to (for the title page's Track button). */
    linked?: number;
    oncaughtup?: () => void;
  } = $props();

  let tracking = $state<TitleTracking | null>(null);
  let dismissedAhead = $state<number | null>(null);

  $effect(() => {
    const o = owner;
    const id = localId;
    let alive = true;
    void trackingApi
      .get(o, id)
      .then((t) => alive && (tracking = t))
      .then(() => trackingApi.pull(o, id))
      .then((t) => alive && (tracking = t))
      .catch(() => {});
    const off = trackingApi.onChanged(() => {
      void trackingApi
        .get(o, id)
        .then((t) => alive && (tracking = t))
        .catch(() => {});
    });
    return () => {
      alive = false;
      void off.then((f) => f());
    };
  });

  $effect(() => {
    linked = tracking?.links.length ?? 0;
  });

  const info = (id: string) => tracking?.trackers.find((t) => t.tracker === id);
  const ahead = $derived(
    tracking?.ahead && tracking.ahead.progress !== dismissedAhead ? tracking.ahead : null,
  );

  async function catchUp() {
    if (!tracking?.ahead) return;
    try {
      const n = await trackingApi.catchUp(owner, localId, tracking.ahead.progress);
      ui.toast({
        title: n ? `Marked ${n} as ${owner === 'manga' ? 'read' : 'watched'}` : 'Already caught up',
        icon: 'list-checks',
      });
      dismissedAhead = tracking.ahead.progress;
      oncaughtup?.();
    } catch (e) {
      ui.toast({ title: "Couldn't catch up", detail: errorText(e), tone: 'danger', icon: 'alert' });
    }
  }
</script>

{#if tracking && tracking.trackers.length}
  <div class="chips">
    {#each tracking.links as l (l.tracker)}
      {@const t = info(l.tracker)}
      <button
        type="button"
        class="chip"
        class:failed={l.state === 'failed'}
        onclick={() => (sheet = true)}
        title={l.error ?? `${t?.name ?? ''}: ${l.state === 'queued' ? 'waiting to sync' : 'synced'}`}
      >
        {#if t}<TrackerMark tracker={t.tracker} short={t.short} color={t.color} size={20} />{/if}
        <span class="st">{l.statusTitle}</span>
        <span class="dot" aria-hidden="true"></span>
        <span class="tabular">{l.progressLabel}</span>
        {#if l.scoreLabel}<span class="dot" aria-hidden="true"></span><span class="tabular">
            {l.scoreLabel}
          </span>{/if}
        {#if l.state === 'queued'}
          <span class="wait"><Icon name="clock" size={13} /></span>
        {:else if l.state === 'failed'}
          <span class="bad"><Icon name="alert" size={13} /></span>
        {:else}
          <span class="ok"><Icon name="check" size={13} stroke={2.6} /></span>
        {/if}
      </button>
    {/each}
    {#if !tracking.links.length}
      <button type="button" class="chip add" onclick={() => (sheet = true)}>
        <Icon name="list-checks" size={15} stroke={2} /><span>Track</span>
      </button>
    {:else if tracking.links.length < tracking.trackers.filter((t) => t.loggedIn).length}
      <button
        type="button"
        class="chip add"
        aria-label="Track on another service"
        onclick={() => (sheet = true)}
      >
        <Icon name="plus" size={14} stroke={2.2} />
      </button>
    {/if}
  </div>
  {#if ahead}
    {@const t = info(ahead.tracker)}
    <div class="ahead" role="status">
      {#if t}<TrackerMark tracker={t.tracker} short={t.short} color={t.color} size={28} />{/if}
      <span class="msg">{ahead.message}</span>
      <span class="acts">
        <Button size="sm" variant="ghost" onclick={() => (dismissedAhead = ahead.progress)}>Not now</Button>
        <Button size="sm" variant="mode" onclick={catchUp}>Catch up</Button>
      </span>
    </div>
  {/if}
{/if}

<TrackingSheet bind:open={sheet} {owner} {localId} bind:tracking />

<style>
  .chips {
    display: flex;
    flex-wrap: wrap;
    gap: 8px;
  }
  .chip {
    display: inline-flex;
    align-items: center;
    gap: 7px;
    max-width: 100%;
    height: 32px;
    padding: 0 12px 0 6px;
    border: none;
    border-radius: 999px;
    background: color-mix(in srgb, var(--color-card) 70%, transparent);
    box-shadow: 0 0 0 0.5px var(--color-separator);
    color: var(--color-text);
    font: inherit;
    font-size: 13px;
    font-weight: 600;
    white-space: nowrap;
    cursor: pointer;
    transition:
      background 140ms,
      transform 140ms var(--ease-spring);
  }
  .chip :global(.mark) {
    border-radius: 50%;
  }
  .chip:hover {
    background: var(--color-card);
  }
  .chip:active {
    transform: scale(0.97);
  }
  .chip.failed {
    box-shadow: 0 0 0 1px color-mix(in srgb, var(--color-danger) 45%, transparent);
  }
  .st {
    overflow: hidden;
    text-overflow: ellipsis;
  }
  .dot {
    width: 3px;
    height: 3px;
    border-radius: 50%;
    background: var(--color-text-3);
    flex: none;
  }
  .chip.add {
    padding: 0 14px 0 11px;
    color: var(--color-text-2);
  }
  .chip.add:hover {
    color: var(--color-text);
  }
  .wait {
    color: var(--color-warning);
    display: inline-flex;
  }
  .ok {
    color: var(--color-success);
    display: inline-flex;
  }
  .bad {
    color: var(--color-danger);
    display: inline-flex;
  }
  /* Wraps instead of overflowing: the title header clips anything wider than the column. */
  .ahead {
    display: flex;
    align-items: center;
    flex-wrap: wrap;
    gap: 8px 12px;
    max-width: 620px;
    margin-top: 10px;
    padding: 8px 8px 8px 10px;
    border-radius: 14px;
    background: color-mix(in srgb, var(--color-card) 78%, transparent);
    box-shadow:
      0 0 0 0.5px var(--color-separator),
      inset 3px 0 0 var(--mode-accent);
    font-size: 13px;
    font-weight: 500;
  }
  .msg {
    flex: 1 1 220px;
    min-width: 0;
    line-height: 1.35;
  }
  .acts {
    display: flex;
    gap: 6px;
    margin-left: auto;
  }
</style>
