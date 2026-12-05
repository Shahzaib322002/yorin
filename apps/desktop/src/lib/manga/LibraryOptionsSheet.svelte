<script lang="ts">
  import Button from '$lib/ds/components/Button.svelte';
  import Icon from '$lib/ds/components/Icon.svelte';
  import Segmented from '$lib/ds/components/Segmented.svelte';
  import Sheet from '$lib/ds/components/Sheet.svelte';
  import Slider from '$lib/ds/components/Slider.svelte';
  import Toggle from '$lib/ds/components/Toggle.svelte';
  import {
    COVER_MAX,
    COVER_MIN,
    libraryDefaults,
    sortOptions,
    type LibraryFilters,
    type LibrarySort,
    type Tri,
  } from './library';
  import { viewFor, withView } from '$lib/library/layout';
  import { libraryPrefs, setLibraryPrefs } from './stores.svelte';

  /** Filter · Sort · Display for the library (as Mihon's library sheet), saved as you change them. */
  let {
    open = $bindable(false),
    tab = $bindable<'filter' | 'sort' | 'display'>('filter'),
    sources,
    categoryKey = '',
    categoryName = '',
  }: {
    open?: boolean;
    tab?: 'filter' | 'sort' | 'display';
    /** Sources present in the library: [id, name]. */
    sources: [string, string][];
    /** The category whose sort and filters change while "Remember per category" is on. */
    categoryKey?: string;
    categoryName?: string;
  } = $props();

  const prefs = $derived(libraryPrefs());
  const base = $derived({ sort: prefs.sort, ascending: prefs.ascending, filters: prefs.filters });
  const view = $derived(viewFor(base, prefs.perCategory, prefs.views, categoryKey));
  const filters = $derived(view.filters);
  function setView(patch: Partial<typeof base>) {
    const r = withView(base, prefs.perCategory, prefs.views, categoryKey, patch);
    setLibraryPrefs({ ...r.base, views: r.views });
  }

  function setFilter(patch: Partial<LibraryFilters>) {
    setView({ filters: { ...filters, ...patch } });
  }
  const nextTri = (t: Tri): Tri => (t === 0 ? 1 : t === 1 ? 2 : 0);
  function setTri(key: 'unread' | 'started' | 'completed' | 'bookmarked', value: Tri) {
    const next: LibraryFilters = { ...filters };
    next[key] = value;
    setView({ filters: next });
  }

  function pickSort(s: LibrarySort) {
    if (view.sort === s) setView({ ascending: !view.ascending });
    else setView({ sort: s, ascending: s === 'title' });
  }

  const triRows: { key: 'unread' | 'started' | 'completed' | 'bookmarked'; label: string }[] = [
    { key: 'unread', label: 'Unread' },
    { key: 'started', label: 'Started' },
    { key: 'completed', label: 'Completed' },
    { key: 'bookmarked', label: 'Bookmarked' },
  ];
</script>

