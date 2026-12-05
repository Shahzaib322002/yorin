<script lang="ts">
  import Icon from '$lib/ds/components/Icon.svelte';
  import { tooltip } from '$lib/ds/components/tooltip.svelte';
  import {
    bestMatch,
    emptySelection,
    facets,
    groups as groupsOf,
    isEmpty,
    languageName,
    qualityNames,
    stillSearching,
    subDubNames,
    toggle,
    typeNames,
    visible,
    WINDOW,
    type PickerSelection,
  } from './picker';
  import { qualityLabel, streamChips } from './streams';
  import type { StreamOption, StreamProvider } from './types';
  import { downloads } from '$lib/downloads/store.svelte';
  import TorrentExplainSheet from './TorrentExplainSheet.svelte';

  /** `torrent::NEEDS_OK` in src-tauri: a torrent row that opens the one-time explanation instead of being disabled. */
  const TORRENT_NEEDS_OK = 'Read this once before your first torrent';

  /**
   * The calmer stream picker (`docs/stream-picker.md`): filter chips (quality, language, Web / Debrid / P2P,
   * Sub/Dub), the Best match (what Play picks among what the filters let through), then one group per provider
   * collapsed to its best 3 with "Show all N". An expanded group with more than 30 streams gets a search field, and
   * its rows are drawn a window at a time as the list scrolls. Groups appear as providers answer. Each row is the
   * provider's text read into chips (quality, HDR, size, debrid ⚡ / HTTP / P2P, codec, languages, seeders) with the
   * original text under them; a torrent that can't start now ("Needs a VPN") is greyed out with the reason.
   * `tone="glass"` is the player's dark panel; `sheet` follows the app theme.
   * Results come in as providers answer: `pending` providers show a row with a spinner (and a "Still searching" line),
   * and one that timed out offers Retry (`onretry`).
   */
  let {
    streams,
    providers = [],
    pending = [],
    currentId = null,
    tone = 'sheet',
    onchoose,
    onretry,
  }: {
    streams: StreamOption[];
    providers?: StreamProvider[];
    pending?: { id: string; name: string }[];
    currentId?: string | null;
    tone?: 'sheet' | 'glass';
    onchoose: (s: StreamOption) => void;
    onretry?: () => void;
  } = $props();

  let selection = $state<PickerSelection>(emptySelection());
  let expanded = $state<Record<string, boolean>>({});
  let queries = $state<Record<string, string>>({});
  let limits = $state<Record<string, number>>({});
  let explain = $state(false);
  let awaiting = $state<StreamOption | null>(null);

  function pick(s: StreamOption) {
    if (s.blocked === TORRENT_NEEDS_OK) {
      awaiting = s;
      explain = true;
    } else if (!s.blocked) onchoose(s);
  }

  async function acceptTorrents() {
    explain = false;
    await downloads.setPrefs((p) => (p.torrent.acknowledged = true));
    if (awaiting) onchoose(awaiting);
    awaiting = null;
  }

  function setExpanded(id: string, on: boolean) {
    expanded[id] = on;
    if (!on) {
      queries[id] = '';
      limits[id] = WINDOW;
    }
  }

  /** Grows a group's window when its end scrolls into view. */
  function whenVisible(node: HTMLElement, more: () => void) {
    let cb = more;
    if (typeof IntersectionObserver === 'undefined') return {};
    const io = new IntersectionObserver((entries) => entries.some((e) => e.isIntersecting) && cb(), {
      rootMargin: '600px 0px',
    });
    io.observe(node);
    return {
      update(next: () => void) {
        cb = next;
      },
      destroy() {
        io.disconnect();
      },
    };
  }

  const available = $derived(facets(streams));
  const hasChips = $derived(
    available.quality.length + available.language.length + available.type.length + available.subDub.length >
      0,
  );
  const filtered = $derived(!isEmpty(selection));
  const groups = $derived(groupsOf(streams, providers));
  const best = $derived(bestMatch(streams, selection, providers.find((p) => p.remembered)?.id ?? null));
  const nothingMatches = $derived(
    filtered && groups.every((g) => visible(g, selection, false).matching === 0),
  );
  const failed = $derived(providers.filter((p) => p.error || p.count === 0));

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
    class:blocked={!!s.blocked && s.blocked !== TORRENT_NEEDS_OK}
    aria-disabled={!!s.blocked && s.blocked !== TORRENT_NEEDS_OK}
    title={s.blocked ?? undefined}
    onclick={() => pick(s)}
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

