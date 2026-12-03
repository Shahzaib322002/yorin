<script lang="ts">
  import Icon from '$lib/ds/components/Icon.svelte';
  import { tooltip } from '$lib/ds/components/tooltip.svelte';
  import {
    applyFilters,
    bestOf,
    filterOptions,
    groupByProvider,
    languageFilterLabel,
    noFilters,
    qualityLabel,
    qualityNames,
    streamChips,
    type StreamFilters,
  } from './streams';
  import type { StreamOption, StreamProvider } from './types';

  /**
   * The stream list, Stremio-style: every add-on's streams grouped by add-on, each row the add-on's text read into
   * chips (quality, HDR, size, debrid ⚡ / HTTP / P2P, codec, audio and subtitle languages, seeders) with the
   * original text under them. A torrent that can't start now ("Needs a VPN") is greyed out with the reason. Filters for quality, audio language and add-on; "Best match" is what Play picks.
   * `tone="glass"` is the player's dark panel; `sheet` follows the app theme.
   */
  let {
    streams,
    providers = [],
    currentId = null,
    tone = 'sheet',
    onchoose,
  }: {
    streams: StreamOption[];
    providers?: StreamProvider[];
    currentId?: string | null;
    tone?: 'sheet' | 'glass';
    onchoose: (s: StreamOption) => void;
  } = $props();

  let filters = $state<StreamFilters>({ ...noFilters });
  const options = $derived(filterOptions(streams));
  const shown = $derived(applyFilters(streams, filters));
  const groups = $derived(groupByProvider(shown, providers));
  const best = $derived(bestOf(streams));
  const filtered = $derived(
    filters.quality !== 'all' || filters.language !== 'all' || filters.provider !== 'all',
  );
  const failed = $derived(providers.filter((p) => p.error || p.count === 0));
  const addonCount = $derived(new Set(streams.map((s) => s.providerId)).size);

  /** Images that failed to load: their placeholder shows instead (never a broken-image icon). */
  let failedImg = $state<Record<string, true>>({});
</script>

