<script lang="ts">
  import { goto } from '$app/navigation';
  import { flip } from 'svelte/animate';
  import { slide } from 'svelte/transition';
  import { SvelteSet } from 'svelte/reactivity';
  import Badge from '$lib/ds/components/Badge.svelte';
  import Button from '$lib/ds/components/Button.svelte';
  import Card from '$lib/ds/components/Card.svelte';
  import Chip from '$lib/ds/components/Chip.svelte';
  import EmptyState from '$lib/ds/components/EmptyState.svelte';
  import Icon from '$lib/ds/components/Icon.svelte';
  import IconButton from '$lib/ds/components/IconButton.svelte';
  import Poster from '$lib/ds/components/Poster.svelte';
  import ProgressBar from '$lib/ds/components/ProgressBar.svelte';
  import ProgressRing from '$lib/ds/components/ProgressRing.svelte';
  import { fadeFast, reducedMotion } from '$lib/ds/components/motion';
  import Page from '$lib/components/Page.svelte';
  import ConfirmSheet from '$lib/manga/ConfirmSheet.svelte';
  import { commands, type StorageInfo } from '$lib/ipc/bindings';
  import { isTauri } from '$lib/platform';
  import { downloads, formatBytes, type DownloadItem } from '$lib/downloads/store.svelte';
  import TypeBadge from '$lib/downloads/TypeBadge.svelte';
  import {
    countByType,
    countLabel,
    downloadTypes,
    formatEta,
    formatSpeed,
    groupByTitle,
    loadFilter,
    matches,
    saveFilter,
    typeAccent,
    typeInfo,
    typeOf,
    type DownloadFilter,
    type TitleGroup,
  } from '$lib/downloads/view';
  import { libraryTitle } from '$lib/tracking/titles';

  /**
   * The downloads (plan §2.9, iOS "Video downloads"). A type filter (All · Movies · TV · Anime · Manga, remembered),
   * then what's running and waiting with progress, speed and time left (drag to reorder), then the finished
   * downloads per title with their cover, type, count and size, expanding to the episodes or chapters. Storage on
   * the right.
   */
  let storage = $state<StorageInfo | null>(null);
  let confirmAll = $state(false);
  /** The title whose downloads Delete asks about (kept while the sheet closes). */
  let confirmGroup = $state<TitleGroup<DownloadItem> | null>(null);
  let confirmGroupOpen = $state(false);
  let dragging = $state<number | null>(null);
  let filter = $state<DownloadFilter>(loadFilter());
  const expanded = new SvelteSet<string>();

  $effect(() => {
    downloads.start();
  });
  $effect(() => {
    void downloads.version;
    if (isTauri) void commands.downloadsStorage().then((s) => (storage = s));
  });

  function setFilter(f: DownloadFilter) {
    filter = f;
    saveFilter(f);
  }

  const counts = $derived(countByType(downloads.items));
  const active = $derived(downloads.active.filter((d) => matches(d, filter)));
  const groups = $derived(groupByTitle(downloads.finished.filter((d) => matches(d, filter))));
  const paused = $derived(downloads.prefs.downloads.paused);
  const limit = $derived(storage?.limitBytes ?? 0);
  const finishedBytes = $derived(downloads.finished.reduce((a, d) => a + (d.bytes ?? 0), 0));
  const used = $derived(storage?.usedBytes ?? finishedBytes);
  /** Space per type, for the storage bar. */
  const byType = $derived(
    downloadTypes
      .map((t) => ({
        ...t,
        bytes: downloads.finished.filter((d) => typeOf(d) === t.id).reduce((a, d) => a + (d.bytes ?? 0), 0),
      }))
      .filter((t) => t.bytes > 0),
  );
  const subtitle = $derived.by(() => {
    if (!downloads.items.length) return 'Read and watch without a connection';
    const parts: string[] = [];
    if (downloads.running) parts.push(`${downloads.running} downloading`);
    const waiting = downloads.active.length - downloads.running;
    if (waiting) parts.push(`${waiting} waiting`);
    parts.push(`${downloads.finished.length} downloaded`);
    if (used) parts.push(formatBytes(used));
    return parts.join(' · ');
  });

  const dur = (ms: number) => (reducedMotion() ? 0 : ms);

  function open(d: DownloadItem) {
    if (d.kind === 'chapter') void goto(`/reader?manga=${d.ownerId}&chapter=${d.targetId}`);
    else void goto(`/watch?episode=${d.targetId}`);
  }

  function openTitle(g: { kind: string; mode: string; ownerId: number }) {
    void goto(g.kind === 'chapter' ? `/manga/${g.ownerId}` : `/title/${g.mode}/${g.ownerId}`);
  }

  function toggle(key: string) {
    if (expanded.has(key)) expanded.delete(key);
    else expanded.add(key);
  }

  function drop(target: DownloadItem) {
    if (dragging === null || dragging === target.id) return;
    const order = downloads.active.map((d) => d.id).filter((id) => id !== dragging);
    order.splice(order.indexOf(target.id), 0, dragging);
    dragging = null;
    void downloads.reorder(order);
  }

  function status(d: DownloadItem): { text: string; tone: 'neutral' | 'danger' | 'primary' } | null {
    switch (d.state) {
      case 'preparing':
        return { text: 'Preparing', tone: 'neutral' };
      case 'queued':
        return { text: d.waiting ? `Waiting · ${d.waiting}` : 'Queued', tone: 'neutral' };
      case 'paused':
        return { text: 'Paused', tone: 'neutral' };
      case 'failed':
        return { text: 'Failed', tone: 'danger' };
      default:
        return null;
    }
  }

  function detail(d: DownloadItem): string {
    if (d.state === 'failed') return d.error ?? "The download didn't finish. Try again.";
    const parts: string[] = [];
    const bytes = d.bytes ?? 0;
    if (bytes > 0)
      parts.push(
        d.totalBytes && d.totalBytes > bytes
          ? `${formatBytes(bytes)} of ${formatBytes(d.totalBytes)}`
          : formatBytes(bytes),
      );
    if (d.state === 'downloading') {
      const speed = downloads.speeds[d.id];
      if (speed) parts.push(formatSpeed(speed));
      const eta = formatEta(d.totalBytes ? d.totalBytes - bytes : null, speed);
      if (eta) parts.push(eta);
    }
    if (!parts.length) {
      if (d.state === 'queued')
        return d.waiting ? 'Starts when you plug in or press Download now' : 'Up next';
      if (d.state === 'preparing') return 'Finding the files';
      if (d.state === 'paused') return 'Resume to continue';
    }
    return parts.join(' · ');
  }

  const emptyCopy: Record<Exclude<DownloadFilter, 'all'>, string> = {
    movie: 'Download a movie from its page to watch it without a connection.',
    tv: 'Download episodes from a show’s page, one at a time or a whole season.',
    anime: 'Download episodes from an anime’s page, one at a time or the next few.',
    manga: 'Download chapters from a manga’s page and read them offline.',
  };