{#snippet chip(on: boolean, label: string, ontap: () => void)}
  <button type="button" role="checkbox" aria-checked={on} onclick={ontap}>{label}</button>
{/snippet}

<div class="list {tone}">
  {#if hasChips && streams.length > 1}
    <div class="filters" role="toolbar" aria-label="Filter streams">
      {#if available.quality.length}
        <div class="fgroup" role="group" aria-label="Quality">
          {#each available.quality as q (q)}
            {@render chip(selection.quality.includes(q), qualityNames[q], () => {
              selection = toggle(selection, 'quality', q);
            })}
          {/each}
        </div>
      {/if}
      {#if available.language.length}
        <div class="fgroup" role="group" aria-label="Language">
          {#each available.language as l (l)}
            {@render chip(selection.language.includes(l), languageName(l), () => {
              selection = toggle(selection, 'language', l);
            })}
          {/each}
        </div>
      {/if}
      {#if available.type.length}
        <div class="fgroup" role="group" aria-label="Type">
          {#each available.type as t (t)}
            {@render chip(selection.type.includes(t), typeNames[t], () => {
              selection = toggle(selection, 'type', t);
            })}
          {/each}
        </div>
      {/if}
      {#if available.subDub.length}
        <div class="fgroup" role="group" aria-label="Sub or Dub">
          {#each available.subDub as k (k)}
            {@render chip(selection.subDub.includes(k), subDubNames[k], () => {
              selection = toggle(selection, 'subDub', k);
            })}
          {/each}
        </div>
      {/if}
      {#if filtered}
        <button type="button" class="clear" onclick={() => (selection = emptySelection())}>
          Clear filters
        </button>
      {/if}
    </div>
  {/if}

  {#if best && best.id !== currentId && streams.length > 1}
    <section>
      <h3 class="ghead">
        <span class="spark"><Icon name="sparkles" size={13} /></span>Best match
        <span class="gnote">{best.providerName}</span>
      </h3>
      {@render row(best, true)}
    </section>
  {/if}

  {#each groups as g (g.provider.id)}
    {@const open = !!expanded[g.provider.id]}
    {@const view = visible(g, selection, open, queries[g.provider.id] ?? '', limits[g.provider.id] ?? WINDOW)}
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
        <span class="gcount tabular">{filtered ? `${view.matching} of ${view.total}` : view.total}</span>
        {#if g.provider.remembered}<span class="mem">Last used</span>{/if}
        {#if g.provider.matchedTitle}<span class="gnote">Matched “{g.provider.matchedTitle}”</span>{/if}
      </h3>
      {#if view.matching === 0}
        <p class="none">None of its {view.total} streams match the filters</p>
      {:else}
        {#if open && view.searchable}
          <input
            class="gsearch"
            type="search"
            placeholder={`Search ${view.matching} streams from ${g.provider.name}`}
            aria-label={`Search streams from ${g.provider.name}`}
            value={queries[g.provider.id] ?? ''}
            oninput={(e) => {
              queries[g.provider.id] = e.currentTarget.value;
              limits[g.provider.id] = WINDOW;
            }}
          />
        {/if}
        {#each view.rows as s (s.id)}
          {@render row(s, false)}
        {:else}
          <p class="none">No streams match “{queries[g.provider.id]}”</p>
        {/each}
        {#if view.more > 0}
          <div
            class="sentinel"
            use:whenVisible={() => (limits[g.provider.id] = (limits[g.provider.id] ?? WINDOW) + WINDOW)}
          >
            <button
              type="button"
              class="link"
              onclick={() => (limits[g.provider.id] = (limits[g.provider.id] ?? WINDOW) + WINDOW)}
            >
              {view.more} more…
            </button>
          </div>
        {/if}
        {#if view.canExpand}
          <button type="button" class="more" onclick={() => setExpanded(g.provider.id, true)}>
            Show all {view.matching}
          </button>
        {:else if open}
          <button type="button" class="more" onclick={() => setExpanded(g.provider.id, false)}>
            Show fewer
          </button>
        {/if}
      {/if}
    </section>
  {/each}

  {#if nothingMatches}
    <p class="hint">
      No streams match these filters.
      <button class="link" onclick={() => (selection = emptySelection())}>Show all</button>
    </p>
  {/if}

  {#if pending.length}
    <section class="pending" aria-live="polite">
      {#each pending as p (p.id)}
        <div class="wait">
          <span class="spinner" aria-hidden="true"></span>
          <span class="gname">{p.name}</span>
          <span class="gnote">Searching…</span>
        </div>
      {/each}
      <p class="hint">Still searching: {stillSearching(pending.map((p) => p.name))}</p>
    </section>
  {/if}

  {#if failed.length}
    <section class="failed">
      {#each failed as p (p.id)}
        <p class="fail" class:bad={!!p.error}>
          <strong>{p.name}</strong> · {p.error ?? 'No streams for this one'}
          {#if p.timedOut && onretry}
            · <button type="button" class="link" onclick={() => onretry?.()}>Retry</button>
          {/if}
        </p>
      {/each}
    </section>
  {/if}
</div>

<TorrentExplainSheet bind:open={explain} acceptLabel="Play" onaccept={() => void acceptTorrents()} />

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
    align-items: center;
    gap: 6px;
    overflow-x: auto;
    scrollbar-width: none;
  }
  .fgroup {
    display: flex;
    flex: none;
    gap: 6px;
  }
  .fgroup + .fgroup {
    padding-left: 6px;
    border-left: 1px solid var(--sl-line);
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
  .clear {
    flex: none;
    white-space: nowrap;
    border: 0;
    background: none;
    padding: 0 2px;
    color: var(--mode-accent, var(--sl-text));
    font: 600 12px/1.4 var(--font-sans);
    cursor: pointer;
  }
  .none {
    margin: 0 2px;
    font-size: 12.5px;
    color: var(--sl-text-3);
  }
  .gsearch {
    height: 32px;
    padding: 0 11px;
    border: 0;
    border-radius: 10px;
    background: var(--sl-fill);
    color: var(--sl-text);
    font: 500 13px/1 var(--font-sans);
    outline: none;
  }
  .gsearch:focus-visible {
    box-shadow: 0 0 0 2px var(--mode-accent, var(--sl-on));
  }
  .more {
    align-self: flex-start;
    height: 28px;
    padding: 0 12px;
    border: 0;
    border-radius: 999px;
    background: var(--sl-fill);
    color: var(--sl-text);
    font: 600 12.5px/1 var(--font-sans);
    cursor: pointer;
  }
  .more:hover {
    background: var(--sl-hover);
  }
  .sentinel {
    display: flex;
    justify-content: center;
    min-height: 28px;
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
    /* Rows off screen skip layout and paint (a group can hold thousands). */
    content-visibility: auto;
    contain-intrinsic-size: auto 72px;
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
  .pending {
    gap: 6px;
  }
  .wait {
    display: flex;
    align-items: center;
    gap: 10px;
    min-height: 40px;
    padding: 8px 12px;
    border-radius: 12px;
    background: var(--sl-card);
    box-shadow: 0 0 0 0.5px var(--sl-line);
    color: var(--sl-text-2);
  }
  .spinner {
    flex: none;
    width: 14px;
    height: 14px;
    border-radius: 50%;
    border: 2px solid currentColor;
    border-right-color: transparent;
    animation: yorin-spin 0.7s linear infinite;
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