<Sheet bind:open label="Library options" width={460} padded={false}>
  <header>
    <Segmented
      label="Section"
      bind:value={tab}
      options={[
        { value: 'filter', label: 'Filter' },
        { value: 'sort', label: 'Sort' },
        { value: 'display', label: 'Display' },
      ]}
    />
  </header>
  <div class="body">
    {#if tab === 'filter'}
      <div class="card">
        {#each triRows as r (r.key)}
          {@const t = filters[r.key]}
          <button
            type="button"
            class="row"
            role="checkbox"
            aria-checked={t === 1 ? 'true' : t === 2 ? 'mixed' : 'false'}
            onclick={() => setTri(r.key, nextTri(t))}
          >
            <span class="box" class:inc={t === 1} class:exc={t === 2}>
              {#if t === 1}<Icon name="check" size={12} stroke={3} />{:else if t === 2}<Icon
                  name="close"
                  size={12}
                  stroke={3}
                />{/if}
            </span>
            <span class="lbl" class:struck={t === 2}>{r.label}</span>
            <span class="hint">{t === 1 ? 'Only' : t === 2 ? 'Hide' : ''}</span>
          </button>
        {/each}
      </div>
      {#if sources.length > 1}
        <h3 class="t-overline">Sources</h3>
        <div class="card">
          {#each sources as [id, name] (id)}
            {@const shown = !filters.hiddenSources.includes(id)}
            <button
              type="button"
              class="row"
              role="checkbox"
              aria-checked={shown}
              onclick={() =>
                setFilter({
                  hiddenSources: shown
                    ? [...filters.hiddenSources, id]
                    : filters.hiddenSources.filter((s) => s !== id),
                })}
            >
              <span class="box" class:inc={shown}>
                {#if shown}<Icon name="check" size={12} stroke={3} />{/if}
              </span>
              <span class="lbl">{name}</span>
            </button>
          {/each}
        </div>
      {/if}
      <div class="end">
        <Button
          size="sm"
          variant="ghost"
          onclick={() => setView({ filters: structuredClone(libraryDefaults.filters) })}
        >
          Clear filters
        </Button>
      </div>
    {:else if tab === 'sort'}
      <div class="card">
        {#each sortOptions as o (o.value)}
          {@const on = view.sort === o.value}
          <button type="button" class="row" aria-pressed={on} onclick={() => pickSort(o.value)}>
            <span class="lbl" class:on>{o.label}</span>
            {#if on}
              <span class="dir">
                <Icon name={view.ascending ? 'arrow-up' : 'arrow-down'} size={14} stroke={2.4} />
                {view.ascending ? 'Ascending' : 'Descending'}
              </span>
            {/if}
          </button>
        {/each}
      </div>
      <p class="t-footnote t-3">
        Choose the selected order again to flip it.{prefs.perCategory && categoryName
          ? ` Sort and filters apply to ${categoryName} only.`
          : ''}
      </p>
    {:else}
      <Segmented
        label="Layout"
        value={prefs.display}
        onchange={(v) => setLibraryPrefs({ display: v })}
        options={[
          { value: 'comfortable', label: 'Grid', icon: 'grid' },
          { value: 'compact', label: 'Compact', icon: 'layers' },
          { value: 'list', label: 'List', icon: 'list' },
        ]}
      />
      {#if prefs.display !== 'list'}
        <div class="card pad">
          <span class="t-footnote t-2">Cover size</span>
          <Slider
            label="Cover size"
            min={COVER_MIN}
            max={COVER_MAX}
            step={2}
            value={prefs.coverSize}
            format={(v) => `${Math.round(v)} px`}
            onchange={(v) => setLibraryPrefs({ coverSize: Math.round(v) })}
          />
        </div>
      {/if}
      <div class="card">
        <div class="row static">
          <span class="lbl">Unread count</span>
          <Toggle
            label="Unread count badge"
            checked={prefs.unreadBadge}
            onchange={(v) => setLibraryPrefs({ unreadBadge: v })}
          />
        </div>
        <div class="row static">
          <span class="lbl">Source</span>
          <Toggle
            label="Source badge"
            checked={prefs.sourceBadge}
            onchange={(v) => setLibraryPrefs({ sourceBadge: v })}
          />
        </div>
        <div class="row static">
          <span class="lbl">Language</span>
          <Toggle
            label="Language badge"
            checked={prefs.languageBadge}
            onchange={(v) => setLibraryPrefs({ languageBadge: v })}
          />
        </div>
        <div class="row static">
          <span class="lbl">Downloaded</span>
          <Toggle
            label="Downloaded badge"
            checked={prefs.downloadedBadge}
            onchange={(v) => setLibraryPrefs({ downloadedBadge: v })}
          />
        </div>
      </div>
      <div class="card">
        <div class="row static">
          <span class="lbl">Remember sort and filters per category</span>
          <Toggle
            label="Remember sort and filters per category"
            checked={prefs.perCategory}
            onchange={(v) => setLibraryPrefs({ perCategory: v })}
          />
        </div>
      </div>
    {/if}
  </div>
</Sheet>

<style>
  header {
    display: flex;
    justify-content: center;
    padding: 20px 24px 8px;
  }
  .body {
    flex: 1;
    min-height: 0;
    overflow-y: auto;
    padding: 12px 24px 24px;
    display: flex;
    flex-direction: column;
    gap: 12px;
  }
  .card {
    display: flex;
    flex-direction: column;
    border-radius: var(--radius-lg);
    background: var(--color-card);
    box-shadow: 0 0 0 0.5px var(--color-hairline);
    overflow: hidden;
  }
  .card.pad {
    padding: 12px 16px;
    gap: 6px;
  }
  h3 {
    padding: 6px 0 0 14px;
  }
  .row {
    display: flex;
    align-items: center;
    gap: 12px;
    min-height: 44px;
    padding: 0 14px;
    border: none;
    border-bottom: 0.5px solid var(--color-separator);
    background: none;
    text-align: left;
    font-size: 14px;
  }
  .row:last-child {
    border-bottom: none;
  }
  button.row:hover {
    background: var(--color-hover);
  }
  .lbl {
    flex: 1;
  }
  .lbl.on {
    font-weight: 600;
  }
  .struck {
    text-decoration: line-through;
    color: var(--color-text-2);
  }
  .hint {
    font-size: 12px;
    color: var(--color-text-3);
  }
  .box {
    width: 18px;
    height: 18px;
    border-radius: 5px;
    display: grid;
    place-items: center;
    box-shadow: inset 0 0 0 1.5px var(--color-text-3);
    color: var(--mode-on, #fff);
  }
  .box.inc {
    background: var(--mode-accent, var(--color-primary));
    box-shadow: none;
  }
  .box.exc {
    background: var(--color-danger);
    box-shadow: none;
    color: #fff;
  }
  .dir {
    display: inline-flex;
    align-items: center;
    gap: 4px;
    font-size: 12.5px;
    color: var(--mode-accent, var(--color-accent-text));
    font-weight: 600;
  }
  .end {
    display: flex;
    justify-content: flex-end;
  }
</style>
