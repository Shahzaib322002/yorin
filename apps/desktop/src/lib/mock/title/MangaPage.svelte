<script lang="ts">
  import Artwork from '$lib/ds/components/Artwork.svelte';
  import Chip from '$lib/ds/components/Chip.svelte';
  import Icon from '$lib/ds/components/Icon.svelte';
  import IconButton from '$lib/ds/components/IconButton.svelte';
  import SearchField from '$lib/ds/components/SearchField.svelte';
  import Tabs from '$lib/ds/components/Tabs.svelte';
  import { contextMenu } from '$lib/ds/components/contextmenu.svelte';
  import { gridNav } from '$lib/ds/components/gridnav';
  import { chaptersFor, titles, type Title } from '$lib/mock/data';
  import { ui } from '$lib/stores/ui.svelte';
  import PosterCard from '$lib/components/PosterCard.svelte';
  import MetaLine from '$lib/components/title/MetaLine.svelte';
  import TitleActions from '$lib/components/title/TitleActions.svelte';

  /** The manga page: cover-forward, calm, the chapter list as the main surface (iOS details page). */
  let { item }: { item: Title } = $props();
  let tab = $state<'chapters' | 'details' | 'related'>('chapters');
  let filter = $state('');
  let expanded = $state(false);
  const chapters = $derived(
    chaptersFor(item).filter(
      (c) =>
        !filter || c.name.toLowerCase().includes(filter.toLowerCase()) || String(c.number).includes(filter),
    ),
  );
  const related = $derived(titles.filter((t) => t.kind === 'manga' && t.id !== item.id).slice(0, 6));
</script>

