<script lang="ts">
  import { goto } from '$app/navigation';
  import Button from '$lib/ds/components/Button.svelte';
  import Card from '$lib/ds/components/Card.svelte';
  import EmptyState from '$lib/ds/components/EmptyState.svelte';
  import Icon from '$lib/ds/components/Icon.svelte';
  import IconButton from '$lib/ds/components/IconButton.svelte';
  import ProgressBar from '$lib/ds/components/ProgressBar.svelte';
  import ProgressRing from '$lib/ds/components/ProgressRing.svelte';
  import Page from '$lib/components/Page.svelte';
  import Cover from '$lib/manga/Cover.svelte';
  import ConfirmSheet from '$lib/manga/ConfirmSheet.svelte';
  import { commands, type StorageInfo } from '$lib/ipc/bindings';
  import { isTauri } from '$lib/platform';
  import { downloads, formatBytes, phaseLabel, type DownloadItem } from '$lib/downloads/store.svelte';
  import { libraryTitle } from '$lib/tracking/titles';

  /**
   * The download queue (plan §2.9, iOS "Video downloads"): what's running and waiting with Pause all / Resume all,
   * then the finished downloads grouped per title with the kind's accent, their space and Delete; storage on the
   * right. Drag a waiting item to reorder the queue.
   */
  let storage = $state<StorageInfo | null>(null);
  let confirmAll = $state(false);
  let dragging = $state<number | null>(null);

  $effect(() => {
    downloads.start();
  });
  $effect(() => {
    void downloads.version;
    if (isTauri) void commands.downloadsStorage().then((s) => (storage = s));
  });

  const accent = (mode: string) =>
    mode === 'manga' ? 'var(--mode-manga)' : mode === 'anime' ? 'var(--mode-anime)' : 'var(--mode-movies)';

  const groups = $derived.by(() => {
    const map: Record<
      string,
      {
        key: string;
        title: string;
        mode: string;
        ownerId: number;
        kind: string;
        items: DownloadItem[];
        bytes: number;
      }
    > = {};
    for (const d of downloads.finished) {
      const key = `${d.kind}:${d.ownerId}`;
      const g = map[key] ?? {
        key,
        title: libraryTitle(d.title, d.mode),
        mode: d.mode,
        ownerId: d.ownerId,
        kind: d.kind,
        items: [],
        bytes: 0,
      };
      g.items.push(d);
      g.bytes += d.bytes ?? 0;
      map[key] = g;
    }
    return Object.values(map).sort((a, b) => a.title.localeCompare(b.title));
  });

  const paused = $derived(downloads.prefs.downloads.paused);
  const limit = $derived(storage?.limitBytes ?? 0);

  function open(d: DownloadItem) {
    if (d.kind === 'chapter') void goto(`/reader?manga=${d.ownerId}&chapter=${d.targetId}`);
    else void goto(`/watch?episode=${d.targetId}`);
  }

  function openTitle(kind: string, mode: string, ownerId: number) {
    void goto(kind === 'chapter' ? `/manga/${ownerId}` : `/title/${mode}/${ownerId}`);
  }

  function drop(target: DownloadItem) {
    if (dragging === null || dragging === target.id) return;
    const order = downloads.active.map((d) => d.id).filter((id) => id !== dragging);
    order.splice(order.indexOf(target.id), 0, dragging);
    dragging = null;
    void downloads.reorder(order);
  }
</script>

<Page
  title="Downloads"
  subtitle="{downloads.active.length} in the queue · {downloads.finished.length} downloaded"
