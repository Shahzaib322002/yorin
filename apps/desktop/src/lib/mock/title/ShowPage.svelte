<script lang="ts">
  import Artwork from '$lib/ds/components/Artwork.svelte';
  import Icon from '$lib/ds/components/Icon.svelte';
  import IconButton from '$lib/ds/components/IconButton.svelte';
  import ProgressBar from '$lib/ds/components/ProgressBar.svelte';
  import Segmented from '$lib/ds/components/Segmented.svelte';
  import Tabs from '$lib/ds/components/Tabs.svelte';
  import { contextMenu } from '$lib/ds/components/contextmenu.svelte';
  import { gridNav } from '$lib/ds/components/gridnav';
  import { episodesFor, formatLeft, sampleCast, titles, type Title } from '$lib/mock/data';
  import { ui } from '$lib/stores/ui.svelte';
  import Hero from '$lib/components/Hero.svelte';
  import PosterCard from '$lib/components/PosterCard.svelte';
  import MetaLine from '$lib/components/title/MetaLine.svelte';
  import TitleActions from '$lib/components/title/TitleActions.svelte';

  /** The show page (anime and TV): the approved iOS layout, Episodes / Cast / Relations / Details. */
  let { item }: { item: Title } = $props();
  const mode = $derived(item.kind === 'anime' ? 'anime' : 'movies');
  let tab = $state<'episodes' | 'cast' | 'related' | 'details'>('episodes');
  let season = $state('1');
  const episodes = $derived(episodesFor(item));
  const next = $derived(episodes.find((e) => !e.watched));
  const related = $derived(titles.filter((t) => t.kind === item.kind && t.id !== item.id).slice(0, 6));
</script>