{#snippet row(s: StreamOption, showProvider: boolean)}
  {@const chips = streamChips(s)}
  <button
    type="button"
    class="row"
    class:on={s.id === currentId}
    class:other={s.audioMatch === 'other'}
    class:blocked={!!s.blocked}
    aria-disabled={!!s.blocked}
    title={s.blocked ?? undefined}
    onclick={() => !s.blocked && onchoose(s)}
  >
    <span class="q">
      <span class="ql">{qualityLabel(s)}</span>
      {#if s.kind === 'dub' || s.kind === 'sub'}<span class="qk">
          {s.kind === 'dub' ? 'Dub' : 'Sub'}
        </span>{/if}
    </span>
    <span class="main">
      {#if showProvider}<span class="prov">{s.providerName}</span>{/if}
      <span class="chips">
        {#if s.blocked}<span class="chip warn" use:tooltip={'Torrent streams can’t start right now'}>
            {s.blocked}
          </span>{/if}
        {#each chips as c, i (i)}
          <span class="chip {c.tone}" use:tooltip={c.title ?? ''}>{c.text}</span>
        {:else}
          <span class="chip plain">{s.container.toUpperCase()}</span>
        {/each}
      </span>
      {#if s.raw || s.label}
        <span class="raw" title={s.raw ?? s.label ?? ''}>
          {(s.raw ?? s.label ?? '').split('\n').join('  ·  ')}
        </span>
      {/if}
    </span>
    <span class="end">
      {#if s.id === currentId}<span class="now">Playing</span>{:else if s.blocked}<Icon
          name="lock"
          size={14}
        />{:else}<Icon name="play" size={14} fill />{/if}
    </span>
  </button>
{/snippet}

<div class="list {tone}">
  {#if streams.length > 1}
    <div class="filters" role="toolbar" aria-label="Filter streams">
      {#if options.qualities.length > 1}
        <div class="fgroup" role="radiogroup" aria-label="Quality">
          <button
            role="radio"
            aria-checked={filters.quality === 'all'}
            onclick={() => (filters.quality = 'all')}
          >
            Any quality
          </button>
          {#each options.qualities as q (q)}
            <button role="radio" aria-checked={filters.quality === q} onclick={() => (filters.quality = q)}>
              {qualityNames[q]}
            </button>
          {/each}
        </div>
      {/if}
      {#if options.languages.length > 1}
        <div class="fgroup" role="radiogroup" aria-label="Audio language">
          <button
            role="radio"
            aria-checked={filters.language === 'all'}
            onclick={() => (filters.language = 'all')}
          >
            Any audio
          </button>
          {#each options.languages as l (l)}
            <button role="radio" aria-checked={filters.language === l} onclick={() => (filters.language = l)}>
              {languageFilterLabel(l)}
            </button>
          {/each}
        </div>
      {/if}
      {#if addonCount > 1}
        <div class="fgroup" role="radiogroup" aria-label="Add-on">
          <button
            role="radio"
            aria-checked={filters.provider === 'all'}
            onclick={() => (filters.provider = 'all')}
          >
            All add-ons
          </button>
          {#each groupByProvider(streams, providers) as g (g.provider.id)}
            <button
              role="radio"
              aria-checked={filters.provider === g.provider.id}
              onclick={() => (filters.provider = g.provider.id)}
            >
              {g.provider.name}
            </button>
          {/each}
        </div>
      {/if}
    </div>
  {/if}

  {#if best && best.id !== currentId && !filtered && streams.length > 1}
    <section>
      <h3 class="ghead"><span class="spark"><Icon name="sparkles" size={13} /></span>Best match</h3>
      {@render row(best, true)}
    </section>
  {/if}

  {#each groups as g (g.provider.id)}
    <section>
      <h3 class="ghead">
        <span class="logo">
          {#if g.provider.iconUrl && !failedImg[g.provider.iconUrl]}<img
              src={g.provider.iconUrl}
              alt=""
              onerror={() => (failedImg[g.provider.iconUrl!] = true)}
            />{:else}<Icon name={g.provider.id.startsWith('addon:') ? 'puzzle' : 'anime'} size={13} />{/if}
        </span>
        <span class="gname">{g.provider.name}</span>
        <span class="gcount tabular">{g.streams.length}</span>
        {#if g.provider.remembered}<span class="mem">Last used</span>{/if}
        {#if g.provider.matchedTitle}<span class="gnote">Matched “{g.provider.matchedTitle}”</span>{/if}
      </h3>
      {#each g.streams as s (s.id)}
        {@render row(s, false)}
      {/each}
    </section>
  {:else}
    {#if streams.length}
      <p class="hint">
        No streams match these filters.
        <button class="link" onclick={() => (filters = { ...noFilters })}>Show all</button>
      </p>
    {/if}
  {/each}

  {#if failed.length}
    <section class="failed">
      {#each failed as p (p.id)}
        <p class="fail" class:bad={!!p.error}>
          <strong>{p.name}</strong> · {p.error ?? 'No streams for this one'}
        </p>
      {/each}
    </section>
  {/if}
</div>

<style>
  .list {
    --sl-card: var(--color-card);
    --sl-hover: var(--color-hover);
    --sl-line: var(--color-hairline);
    --sl-text: var(--color-text);
    --sl-text-2: var(--color-text-2);
    --sl-text-3: var(--color-text-3);
    --sl-fill: var(--color-fill);
    --sl-on: var(--color-text);
    --sl-on-text: var(--color-bg);
    --sl-good: #1f9d55;
    --sl-warn: #d97706;
    display: flex;
    flex-direction: column;
    gap: 14px;
    color: var(--sl-text);
  }
  .list.glass {
    --sl-card: rgb(255 255 255 / 0.05);
    --sl-hover: rgb(255 255 255 / 0.1);
    --sl-line: rgb(255 255 255 / 0.1);
    --sl-text: #fff;
    --sl-text-2: rgb(255 255 255 / 0.72);
    --sl-text-3: rgb(255 255 255 / 0.5);
    --sl-fill: rgb(255 255 255 / 0.1);
    --sl-on: rgb(255 255 255 / 0.92);
    --sl-on-text: #111;
    --sl-good: #4ade80;
    --sl-warn: #fbbf24;
  }
  .filters {
    display: flex;
    flex-direction: column;
    gap: 6px;
  }
  .fgroup {
    display: flex;
    gap: 6px;
    overflow-x: auto;
    scrollbar-width: none;
  }
  .fgroup button {
    flex: none;
    height: 28px;
    padding: 0 11px;
    border: 0;
    border-radius: 999px;
    background: var(--sl-fill);
    color: var(--sl-text);
    font: 550 12.5px/1 var(--font-sans);
    cursor: pointer;
    white-space: nowrap;
  }
  .fgroup button[aria-checked='true'] {
    background: var(--sl-on);
    color: var(--sl-on-text);
  }
  section {
    display: flex;
    flex-direction: column;
    gap: 6px;
  }
  .ghead {
    display: flex;
    align-items: center;
    gap: 8px;
    margin: 2px 2px 0;
    font: 650 13px/1.2 var(--font-sans);
    color: var(--sl-text);
  }
  .spark {
    color: var(--mode-accent, var(--sl-text));
    display: inline-flex;
  }
  .logo {
    display: grid;
    place-items: center;
    width: 22px;
    height: 22px;
    border-radius: 6px;
    background: color-mix(in srgb, var(--mode-accent, #888) 18%, transparent);
    color: var(--mode-accent, var(--sl-text));
    overflow: hidden;
    flex: none;
  }
  .logo img {
    width: 100%;
    height: 100%;
    object-fit: cover;
  }
  .gcount {
    font-weight: 500;
    color: var(--sl-text-3);
  }
  .gnote {
    font-weight: 500;
    font-size: 12px;
    color: var(--sl-text-3);
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
  }
  .mem {
    padding: 2px 7px;
    border-radius: 8px;
    background: color-mix(in srgb, var(--mode-accent, #888) 18%, transparent);
    color: var(--mode-accent, var(--sl-text));
    font-size: 11px;
    font-weight: 700;
  }
  .row {
    display: flex;
    align-items: flex-start;
    gap: 12px;
    width: 100%;
    padding: 10px 12px;
    border: none;
    border-radius: 12px;
    background: var(--sl-card);
    box-shadow: 0 0 0 0.5px var(--sl-line);
    color: var(--sl-text);
    text-align: left;
    cursor: pointer;
  }
  .row:hover {
    background: var(--sl-hover);
  }
  .row.blocked {
    cursor: default;
    opacity: 0.6;
  }
  .row.blocked:hover {
    background: var(--sl-card);
  }
  .row.on {
    box-shadow: 0 0 0 1.5px var(--mode-accent, var(--sl-on));
  }
  .q {
    display: flex;
    flex-direction: column;
    gap: 3px;
    min-width: 52px;
    padding-top: 1px;
  }
  .ql {
    font: 750 15px/1.1 var(--font-sans);
    color: var(--mode-accent, var(--sl-text));
  }
  .glass .ql {
    color: #fff;
  }
  .qk {
    font: 600 11px/1 var(--font-sans);
    color: var(--sl-text-3);
  }
  .main {
    flex: 1;
    min-width: 0;
    display: flex;
    flex-direction: column;
    gap: 5px;
  }
  .prov {
    font: 650 13px/1.2 var(--font-sans);
  }
  .chips {
    display: flex;
    flex-wrap: wrap;
    gap: 4px;
    min-width: 0;
  }
  .chip {
    display: inline-flex;
    align-items: center;
    height: 20px;
    padding: 0 7px;
    border-radius: 6px;
    background: var(--sl-fill);
    color: var(--sl-text-2);
    font: 600 11.5px/1.3 var(--font-sans);
    white-space: normal;
    min-height: 20px;
    height: auto;
    max-width: 100%;
    padding-block: 2px;
  }
  .chip.accent {
    background: color-mix(in srgb, var(--mode-accent, #a855f7) 20%, transparent);
    color: var(--mode-accent, var(--sl-text));
  }
  .glass .chip.accent {
    color: #fff;
  }
  .chip.good {
    background: color-mix(in srgb, var(--sl-good) 18%, transparent);
    color: var(--sl-good);
  }
  .chip.warn {
    background: color-mix(in srgb, var(--sl-warn) 18%, transparent);
    color: var(--sl-warn);
  }
  .raw {
    font: 450 11.5px/1.35 var(--font-mono, ui-monospace, monospace);
    color: var(--sl-text-3);
    display: block;
    overflow-wrap: anywhere;
  }
  .end {
    display: grid;
    place-items: center;
    align-self: center;
    color: var(--sl-text-2);
  }
  .now {
    padding: 3px 8px;
    border-radius: 8px;
    background: var(--sl-on);
    color: var(--sl-on-text);
    font: 700 11px/1 var(--font-sans);
  }
  .hint {
    font-size: 12.5px;
    color: var(--sl-text-3);
    text-align: center;
  }
  .link {
    border: 0;
    background: none;
    color: var(--mode-accent, var(--sl-text));
    font: inherit;
    font-weight: 650;
    cursor: pointer;
  }
  .failed {
    gap: 2px;
  }
  .fail {
    margin: 0;
    font-size: 12px;
    color: var(--sl-text-3);
  }
  .fail.bad strong {
    color: var(--sl-warn);
  }
</style>