>
  {#snippet actions()}
    {#if downloads.active.length}
      <Button
        variant="secondary"
        icon={paused ? 'play' : 'pause'}
        onclick={() => downloads.pauseAll(!paused)}
      >
        {paused ? 'Resume all' : 'Pause all'}
      </Button>
    {/if}
    <IconButton icon="folder" label="Show downloads folder" onclick={() => downloads.reveal(null)} />
  {/snippet}

  <div class="layout">
    <div class="queue">
      {#if !downloads.items.length}
        <EmptyState
          icon="downloads"
          title="Nothing downloaded yet"
          message="Download chapters from a manga page and episodes or movies from their pages. They read and play without a connection."
        />
      {/if}

      {#if downloads.active.length}
        <h2 class="t-overline sec">
          {paused ? 'Paused' : downloads.running ? 'Downloading' : 'Waiting'}
        </h2>
        {#each downloads.active as d (d.id)}
          <div
            class="item"
            class:dragging={dragging === d.id}
            style:--mode-accent={accent(d.mode)}
            draggable="true"
            role="listitem"
            ondragstart={() => (dragging = d.id)}
            ondragend={() => (dragging = null)}
            ondragover={(e) => e.preventDefault()}
            ondrop={() => drop(d)}
          >
            <span class="thumb"><Cover src={d.cover} seed={d.title} /></span>
            <div class="main">
              <div class="line">
                <strong>{libraryTitle(d.title, d.mode)}</strong><span class="t-footnote t-2">{d.label}</span>
              </div>
              <ProgressBar
                value={d.progress ?? 0}
                height={5}
                label="{libraryTitle(d.title, d.mode)} progress"
              />
              <span class="state t-caption" class:failed={d.state === 'failed'}>
                {phaseLabel(d)}{#if (d.bytes ?? 0) > 0 && d.state !== 'failed'}
                  · {formatBytes(d.bytes)}{#if d.totalBytes && d.totalBytes > (d.bytes ?? 0)}
                    of ~{formatBytes(d.totalBytes)}{/if}{/if}
              </span>
            </div>
            {#if d.waiting}
              <!-- An automatic download held on battery / a metered connection: start it anyway. -->
              <IconButton
                icon="download"
                label="Download now"
                variant="filled"
                onclick={() => downloads.resume([d.id])}
              />
            {:else if d.state === 'paused' || d.state === 'failed'}
              <IconButton
                icon={d.state === 'failed' ? 'retry' : 'play'}
                label={d.state === 'failed' ? 'Retry' : 'Resume'}
                variant="filled"
                onclick={() => downloads.resume([d.id])}
              />
            {:else}
              <IconButton
                icon="pause"
                label="Pause"
                variant="filled"
                onclick={() => downloads.pause([d.id])}
              />
            {/if}
            <IconButton icon="close" label="Cancel" onclick={() => downloads.remove([d.id])} />
          </div>
        {/each}
      {/if}

      {#each groups as g (g.key)}
        <div class="group">
          <button class="gh" onclick={() => openTitle(g.kind, g.mode, g.ownerId)}>
            <i style:background={accent(g.mode)}></i>
            <strong>{g.title}</strong>
            <span class="t-footnote t-2">{g.items.length} · {formatBytes(g.bytes)}</span>
          </button>
          <IconButton
            icon="trash"
            label="Delete all of {g.title}"
            size="sm"
            onclick={() => downloads.removeTitle(g.kind as 'chapter' | 'episode', g.ownerId)}
          />
        </div>
        {#each g.items as d (d.id)}
          <div class="item done">
            <button class="main row" onclick={() => open(d)}>
              <span class="label">{d.label}</span>
              <span class="state t-caption">
                <Icon name="check-circle" size={13} />
                {formatBytes(d.bytes)}{#if d.quality}
                  · {d.quality}{/if}
              </span>
            </button>
            <IconButton
              icon="folder"
              label="Show in folder"
              size="sm"
              onclick={() => downloads.reveal(d.id)}
            />
            <IconButton
              icon="trash"
              label="Delete download"
              size="sm"
              onclick={() => downloads.remove([d.id])}
            />
          </div>
        {/each}
      {/each}
    </div>

    <Card padding={20}>
      <div class="storage">
        <ProgressRing
          value={limit > 0 ? Math.min(1, (storage?.usedBytes ?? 0) / limit) : 0}
          size={84}
          stroke={8}
          color="var(--color-primary)"
        >
          <Icon name="storage" size={22} />
        </ProgressRing>
        <div>
          <strong>{formatBytes(storage?.usedBytes ?? 0)} in use</strong>
          <p class="t-footnote t-2">
            {limit > 0 ? `Limit ${formatBytes(limit)}` : 'No storage limit'}
          </p>
        </div>
      </div>
      {#if storage?.titles.length}
        <div class="split">
          {#each storage.titles.slice(0, 3) as t (t.kind + t.ownerId)}
            <div>
              <i style:background={accent(t.mode)}></i>{libraryTitle(t.title, t.mode)}
              <span>{formatBytes(t.bytes)}</span>
            </div>
          {/each}
        </div>
      {/if}
      <p class="t-footnote t-3 folder" title={storage?.folder}>{storage?.folder ?? ''}</p>
      <Button variant="ghost" icon="sliders" full onclick={() => goto('/settings/downloads')}>
        Storage rules
      </Button>
      {#if downloads.finished.length}
        <Button variant="ghost" icon="trash" full onclick={() => (confirmAll = true)}>
          Remove all downloads
        </Button>
      {/if}
    </Card>
  </div>
</Page>

<ConfirmSheet
  bind:open={confirmAll}
  title="Remove all downloads?"
  message="Every downloaded chapter, episode and movie is deleted from this computer. Your library and progress stay."
  confirm="Remove all"
  onconfirm={() => downloads.remove(downloads.items.map((d) => d.id))}
/>

<style>
  .layout {
    display: grid;
    grid-template-columns: 1fr 300px;
    gap: 28px;
    align-items: start;
  }
  @media (max-width: 1180px) {
    .layout {
      grid-template-columns: 1fr;
    }
  }
  .queue {
    display: flex;
    flex-direction: column;
    gap: 8px;
    min-width: 0;
  }
  .sec {
    margin: 0 0 2px 4px;
  }
  .item {
    display: flex;
    align-items: center;
    gap: 14px;
    padding: 12px 14px;
    border-radius: var(--radius-lg);
    background: var(--color-card);
    box-shadow: 0 0 0 0.5px var(--color-hairline);
  }
  .item.dragging {
    opacity: 0.5;
  }
  .item.done {
    background: transparent;
    box-shadow: none;
    padding: 4px 14px 4px 34px;
  }
  .thumb {
    width: 40px;
    flex: none;
    --art-radius: 6px;
  }
  .main {
    flex: 1;
    min-width: 0;
    display: flex;
    flex-direction: column;
    gap: 7px;
  }
  .main.row {
    flex-direction: row;
    align-items: center;
    justify-content: space-between;
    text-align: left;
    padding: 6px 0;
  }
  .line {
    display: flex;
    align-items: baseline;
    gap: 10px;
    min-width: 0;
  }
  .line strong {
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
  }
  .state {
    display: flex;
    align-items: center;
    gap: 5px;
    color: var(--color-text-2);
  }
  .state.failed {
    color: var(--color-danger, #e5484d);
  }
  .group {
    display: flex;
    align-items: center;
    margin-top: 16px;
  }
  .gh {
    flex: 1;
    display: flex;
    align-items: center;
    gap: 10px;
    text-align: left;
    padding: 4px;
  }
  .gh i,
  .split i {
    width: 9px;
    height: 9px;
    border-radius: 3px;
    flex: none;
  }
  .storage {
    display: flex;
    align-items: center;
    gap: 16px;
    margin-bottom: 16px;
  }
  .split {
    display: flex;
    flex-direction: column;
    gap: 8px;
    margin-bottom: 12px;
    font-size: 13.5px;
  }
  .split div {
    display: flex;
    align-items: center;
    gap: 9px;
    min-width: 0;
  }
  .split span {
    margin-left: auto;
    color: var(--color-text-2);
    flex: none;
  }
  .folder {
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
    margin-bottom: 8px;
  }
</style>