<div class="manga">
  <header class="head">
    <div class="backdrop" aria-hidden="true"><Artwork seed={item.id} ratio="16 / 9" rounded={false} /></div>
    <div class="inner">
      <div class="cover"><Artwork seed={item.id} /></div>
      <div class="info">
        <span class="eyebrow"><Icon name="manga" size={14} stroke={2.2} /> Manga · {item.source}</span>
        <h1 class="t-title1">{item.title}</h1>
        {#if item.native}<span class="native jp">{item.native}</span>{/if}
        <MetaLine
          score={item.score}
          parts={[item.by, String(item.year), item.status, `${item.total} chapters`]}
        />
        <p class="synopsis" class:clamp-3={!expanded}>
          {item.synopsis} The story widens with every volume, and the art keeps getting better.
        </p>
        <button type="button" class="more" onclick={() => (expanded = !expanded)}>
          {expanded ? 'Less' : 'More'}
        </button>
        <div class="chips">
          {#each item.genres as g (g)}<Chip>{g}</Chip>{/each}
        </div>
        <TitleActions
          {item}
          primary={item.progress >= item.total
            ? 'Read again'
            : item.progress
              ? `Continue ch. ${item.progress + 1}`
              : 'Start reading'}
        />
      </div>
    </div>
  </header>

  <div class="body">
    <div class="bar">
      <Tabs
        label="Sections"
        bind:value={tab}
        tabs={[
          { value: 'chapters', label: 'Chapters', count: item.total },
          { value: 'details', label: 'Details' },
          { value: 'related', label: 'Related' },
        ]}
      />
      {#if tab === 'chapters'}
        <div class="tools">
          <div class="filter"><SearchField bind:value={filter} placeholder="Filter chapters" /></div>
          <IconButton icon="sort" label="Sort" />
          <IconButton icon="filter" label="Scanlators" />
        </div>
      {/if}
    </div>

    {#if tab === 'chapters'}
      <div class="chapters" use:gridNav>
        {#each chapters as c (c.id)}
          <button
            type="button"
            class="ch"
            class:read={c.read}
            data-grid-item
            onclick={() => ui.toast({ title: 'The reader arrives in M1', detail: c.name })}
            use:contextMenu={[
              {
                label: c.read ? 'Mark unread' : 'Mark read',
                icon: 'check-circle',
                shortcut: 'M',
                run: () =>
                  ui.toast({ title: 'Marked', tone: 'success', action: { label: 'Undo', run: () => {} } }),
              },
              { label: 'Mark previous as read', icon: 'check', run: () => {} },
              { label: 'Download', icon: 'download', run: () => {} },
              { label: c.bookmarked ? 'Remove bookmark' : 'Bookmark', icon: 'bookmark', run: () => {} },
            ]}
          >
            <span class="num tabular">{c.number}</span>
            <span class="ch-main">
              <span class="ch-name">{c.name}</span>
              <span class="ch-sub">{c.date} · {c.scanlator}</span>
            </span>
            {#if c.bookmarked}<span class="bm"><Icon name="bookmark" size={15} fill /></span>{/if}
            {#if c.downloaded}<span class="dl" title="Downloaded">
                <Icon name="check-circle" size={16} />
              </span>{/if}
            {#if c.number === item.progress + 1}<span class="next">Next</span>{/if}
          </button>
        {/each}
      </div>
    {:else if tab === 'details'}
      <dl class="details">
        <div>
          <dt>Author</dt>
          <dd>{item.by}</dd>
        </div>
        <div>
          <dt>Status</dt>
          <dd>{item.status}</dd>
        </div>
        <div>
          <dt>Started</dt>
          <dd>{item.year}</dd>
        </div>
        <div>
          <dt>Source</dt>
          <dd>{item.source}</dd>
        </div>
        <div>
          <dt>Chapters</dt>
          <dd>{item.total}</dd>
        </div>
        <div>
          <dt>Read</dt>
          <dd>{item.progress} of {item.total}</dd>
        </div>
      </dl>
    {:else}
      <div class="related">
        {#each related as r (r.id)}<PosterCard item={r} subtitle={r.by} />{/each}
      </div>
    {/if}
  </div>
</div>

<style>
  .head {
    position: relative;
    padding: calc(var(--layout-titlebar) + 28px) var(--page-x) 36px;
    overflow: hidden;
    isolation: isolate;
  }
  .backdrop {
    position: absolute;
    inset: -80px;
    z-index: -2;
    filter: blur(70px) saturate(1.4);
    opacity: 0.55;
  }
  .backdrop :global(.art) {
    height: 100%;
  }
  .head::after {
    content: '';
    position: absolute;
    inset: 0;
    z-index: -1;
    background: linear-gradient(
      180deg,
      color-mix(in srgb, var(--color-bg) 30%, transparent),
      var(--color-bg) 92%
    );
  }
  .inner {
    display: grid;
    grid-template-columns: clamp(180px, 18vw, 250px) 1fr;
    gap: clamp(24px, 3vw, 44px);
    align-items: end;
    max-width: var(--layout-contentMax);
    margin: 0 auto;
  }
  .cover {
    border-radius: var(--radius-md);
    box-shadow:
      0 30px 60px -24px rgb(0 0 0 / 0.5),
      0 0 0 0.5px var(--color-hairline);
    animation: yorin-fade-up 0.6s var(--ease-spring) both;
  }
  .info {
    display: flex;
    flex-direction: column;
    gap: 8px;
    max-width: 760px;
    animation: yorin-fade-up 0.6s 60ms var(--ease-out) both;
  }
  .eyebrow {
    display: flex;
    align-items: center;
    gap: 6px;
    font-size: 12px;
    font-weight: 700;
    letter-spacing: 0.08em;
    text-transform: uppercase;
    color: var(--color-accent-text);
  }
  .native {
    font-size: 15px;
    color: var(--color-text-2);
    margin-top: -4px;
  }
  .info :global(.meta) {
    color: var(--color-text-2);
  }
  .info :global(.score) {
    color: var(--sys-orange);
  }
  .synopsis {
    font-size: 15px;
    line-height: 1.55;
    max-width: 640px;
    margin-top: 4px;
  }
  .more {
    align-self: flex-start;
    border: none;
    background: none;
    padding: 0;
    margin-top: -4px;
    color: var(--color-accent-text);
    font-weight: 600;
    font-size: 13px;
  }
  .chips {
    display: flex;
    gap: 6px;
    flex-wrap: wrap;
    margin: 4px 0 10px;
  }
  .body {
    padding: 0 var(--page-x) 72px;
    max-width: var(--layout-contentMax);
    margin: 0 auto;
    display: flex;
    flex-direction: column;
    gap: 18px;
  }
  .bar {
    position: relative;
  }
  .tools {
    position: absolute;
    right: 0;
    top: 0;
    display: flex;
    align-items: center;
    gap: 4px;
  }
  .filter {
    width: 220px;
  }
  .chapters {
    display: grid;
    grid-template-columns: repeat(auto-fill, minmax(420px, 1fr));
    gap: 2px 24px;
  }
  .ch {
    display: flex;
    align-items: center;
    gap: 16px;
    height: 58px;
    padding: 0 14px;
    border: none;
    border-radius: 12px;
    background: none;
    text-align: left;
    transition: background var(--dur-fast);
  }
  .ch:hover {
    background: var(--color-hover);
  }
  .num {
    width: 36px;
    font-size: 15px;
    font-weight: 700;
    color: var(--color-text-2);
    text-align: right;
  }
  .ch-main {
    flex: 1;
    min-width: 0;
    display: flex;
    flex-direction: column;
  }
  .ch-name {
    font-weight: 600;
    font-size: 14px;
    white-space: nowrap;
    overflow: hidden;
    text-overflow: ellipsis;
  }
  .ch-sub {
    font-size: 12px;
    color: var(--color-text-2);
  }
  .read .ch-name,
  .read .num {
    color: var(--color-text-3);
    font-weight: 500;
  }
  .bm {
    color: var(--color-accent-text);
  }
  .dl {
    color: var(--color-text-3);
  }
  .next {
    height: 22px;
    padding: 0 9px;
    border-radius: 11px;
    background: var(--color-primary-soft);
    color: var(--color-accent-text);
    font-size: 11.5px;
    font-weight: 700;
    line-height: 22px;
  }
  .details {
    display: grid;
    grid-template-columns: repeat(auto-fill, minmax(220px, 1fr));
    gap: 12px;
    margin: 0;
  }
  .details div {
    padding: 14px 16px;
    border-radius: var(--radius-lg);
    background: var(--color-card);
  }
  dt {
    font-size: 12px;
    color: var(--color-text-2);
  }
  dd {
    margin: 2px 0 0;
    font-weight: 600;
  }
  .related {
    display: grid;
    grid-template-columns: repeat(auto-fill, minmax(150px, 1fr));
    gap: 24px 20px;
  }
</style>
