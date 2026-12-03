<script lang="ts">
  import Icon from '$lib/ds/components/Icon.svelte';
  import IconButton from '$lib/ds/components/IconButton.svelte';
  import ProgressBar from '$lib/ds/components/ProgressBar.svelte';
  import Segmented from '$lib/ds/components/Segmented.svelte';
  import Sheet from '$lib/ds/components/Sheet.svelte';
  import Toggle from '$lib/ds/components/Toggle.svelte';
  import { contextMenu, type MenuItem } from '$lib/ds/components/contextmenu.svelte';
  import { gridNav } from '$lib/ds/components/gridnav';
  import Cover from '$lib/manga/Cover.svelte';
  import DownloadButton from '$lib/downloads/DownloadButton.svelte';
  import { downloads } from '$lib/downloads/store.svelte';
  import { loadDisplay, saveDisplay, useForAll, type EpisodeDisplay } from './display';
  import { episodeCode, formatLeft, plural, shortDate } from './format';
  import { shortLang } from './languages';
  import type { Episode, MediaKind } from './types';

  /**
   * The Episodes tab (media-show-page.md + media-detail-v2.md): season chips in the accent, Sub/Dub, the header row
   * with search and display options, list rows with stills or a number grid. Click plays; right-click (or the
   * context key) opens the menu with "Choose source…".
   */
  let {
    mediaId,
    kind,
    episodes,
    fallbackArt,
    hasDub = false,
    category = $bindable<'sub' | 'dub'>('sub'),
    loading = false,
    onplay,
    onpick,
    onseen,
    onprevious,
    episodeLangs = () => [],
  }: {
    mediaId: number;
    kind: MediaKind;
    episodes: Episode[];
    fallbackArt: string | null;
    hasDub?: boolean;
    category?: 'sub' | 'dub';
    loading?: boolean;
    onplay: (e: Episode) => void;
    onpick: (e: Episode) => void;
    onseen: (ids: number[], seen: boolean) => void;
    onprevious: (e: Episode) => void;
    /** Audio languages the last stream list named for an episode ("EN · ES"), when known. */
    episodeLangs?: (e: Episode) => string[];
  } = $props();

  let display = $state<EpisodeDisplay>(loadDisplay(0).display);
  $effect(() => downloads.start());
  let own = $state(false);
  let optionsOpen = $state(false);
  let searching = $state(false);
  let query = $state('');
  let season = $state<number | null>(null);

  $effect(() => {
    const l = loadDisplay(mediaId);
    display = l.display;
    own = l.own;
  });

  function change(patch: Partial<EpisodeDisplay>) {
    display = { ...display, ...patch };
    saveDisplay(mediaId, display);
    own = true;
  }

  const seasons = $derived(
    [...new Set(episodes.map((e) => e.season).filter((s) => s > 0))].sort((a, b) => a - b),
  );
  $effect(() => {
    if (seasons.length && (season == null || !seasons.includes(season))) {
      const firstUnseen = episodes.find((e) => !e.seen && e.season > 0);
      season = firstUnseen?.season ?? seasons[0]!;
    }
  });

  function matches(e: Episode, q: string): boolean {
    if (!q) return true;
    const num = q.replace(/^(e|ep|episode)\s*/i, '');
    if (/^\d+(\.\d+)?$/.test(num)) return e.number === Number(num);
    return e.name.toLowerCase().includes(q.toLowerCase());
  }

  const shown = $derived.by(() => {
    const q = query.trim();
    const list = episodes.filter(
      (e) =>
        (seasons.length < 2 || e.season === season) &&
        matches(e, q) &&
        !(display.hideWatched && e.seen) &&
        !(display.hideFiller && e.filler),
    );
    list.sort((a, b) => a.season - b.season || a.number - b.number);
    return display.descending ? list.reverse() : list;
  });
  const count = $derived(
    seasons.length > 1 ? episodes.filter((e) => e.season === season).length : episodes.length,
  );

  function quiet(e: Episode): string {
    const parts: string[] = [];
    const started = !e.seen && e.positionMs > 0 && e.durationMs > 0;
    if (started) parts.push(formatLeft(e.durationMs - e.positionMs));
    else if (e.durationMs) parts.push(`${Math.round(e.durationMs / 60000)} min`);
    if (display.airDates) {
      const d = shortDate(e.dateUpload);
      if (d) parts.push(d);
    }
    const langs = episodeLangs(e);
    if (langs.length) parts.push(langs.map(shortLang).join(' '));
    return parts.join(' · ');
  }

  function menu(e: Episode): () => MenuItem[] {
    return () => [
      { label: 'Play', icon: 'play', run: () => onplay(e) },
      { label: 'Choose source…', icon: 'layers', run: () => onpick(e) },
      { label: 'Download', icon: 'download', run: () => void downloads.enqueue('episode', [e.id]) },
      { separator: true },
      {
        label: e.seen ? 'Mark as unwatched' : 'Mark as watched',
        icon: e.seen ? 'circle-x' : 'check-circle',
        run: () => onseen([e.id], !e.seen),
      },
      { label: 'Mark previous as watched', icon: 'check', run: () => onprevious(e) },
    ];
  }

  const title = (e: Episode) => {
    const code = episodeCode(kind, e);
    const generic = /^episode\s*\d+$/i.test(e.name.trim());
    return generic || !e.name ? code : `${code} · ${e.name}`;
  };