</script>

<Page title="Downloads" {subtitle}>
  {#snippet actions()}
    <IconButton icon="folder" label="Show downloads folder" onclick={() => downloads.reveal(null)} />
  {/snippet}

  <div class="layout">
    <div class="queue">
      {#if downloads.items.length}
        <div class="filters" role="toolbar" aria-label="Filter by type">
          <Chip selected={filter === 'all'} onclick={() => setFilter('all')}>
            All <span class="n">{counts.all}</span>
          </Chip>
          {#each downloadTypes as t (t.id)}
            <Chip selected={filter === t.id} icon={t.icon} onclick={() => setFilter(t.id)}>
              {t.plural} <span class="n">{counts[t.id]}</span>
            </Chip>
          {/each}
        </div>
      {/if}

      {#if !downloads.items.length}
        <div class="empty-wrap" in:fadeFast>
          <EmptyState
            icon="downloads"
            title="Nothing downloaded yet"
            message="Download chapters from a manga page and episodes or movies from their pages. They read and play without a connection."
          >
            {#snippet actions()}
              <Button variant="primary" icon="library" onclick={() => goto('/library')}>Open Library</Button>
            {/snippet}
          </EmptyState>
        </div>
      {:else if !active.length && !groups.length && filter !== 'all'}
        {@const t = typeInfo(filter)}
        <div class="empty-wrap" in:fadeFast>
          <EmptyState
            icon={t.icon}
            title="No {t.plural === 'TV' ? 'TV shows' : t.plural.toLowerCase()} downloaded"
            message={emptyCopy[filter]}
          >
            {#snippet actions()}
              <Button variant="secondary" onclick={() => setFilter('all')}>Show all downloads</Button>
            {/snippet}
          </EmptyState>
        </div>
      {/if}

      {#if active.length}
        <section>
          <header class="sec">
            <h2 class="t-title3">
              {paused ? 'Paused' : downloads.running ? 'Downloading' : 'Waiting'}
            </h2>
            <Badge tone="neutral">{active.length}</Badge>
            <span class="spacer"></span>
            <Button
              variant="ghost"
              size="sm"
              icon={paused ? 'play' : 'pause'}
              onclick={() => downloads.pauseAll(!paused)}
            >
              {paused ? 'Resume all' : 'Pause all'}
            </Button>
          </header>
          <div class="list">
            {#each active as d (d.id)}
              {@const type = typeOf(d)}
              {@const st = status(d)}
              {@const name = libraryTitle(d.title, d.mode)}
              <div
                class="arow"
                class:dragging={dragging === d.id}
                class:failed={d.state === 'failed'}
                class:idle={d.state !== 'downloading' && d.state !== 'preparing'}
                style:--mode-accent={typeAccent[type]}
                draggable="true"
                role="listitem"
                ondragstart={() => (dragging = d.id)}
                ondragend={() => (dragging = null)}
                ondragover={(e) => e.preventDefault()}
                ondrop={() => drop(d)}
                animate:flip={{ duration: dur(260) }}
                transition:slide={{ duration: dur(220) }}
              >
                <span class="grip" aria-hidden="true"><Icon name="grip" size={14} /></span>
                <button class="thumb" onclick={() => openTitle(d)} aria-label="Open {name}">
                  <Poster src={d.cover} title={name} kind={type} />
                </button>
                <div class="body">
                  <div class="line">
                    <strong class="name">{name}</strong>
                    <TypeBadge {type} />
                  </div>
                  <div class="line sub">
                    <span class="t-footnote">{d.label}</span>
                    {#if st}<Badge tone={st.tone}>{st.text}</Badge>{/if}
                  </div>
                  <ProgressBar
                    value={d.progress ?? 0}
                    height={6}
                    color={d.state === 'failed'
                      ? 'var(--color-danger)'
                      : d.state === 'downloading' || d.state === 'preparing'
                        ? 'var(--mode-accent)'
                        : 'var(--color-text-3)'}
                    label="{name} progress"
                  />
                  <span class="meta t-caption" class:danger={d.state === 'failed'}>{detail(d)}</span>
                </div>
                <span class="pct">{Math.round((d.progress ?? 0) * 100)}<small>%</small></span>
                <div class="acts">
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
                  <IconButton icon="close" label="Cancel download" onclick={() => downloads.remove([d.id])} />
                </div>
              </div>
            {/each}
          </div>
        </section>
      {/if}

      {#if groups.length}
        <section>
          <header class="sec">
            <h2 class="t-title3">Downloaded</h2>
            <Badge tone="neutral">{groups.length}</Badge>
            <span class="spacer"></span>
            <span class="t-footnote t-2">Ready offline</span>
          </header>
          <div class="list">
            {#each groups as g (g.key)}
              {@const name = libraryTitle(g.title, g.mode)}
              {@const open1 = g.items[0]!}
              {@const many = g.items.length > 1 || g.type !== 'movie'}
              {@const isOpen = expanded.has(g.key)}
              <div
                class="group"
                class:open={isOpen}
                style:--mode-accent={typeAccent[g.type]}
                animate:flip={{ duration: dur(260) }}
                transition:slide={{ duration: dur(220) }}
              >
                <div class="ghead">
                  <button class="gthumb" onclick={() => openTitle(g)} aria-label="Open {name}">
                    <Poster src={g.cover} title={name} kind={g.type} />
                  </button>
                  <button
                    class="ginfo"
                    onclick={() => (many ? toggle(g.key) : openTitle(g))}
                    aria-expanded={many ? isOpen : undefined}
                  >
                    <strong class="name">{name}</strong>
                    <span class="gmeta">
                      <TypeBadge type={g.type} />
                      {#if many}<span>{countLabel(g.type, g.items.length)}</span><i>·</i>{/if}
                      <span>{formatBytes(g.bytes)}</span>
                      {#if g.quality}<i>·</i><span>{g.quality}</span>{/if}
                    </span>
                  </button>
                  <div class="acts">
                    <Button
                      variant="secondary"
                      size="sm"
                      icon={g.type === 'manga' ? 'book' : 'play'}
                      onclick={() => open(open1)}
                    >
                      {g.type === 'manga' ? 'Read' : 'Play'}
                    </Button>
                    <IconButton
                      icon="folder"
                      label="Show in folder"
                      size="sm"
                      onclick={() => downloads.reveal(open1.id)}
                    />
                    <IconButton
                      icon="trash"
                      label="Delete all of {name}"
                      size="sm"
                      onclick={() => {
                        confirmGroup = g;
                        confirmGroupOpen = true;
                      }}
                    />
                    {#if many}
                      <IconButton
                        icon="chevron-down"
                        label={isOpen ? 'Hide' : `Show ${countLabel(g.type, g.items.length)}`}
                        size="sm"
                        class="chev {isOpen ? 'up' : ''}"
                        onclick={() => toggle(g.key)}
                      />
                    {/if}
                  </div>
                </div>
                {#if many && isOpen}
                  <ul class="items" transition:slide={{ duration: dur(240) }}>
                    {#each g.items as d (d.id)}
                      <li class="irow">
                        <button class="iplay" onclick={() => open(d)}>
                          <span class="ico">
                            <Icon name={g.type === 'manga' ? 'book' : 'play'} size={13} stroke={2.2} />
                          </span>
                          <span class="ilabel">{d.label}</span>
                          <span class="t-caption t-2">
                            {formatBytes(d.bytes)}{#if d.quality && !g.quality}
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
                      </li>
                    {/each}
                  </ul>
                {/if}
              </div>
            {/each}
          </div>
        </section>
      {/if}
    </div>

    <Card padding={20}>
      <div class="storage">
        <ProgressRing
          value={limit > 0 ? Math.min(1, used / limit) : 0}
          size={76}
          stroke={7}
          color="var(--color-primary)"
        >
          <Icon name="storage" size={20} />
        </ProgressRing>
        <div>
          <strong class="used">{formatBytes(used)}</strong>
          <p class="t-footnote t-2">
            {limit > 0 ? `in use of ${formatBytes(limit)}` : 'in use · no storage limit'}
          </p>
        </div>
      </div>
      {#if byType.length}
        <div class="bar" aria-hidden="true">
          {#each byType as t (t.id)}
            <span style:flex-grow={t.bytes} style:background={typeAccent[t.id]}></span>
          {/each}
        </div>
        <ul class="legend">
          {#each byType as t (t.id)}
            <li>
              <i style:background={typeAccent[t.id]}></i>{t.plural}
              <span>{formatBytes(t.bytes)}</span>
            </li>
          {/each}
        </ul>
      {/if}
      {#if storage?.folder}
        <button class="folder t-footnote" title={storage.folder} onclick={() => downloads.reveal(null)}>
          <Icon name="folder" size={13} />
          <span>{storage.folder}</span>
        </button>
      {/if}
      <div class="cardacts">
        <Button variant="ghost" icon="sliders" full onclick={() => goto('/settings/downloads')}>
          Storage rules
        </Button>
        {#if downloads.finished.length}
          <Button variant="ghost" icon="trash" full onclick={() => (confirmAll = true)}>
            Remove all downloads
          </Button>
        {/if}
      </div>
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

<ConfirmSheet
  bind:open={confirmGroupOpen}
  title="Delete {confirmGroup ? countLabel(confirmGroup.type, confirmGroup.items.length).toLowerCase() : ''}?"
  message="The downloaded files of {confirmGroup
    ? libraryTitle(confirmGroup.title, confirmGroup.mode)
    : ''} are deleted from this computer. Your library and progress stay."
  confirm="Delete"
  onconfirm={() => {
    const g = confirmGroup;
    if (g) void downloads.removeTitle(g.kind as 'chapter' | 'episode', g.ownerId);
  }}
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
    gap: 26px;
    min-width: 0;
  }
  .filters {
    display: flex;
    flex-wrap: wrap;
    gap: 8px;
  }
  .n {
    font-variant-numeric: tabular-nums;
    opacity: 0.55;
    font-weight: 600;
  }
  .empty-wrap {
    padding: 24px 0;
  }
  section {
    display: flex;
    flex-direction: column;
    gap: 10px;
  }
  .sec {
    display: flex;
    align-items: center;
    gap: 8px;
    padding: 0 4px;
    min-height: 32px;
  }
  .sec h2 {
    margin: 0;
  }
  .spacer {
    flex: 1;
  }
  .list {
    display: flex;
    flex-direction: column;
    gap: 8px;
  }
  .name {
    min-width: 0;
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
    font-weight: 650;
  }

  /* The queue */
  .arow {
    position: relative;
    display: grid;
    grid-template-columns: 14px 48px minmax(0, 1fr) auto auto;
    align-items: center;
    gap: 14px;
    padding: 12px 14px 12px 8px;
    border-radius: var(--radius-lg);
    background: var(--color-card);
    box-shadow:
      0 0 0 0.5px var(--color-hairline),
      var(--shadow-1);
    transition:
      box-shadow var(--dur-base) var(--ease-out),
      transform var(--dur-base) var(--ease-out),
      opacity var(--dur-base);
  }
  .arow:hover {
    box-shadow:
      0 0 0 0.5px var(--color-hairline),
      var(--shadow-2);
  }
  .arow.failed {
    box-shadow:
      0 0 0 1px color-mix(in srgb, var(--color-danger) 45%, transparent),
      var(--shadow-1);
  }
  .arow.dragging {
    opacity: 0.45;
    transform: scale(0.99);
  }
  .grip {
    display: grid;
    place-items: center;
    color: var(--color-text-3);
    opacity: 0;
    cursor: grab;
    transition: opacity var(--dur-fast);
  }
  .arow:hover .grip {
    opacity: 1;
  }
  .thumb,
  .gthumb,
  .ginfo,
  .iplay,
  .folder {
    border: 0;
    background: none;
  }
  .thumb,
  .gthumb {
    display: block;
    padding: 0;
    border-radius: 8px;
    overflow: hidden;
    box-shadow: var(--shadow-1);
    transition: transform var(--dur-base) var(--ease-out);
  }
  .thumb:hover,
  .gthumb:hover {
    transform: scale(1.04);
  }
  .arow.idle .thumb {
    filter: saturate(0.6);
    opacity: 0.85;
  }
  .body {
    min-width: 0;
    display: flex;
    flex-direction: column;
    gap: 6px;
  }
  .line {
    display: flex;
    align-items: center;
    gap: 8px;
    min-width: 0;
  }
  .line.sub {
    color: var(--color-text-2);
  }
  .meta {
    color: var(--color-text-2);
    font-variant-numeric: tabular-nums;
    min-width: 0;
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
  }
  .meta.danger {
    color: var(--color-danger);
  }
  .pct {
    min-width: 52px;
    text-align: right;
    font-size: 22px;
    font-weight: 700;
    letter-spacing: -0.02em;
    font-variant-numeric: tabular-nums;
    color: var(--color-text);
  }
  .arow.idle .pct {
    color: var(--color-text-3);
  }
  .pct small {
    font-size: 13px;
    font-weight: 600;
    margin-left: 1px;
    color: var(--color-text-2);
  }
  .acts {
    display: flex;
    align-items: center;
    gap: 4px;
    flex: none;
  }

  /* Downloaded titles */
  .group {
    border-radius: var(--radius-lg);
    background: var(--color-card);
    box-shadow:
      0 0 0 0.5px var(--color-hairline),
      var(--shadow-1);
    overflow: hidden;
    transition: box-shadow var(--dur-base) var(--ease-out);
  }
  .group:hover,
  .group.open {
    box-shadow:
      0 0 0 0.5px var(--color-hairline),
      var(--shadow-2);
  }
  .ghead {
    display: grid;
    grid-template-columns: 56px minmax(0, 1fr) auto;
    align-items: center;
    gap: 16px;
    padding: 12px 14px 12px 12px;
  }
  .ginfo {
    display: flex;
    flex-direction: column;
    align-items: flex-start;
    gap: 7px;
    min-width: 0;
    text-align: left;
    padding: 6px 0;
  }
  .ginfo .name {
    max-width: 100%;
    font-size: 15.5px;
  }
  .gmeta {
    display: flex;
    align-items: center;
    flex-wrap: wrap;
    gap: 6px;
    font-size: 12.5px;
    color: var(--color-text-2);
    font-variant-numeric: tabular-nums;
  }
  .gmeta i {
    font-style: normal;
    color: var(--color-text-3);
  }
  .acts :global(.chev svg) {
    transition: transform var(--dur-slow) var(--ease-out);
  }
  .acts :global(.chev.up svg) {
    transform: rotate(180deg);
  }
  .items {
    list-style: none;
    margin: 0;
    padding: 4px 10px 10px 84px;
    border-top: 0.5px solid var(--color-hairline);
    background: color-mix(in srgb, var(--color-fill) 40%, transparent);
  }
  .irow {
    display: flex;
    align-items: center;
    gap: 2px;
    border-radius: var(--radius-sm);
    transition: background var(--dur-fast);
  }
  .irow:hover {
    background: var(--color-fill);
  }
  .iplay {
    flex: 1;
    min-width: 0;
    display: flex;
    align-items: center;
    gap: 10px;
    padding: 8px 8px;
    text-align: left;
  }
  .ico {
    display: grid;
    place-items: center;
    width: 24px;
    height: 24px;
    border-radius: 50%;
    flex: none;
    background: color-mix(in srgb, var(--mode-accent) 14%, transparent);
    color: var(--mode-accent);
    transition:
      background var(--dur-fast),
      color var(--dur-fast);
  }
  .irow:hover .ico {
    background: var(--mode-accent);
    color: #fff;
  }
  .ilabel {
    flex: 1;
    min-width: 0;
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
    font-size: 13.5px;
  }

  /* Storage */
  .storage {
    display: flex;
    align-items: center;
    gap: 16px;
    margin-bottom: 18px;
  }
  .used {
    font-size: 22px;
    font-weight: 700;
    letter-spacing: -0.02em;
  }
  .storage p {
    margin: 2px 0 0;
  }
  .bar {
    display: flex;
    gap: 2px;
    height: 8px;
    border-radius: 4px;
    overflow: hidden;
    margin-bottom: 12px;
    background: var(--color-fill-2);
  }
  .bar span {
    flex-basis: 0;
    min-width: 4px;
  }
  .legend {
    list-style: none;
    margin: 0 0 14px;
    padding: 0;
    display: flex;
    flex-direction: column;
    gap: 7px;
    font-size: 13px;
  }
  .legend li {
    display: flex;
    align-items: center;
    gap: 9px;
  }
  .legend i {
    width: 9px;
    height: 9px;
    border-radius: 3px;
    flex: none;
  }
  .legend span {
    margin-left: auto;
    color: var(--color-text-2);
    font-variant-numeric: tabular-nums;
  }
  .folder {
    display: flex;
    align-items: center;
    gap: 6px;
    width: 100%;
    padding: 6px 8px;
    margin-bottom: 8px;
    border-radius: var(--radius-sm);
    color: var(--color-text-3);
    text-align: left;
  }
  .folder:hover {
    background: var(--color-fill);
    color: var(--color-text-2);
  }
  .folder span {
    min-width: 0;
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
  }
  .cardacts {
    display: flex;
    flex-direction: column;
    gap: 2px;
  }
</style>