<Hero {item} {mode} height={500}>
  <span class="eyebrow">
    <Icon name={item.kind === 'anime' ? 'anime' : 'movies'} size={14} stroke={2.2} />
    {item.kind === 'anime' ? 'Anime' : 'TV series'} · {item.by}
  </span>
  <h1 class="t-display title">{item.title}</h1>
  {#if item.native}<span class="native jp">{item.native}</span>{/if}
  <MetaLine
    score={item.score}
    parts={[String(item.year), item.status, `${item.total} episodes`, item.genres.slice(0, 2).join(', ')]}
  />
  <p class="synopsis clamp-2">{item.synopsis}</p>
  <TitleActions
    {item}
    glass
    primary={next
      ? `${next.progress ? 'Resume' : 'Play'} E${next.number}${item.left && next.progress ? ' · ' + formatLeft(item.left) : ''}`
      : 'Watch again'}
  />
</Hero>

<div class="body">
  <div class="bar">
    <Tabs
      label="Sections"
      bind:value={tab}
      tabs={[
        { value: 'episodes', label: 'Episodes', count: item.total },
        { value: 'cast', label: 'Cast' },
        { value: 'related', label: 'Relations' },
        { value: 'details', label: 'Details' },
      ]}
    />
    {#if tab === 'episodes'}
      <div class="tools">
        <Segmented
          label="Season"
          size="sm"
          bind:value={season}
          options={[
            { value: '1', label: 'Season 1' },
            { value: '2', label: 'Season 2' },
          ]}
        />
        <IconButton icon="sliders" label="Display options" />
      </div>
    {/if}
  </div>

  {#if tab === 'episodes'}
    <div class="episodes" use:gridNav>
      {#each episodes as e (e.id)}
        <button
          type="button"
          class="ep"
          class:watched={e.watched}
          class:upcoming={!!e.upcoming}
          data-grid-item
          onclick={() =>
            ui.toast({ title: 'The player arrives in M2', detail: `Episode ${e.number} · ${e.name}` })}
          use:contextMenu={[
            {
              label: e.watched ? 'Mark unwatched' : 'Mark watched',
              icon: 'check-circle',
              shortcut: 'M',
              run: () =>
                ui.toast({ title: 'Marked', tone: 'success', action: { label: 'Undo', run: () => {} } }),
            },
            { label: 'Mark previous as watched', icon: 'check', run: () => {} },
            { label: 'Choose source…', icon: 'layers', run: () => {} },
            { label: 'Download', icon: 'download', run: () => {} },
          ]}
        >
          <span class="still">
            <Artwork seed="{item.id}-e{e.number}" ratio="16 / 9" />
            {#if e.watched}<span class="seen"><Icon name="check" size={13} stroke={3} /></span>{/if}
            <span class="dur tabular">{e.runtime} min</span>
            {#if e.progress}<span class="p">
                <ProgressBar value={e.progress} height={3} track="rgb(255 255 255 / 0.3)" />
              </span>{/if}
            <span class="play"><Icon name="play" size={16} fill /></span>
          </span>
          <span class="ep-text">
            <span class="ep-num">
              Episode {e.number}{#if e.upcoming}
                · <em>{e.upcoming}</em>{/if}
            </span>
            <span class="ep-name">{e.name}</span>
            <span class="ep-sub">{e.aired}</span>
          </span>
        </button>
      {/each}
    </div>
  {:else if tab === 'cast'}
    <div class="cast">
      {#each sampleCast as c (c.name)}
        <div class="person">
          <span class="avatar" style:--h={(c.name.length * 37) % 360}>
            {c.name
              .split(' ')
              .map((w) => w[0])
              .join('')}
          </span>
          <span class="pn">{c.name}</span>
          <span class="pr">
            {c.role}{#if c.native}
              · <span class="jp">{c.native}</span>{/if}
          </span>
        </div>
      {/each}
    </div>
  {:else if tab === 'related'}
    <div class="related">
      {#each related as r (r.id)}<PosterCard item={r} subtitle={`${r.year} · ${r.genres[0]}`} />{/each}
    </div>
  {:else}
    <dl class="details">
      <div>
        <dt>Studio</dt>
        <dd>{item.by}</dd>
      </div>
      <div>
        <dt>Status</dt>
        <dd>{item.status}</dd>
      </div>
      <div>
        <dt>Year</dt>
        <dd>{item.year}</dd>
      </div>
      <div>
        <dt>Episodes</dt>
        <dd>{item.total} × {item.runtime} min</dd>
      </div>
      <div>
        <dt>Source</dt>
        <dd>{item.source}</dd>
      </div>
      <div>
        <dt>Watched</dt>
        <dd>{item.progress} of {item.total}</dd>
      </div>
    </dl>
  {/if}
</div>

<style>
  .eyebrow {
    display: flex;
    align-items: center;
    gap: 6px;
    font-size: 12.5px;
    font-weight: 700;
    letter-spacing: 0.08em;
    text-transform: uppercase;
    opacity: 0.9;
  }
  .title {
    font-size: clamp(34px, 4vw, 56px);
    text-wrap: balance;
    text-shadow: 0 2px 30px rgb(0 0 0 / 0.25);
  }
  .native {
    margin-top: -6px;
    opacity: 0.75;
    font-size: 15px;
  }
  .synopsis {
    font-size: 15px;
    line-height: 1.5;
    opacity: 0.9;
    max-width: 560px;
    margin-bottom: 6px;
  }
  .body {
    padding: 0 var(--page-x) 72px;
    max-width: var(--layout-contentMax);
    margin: 0 auto;
    display: flex;
    flex-direction: column;
    gap: 20px;
  }
  .bar {
    position: relative;
  }
  .tools {
    position: absolute;
    right: 0;
    top: 2px;
    display: flex;
    align-items: center;
    gap: 6px;
  }
  .episodes {
    display: grid;
    grid-template-columns: repeat(auto-fill, minmax(380px, 1fr));
    gap: 10px 24px;
  }
  .ep {
    display: flex;
    gap: 14px;
    align-items: center;
    padding: 8px;
    border: none;
    border-radius: 16px;
    background: none;
    text-align: left;
    transition: background var(--dur-fast);
  }
  .ep:hover {
    background: var(--color-hover);
  }
  .still {
    position: relative;
    flex: none;
    width: 168px;
    border-radius: 10px;
    overflow: hidden;
    --art-radius: 10px;
  }
  .watched .still {
    opacity: 0.6;
  }
  .seen {
    position: absolute;
    top: 6px;
    left: 6px;
    display: grid;
    place-items: center;
    width: 20px;
    height: 20px;
    border-radius: 50%;
    background: var(--mode-accent);
    color: #fff;
  }
  .dur {
    position: absolute;
    right: 6px;
    bottom: 6px;
    padding: 1px 6px;
    border-radius: 6px;
    background: rgb(0 0 0 / 0.55);
    color: #fff;
    font-size: 10.5px;
    font-weight: 600;
  }
  .p {
    position: absolute;
    left: 6px;
    right: 6px;
    bottom: 3px;
  }
  .play {
    position: absolute;
    inset: 0;
    display: grid;
    place-items: center;
    color: #fff;
    background: rgb(0 0 0 / 0.25);
    opacity: 0;
    transition: opacity var(--dur-base);
  }
  .ep:hover .play,
  .ep:focus-visible .play {
    opacity: 1;
  }
  .ep-text {
    display: flex;
    flex-direction: column;
    min-width: 0;
    gap: 1px;
  }
  .ep-num {
    font-size: 12px;
    font-weight: 700;
    color: var(--mode-accent);
    letter-spacing: 0.02em;
  }
  .ep-num em {
    font-style: normal;
    color: var(--color-text-2);
  }
  .watched .ep-num {
    color: var(--color-text-3);
  }
  .ep-name {
    font-weight: 600;
    font-size: 14.5px;
    white-space: nowrap;
    overflow: hidden;
    text-overflow: ellipsis;
  }
  .ep-sub {
    font-size: 12px;
    color: var(--color-text-2);
  }
  .cast {
    display: grid;
    grid-template-columns: repeat(auto-fill, minmax(150px, 1fr));
    gap: 24px;
  }
  .person {
    display: flex;
    flex-direction: column;
    align-items: center;
    text-align: center;
    gap: 4px;
  }
  .avatar {
    display: grid;
    place-items: center;
    width: 96px;
    height: 96px;
    margin-bottom: 6px;
    border-radius: 50%;
    background: linear-gradient(140deg, hsl(var(--h) 50% 62%), hsl(calc(var(--h) + 40) 55% 36%));
    color: #fff;
    font-size: 26px;
    font-weight: 700;
    box-shadow: var(--shadow-2);
  }
  .pn {
    font-weight: 600;
    font-size: 14px;
  }
  .pr {
    font-size: 12px;
    color: var(--color-text-2);
  }
  .related {
    display: grid;
    grid-template-columns: repeat(auto-fill, minmax(150px, 1fr));
    gap: 24px 20px;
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
</style>