</script>

<div class="eps">
  {#if seasons.length > 1}
    <div class="seasons" role="tablist" aria-label="Seasons">
      {#each seasons as s (s)}
        <button
          type="button"
          role="tab"
          aria-selected={season === s}
          class:on={season === s}
          onclick={() => (season = s)}
        >
          Season {s}
        </button>
      {/each}
    </div>
  {/if}
  {#if hasDub}
    <div class="subdub">
      <Segmented
        label="Audio"
        size="sm"
        bind:value={category}
        options={[
          { value: 'sub', label: 'Sub' },
          { value: 'dub', label: 'Dub' },
        ]}
      />
    </div>
  {/if}

  <div class="head">
    <h2>{plural(count, 'episode')}</h2>
    {#if loading}<span class="spin" aria-label="Loading"></span>{/if}
    <span class="grow"></span>
    {#if searching}
      <!-- svelte-ignore a11y_autofocus -->
      <input
        class="find"
        bind:value={query}
        placeholder="Episode number or title"
        aria-label="Find an episode"
        autofocus
      />
    {/if}
    <IconButton
      icon={searching ? 'close' : 'search'}
      label={searching ? 'Close search' : 'Find an episode'}
      onclick={() => {
        searching = !searching;
        if (!searching) query = '';
      }}
    />
    <IconButton icon="sliders" label="Display options" onclick={() => (optionsOpen = true)} />
  </div>

  {#if shown.length === 0}
    <p class="none">
      {query
        ? 'No episodes match'
        : episodes.length
          ? 'Everything here is hidden by the display options'
          : 'No episodes yet'}
    </p>
  {:else if display.grid}
    <div class="grid" use:gridNav>
      {#each shown as e (e.id)}
        <button
          type="button"
          class="tile"
          class:seen={e.seen}
          data-grid-item
          aria-label={title(e)}
          onclick={() => onplay(e)}
          use:contextMenu={menu(e)}
        >
          <span class="n tabular">{e.number >= 0 ? e.number : '?'}</span>
          {#if e.seen}<span class="tick"><Icon name="check" size={11} stroke={3} /></span>
          {:else if e.filler}<span class="dot" aria-label="Filler"></span>{/if}
          {#if !e.seen && e.positionMs > 0 && e.durationMs > 0}
            <span class="foot"><ProgressBar value={e.positionMs / e.durationMs} height={3} /></span>
          {/if}
        </button>
      {/each}
    </div>
  {:else}
    <div class="list" use:gridNav>
      {#each shown as e (e.id)}
        <div class="rowwrap">
          <button
            type="button"
            class="row"
            class:seen={e.seen}
            data-grid-item
            onclick={() => onplay(e)}
            use:contextMenu={menu(e)}
          >
            <span class="still">
              <Cover src={e.previewUrl ?? fallbackArt} seed="{mediaId}-e{e.id}" ratio="16 / 9" {kind} icon />
              {#if e.seen}<span class="check"><Icon name="check" size={20} stroke={3} /></span>{/if}
              {#if !e.seen && e.positionMs > 0 && e.durationMs > 0}
                <span class="foot">
                  <ProgressBar
                    value={e.positionMs / e.durationMs}
                    height={3}
                    track="rgb(255 255 255 / 0.3)"
                  />
                </span>
              {/if}
              <span class="hover"><Icon name="play" size={18} fill /></span>
            </span>
            <span class="text">
              <span class="name clamp-2">{title(e)}</span>
              <span class="quiet">
                {#if e.filler}<span class="filler">Filler</span>{/if}
                {#if display.ratings && e.rating != null}
                  <span class="rating"><Icon name="star" size={12} fill /> {e.rating.toFixed(1)}</span>
                {/if}
                <span>{quiet(e)}</span>
              </span>
            </span>
          </button>
          <IconButton icon="layers" label="Sources" size="sm" class="srcbtn" onclick={() => onpick(e)} />
          <DownloadButton
            kind="episode"
            targetId={e.id}
            label={title(e)}
            accent="var(--mode-accent, var(--color-primary))"
          />
        </div>
      {/each}
    </div>
  {/if}
</div>

<Sheet bind:open={optionsOpen} label="Display options" width={420}>
  <div class="opts">
    <h2 class="t-title3">Display options</h2>
    <div class="opt">
      <span>Sort</span>
      <Segmented
        label="Sort"
        size="sm"
        value={display.descending ? 'new' : 'old'}
        onchange={(v) => change({ descending: v === 'new' })}
        options={[
          { value: 'old', label: 'Oldest first' },
          { value: 'new', label: 'Newest first' },
        ]}
      />
    </div>
    <div class="opt">
      <span>Layout</span>
      <Segmented
        label="Layout"
        size="sm"
        value={display.grid ? 'grid' : 'list'}
        onchange={(v) => change({ grid: v === 'grid' })}
        options={[
          { value: 'list', label: 'List' },
          { value: 'grid', label: 'Grid' },
        ]}
      />
    </div>
    <h3 class="t-overline">Show</h3>
    <div class="opt">
      <span>Air dates</span><Toggle
        label="Air dates"
        checked={display.airDates}
        onchange={(v) => change({ airDates: v })}
      />
    </div>
    <div class="opt">
      <span>Episode ratings</span><Toggle
        label="Episode ratings"
        checked={display.ratings}
        onchange={(v) => change({ ratings: v })}
      />
    </div>
    <h3 class="t-overline">Filter</h3>
    <div class="opt">
      <span>Hide watched</span><Toggle
        label="Hide watched"
        checked={display.hideWatched}
        onchange={(v) => change({ hideWatched: v })}
      />
    </div>
    <div class="opt">
      <span>Hide filler</span><Toggle
        label="Hide filler"
        checked={display.hideFiller}
        onchange={(v) => change({ hideFiller: v })}
      />
    </div>
    <p class="foot-note">
      {own ? 'This title has its own options.' : 'This title follows the default.'}
      {#if own}
        <button
          type="button"
          class="link"
          onclick={() => {
            useForAll(mediaId, display);
            own = false;
          }}
        >
          Use for all titles
        </button>
      {/if}
    </p>
  </div>
</Sheet>

<style>
  .eps {
    display: flex;
    flex-direction: column;
    gap: 12px;
  }
  .seasons {
    display: flex;
    gap: 8px;
    flex-wrap: wrap;
  }
  .seasons button {
    height: 32px;
    padding: 0 14px;
    border: none;
    border-radius: 16px;
    background: var(--color-fill);
    color: var(--color-text);
    font-weight: 600;
    font-size: 13px;
  }
  .seasons button.on {
    background: var(--mode-accent);
    color: var(--mode-on);
  }
  .subdub {
    align-self: flex-start;
  }
  .head {
    display: flex;
    align-items: center;
    gap: 6px;
    min-height: 40px;
  }
  .head h2 {
    font-size: 17px;
    font-weight: 650;
  }
  .grow {
    flex: 1;
  }
  .find {
    width: 240px;
    height: 32px;
    padding: 0 12px;
    border: none;
    border-radius: 10px;
    background: var(--color-fill);
    color: var(--color-text);
  }
  .spin {
    width: 14px;
    height: 14px;
    margin-left: 6px;
    border-radius: 50%;
    border: 2px solid var(--color-fill-2);
    border-top-color: var(--mode-accent);
    animation: spin 0.8s linear infinite;
  }
  @keyframes spin {
    to {
      transform: rotate(360deg);
    }
  }
  .none {
    padding: 28px 0;
    color: var(--color-text-2);
  }
  .list {
    display: grid;
    grid-template-columns: repeat(auto-fill, minmax(420px, 1fr));
    gap: 4px 24px;
  }
  .rowwrap {
    display: flex;
    align-items: center;
    gap: 4px;
    padding-right: 6px;
  }
  .rowwrap .row {
    flex: 1;
  }
  .rowwrap :global(.srcbtn) {
    opacity: 0;
    transition: opacity var(--dur-fast);
  }
  .rowwrap:hover :global(.srcbtn),
  .rowwrap :global(.srcbtn:focus-visible) {
    opacity: 1;
  }
  .row {
    display: flex;
    align-items: center;
    gap: 14px;
    padding: 9px 10px;
    border: none;
    border-radius: 14px;
    background: none;
    text-align: left;
    min-width: 0;
    transition: background var(--dur-fast);
  }
  .row:hover {
    background: var(--color-hover);
  }
  .still {
    position: relative;
    flex: none;
    width: 152px;
    border-radius: 8px;
    overflow: hidden;
    --art-radius: 8px;
  }
  .seen .still :global(.cover) {
    opacity: 0.5;
  }
  .check {
    position: absolute;
    inset: 0;
    display: grid;
    place-items: center;
    color: #fff;
  }
  .foot {
    position: absolute;
    left: 6px;
    right: 6px;
    bottom: 4px;
  }
  .hover {
    position: absolute;
    inset: 0;
    display: grid;
    place-items: center;
    color: #fff;
    background: rgb(0 0 0 / 0.3);
    opacity: 0;
    transition: opacity var(--dur-base);
  }
  .row:hover .hover,
  .row:focus-visible .hover {
    opacity: 1;
  }
  .text {
    display: flex;
    flex-direction: column;
    gap: 4px;
    min-width: 0;
  }
  .name {
    font-weight: 600;
    font-size: 14px;
    line-height: 1.3;
  }
  .seen .name {
    color: var(--color-text-2);
  }
  .quiet {
    display: flex;
    align-items: center;
    gap: 8px;
    font-size: 12.5px;
    color: var(--color-text-2);
  }
  .filler {
    padding: 1px 7px;
    border-radius: 8px;
    background: color-mix(in srgb, #ff9500 18%, transparent);
    color: #e08600;
    font-weight: 700;
    font-size: 11px;
  }
  .rating {
    display: inline-flex;
    align-items: center;
    gap: 3px;
    color: var(--color-text);
    font-weight: 650;
  }
  .rating :global(svg) {
    color: #ffcc00;
  }
  .grid {
    display: grid;
    grid-template-columns: repeat(auto-fill, minmax(64px, 1fr));
    gap: 10px;
    max-width: 720px;
  }
  .tile {
    position: relative;
    aspect-ratio: 1;
    border: none;
    border-radius: 12px;
    background: var(--color-fill);
    display: grid;
    place-items: center;
    overflow: hidden;
  }
  .tile:hover {
    background: var(--color-fill-2);
  }
  .tile .n {
    font-weight: 650;
    font-size: 16px;
  }
  .tile.seen .n {
    opacity: 0.4;
  }
  .tick {
    position: absolute;
    top: 6px;
    right: 6px;
    color: var(--mode-accent);
  }
  .dot {
    position: absolute;
    top: 8px;
    right: 8px;
    width: 6px;
    height: 6px;
    border-radius: 50%;
    background: #ff9500;
  }
  .tile .foot {
    left: 8px;
    right: 8px;
    bottom: 6px;
  }
  .opts {
    display: flex;
    flex-direction: column;
    gap: 12px;
  }
  .opt {
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: 12px;
    font-size: 14px;
  }
  .foot-note {
    font-size: 12.5px;
    color: var(--color-text-2);
  }
  .link {
    border: none;
    background: none;
    padding: 0;
    color: var(--mode-accent);
    font-weight: 600;
  }
</style>
