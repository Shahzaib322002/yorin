<script lang="ts">
  import { goto } from '$app/navigation';
  import Icon from '$lib/ds/components/Icon.svelte';
  import Kbd from '$lib/ds/components/Kbd.svelte';
  import Toggle from '$lib/ds/components/Toggle.svelte';
  import { fadeFast, pop } from '$lib/ds/components/motion';
  import { buildCommands, type Command } from '$lib/commands';
  import Cover from '$lib/manga/Cover.svelte';
  import { keys } from '$lib/keys/scopes.svelte';
  import { mangaHref } from '$lib/manga/stores.svelte';
  import { openCard } from '$lib/media/open';
  import { fuzzyFilter, fuzzyScore } from '$lib/palette/fuzzy';
  import type { SearchHit, SearchSection } from '$lib/search/grouping';
  import { globalSearch } from '$lib/search/store.svelte';
  import { ui } from '$lib/stores/ui.svelte';

  /**
   * ⌘K: one list over navigation, settings pages and actions, plus a global search — your library (manga,
   * anime, movies, TV) at once and every online provider and manga source once typing pauses, split by type
   * like Stremio (In your library, Movies, TV shows, Anime, Manga) with "See all" into the Search page.
   * `>` limits to actions. Recent searches show while the field is empty.
   */
  let input = $state<HTMLInputElement>();
  let list = $state<HTMLDivElement>();
  let active = $state(0);
  let recent = $state<string[]>([]);

  type Row = { c: Command; group: string; see?: boolean };
  const PER_SECTION = 5;

  const all = $derived(ui.paletteOpen ? buildCommands() : []);
  const typed = $derived(ui.paletteQuery.trim());
  const online = $derived(!!typed && !typed.startsWith('>'));

  // Library at once; online providers after a pause.
  $effect(() => {
    if (!ui.paletteOpen || !online) return;
    const term = typed;
    void globalSearch.searchLibrary(term);
    const t = setTimeout(() => void globalSearch.run(term), 450);
    return () => clearTimeout(t);
  });

  function hitCommand(h: SearchHit, group: string): Command {
    return {
      id: `hit-${h.key}`,
      group: group as Command['group'],
      label: h.title,
      hint: h.caption ?? undefined,
      icon: 'search',
      thumb: h.thumb,
      run: ({ goto }) => {
        globalSearch.remember(typed);
        if (h.type === 'media') void openCard(h.card);
        else if (h.type === 'manga') void goto(mangaHref(h.manga.id));
        else void goto(h.href);
      },
    };
  }

  function seeAll(section: SearchSection | null, count: number): Row {
    const type = section ? `&type=${section.id}` : '';
    const label = section
      ? `See all ${count} ${section.id === 'library' ? 'in your library' : section.label.toLowerCase()}`
      : `Search everything for “${typed}”`;
    return {
      group: section?.label ?? 'Search',
      see: true,
      c: {
        id: `see-${section?.id ?? 'all'}`,
        group: 'Actions',
        label,
        icon: section ? 'forward' : 'search',
        run: ({ goto }) => {
          globalSearch.remember(typed);
          void goto(`/search?q=${encodeURIComponent(typed)}${type}&scope=all`);
        },
      },
    };
  }

  const results = $derived.by((): Row[] => {
    const q = ui.paletteQuery;
    const actionsOnly = q.startsWith('>');
    const query = actionsOnly ? q.slice(1) : q;
    let pool = actionsOnly ? all.filter((c) => c.group === 'Actions') : all;
    if (!query.trim()) {
      const rec = recent.map((id) => all.find((c) => c.id === id)).filter((c): c is Command => !!c);
      pool = actionsOnly
        ? pool
        : [...rec, ...pool.filter((c) => c.group === 'Navigate' || c.group === 'Actions')];
      return dedupe(pool)
        .slice(0, 40)
        .map((c) => ({ c, group: rec.includes(c) && !actionsOnly ? 'Recent' : c.group }));
    }
    // Library titles come from the search below (with the other types), not as commands.
    const cmds = fuzzyFilter(
      actionsOnly ? pool : pool.filter((c) => c.group !== 'Library'),
      query,
      (c) => `${c.label} ${c.keywords ?? ''} ${c.hint ?? ''}`,
    )
      .slice(0, actionsOnly ? 40 : 6)
      .map((c) => ({ c, group: c.group as string }));
    if (actionsOnly) return cmds;
    const rows: Row[] = [];
    for (const s of globalSearch.sections(Infinity)) {
      for (const h of s.hits.slice(0, PER_SECTION)) rows.push({ c: hitCommand(h, s.label), group: s.label });
      if (s.hits.length > PER_SECTION) rows.push(seeAll(s, s.hits.length));
    }
    // Titles first when the query names one; pages and commands first when it doesn't.
    const titleFirst = rows.length > 0 && !(cmds[0] && (fuzzyScore(query, cmds[0].c.label) ?? 0) >= 800);
    const out = titleFirst ? [...rows, ...cmds] : [...cmds, ...rows];
    out.push(seeAll(null, 0));
    return out;
  });

  function dedupe(cs: Command[]) {
    // A plain lookup, not reactive state: rebuilt on every call.
    const seen: Record<string, true> = {};
    return cs.filter((c) => !seen[c.id] && (seen[c.id] = true));
  }

  $effect(() => {
    void ui.paletteQuery;
    active = 0;
  });

  $effect(() => {
    if (!ui.paletteOpen) return;
    queueMicrotask(() => input?.focus());
    const close = () => (ui.paletteOpen = false);
    const move = (d: number) => {
      active = (active + d + results.length) % Math.max(1, results.length);
      list?.querySelector(`[data-i="${active}"]`)?.scrollIntoView({ block: 'nearest' });
    };
    return keys.push(
      'palette',
      [
        { combo: 'Escape', run: close, inInputs: true },
        { combo: 'Mod+K', run: close, inInputs: true },
        { combo: 'ArrowDown', run: () => move(1), inInputs: true },
        { combo: 'ArrowUp', run: () => move(-1), inInputs: true },
        { combo: 'Ctrl+N', run: () => move(1), inInputs: true },
        { combo: 'Ctrl+P', run: () => move(-1), inInputs: true },
        {
          combo: 'Enter',
          run: () => {
            const r = results[active];
            if (r) run(r.c);
          },
          inInputs: true,
        },
      ],
      { modal: true },
    );
  });

  function run(c: Command) {
    if (!c.id.startsWith('hit-') && !c.id.startsWith('see-'))
      recent = [c.id, ...recent.filter((id) => id !== c.id)].slice(0, 5);
    ui.paletteOpen = false;
    c.run({ goto });
  }
</script>

{#if ui.paletteOpen}
  <div class="scrim" role="presentation" transition:fadeFast onclick={() => (ui.paletteOpen = false)}></div>
  <div
    class="palette"
    role="dialog"
    aria-modal="true"
    aria-label="Command palette"
    transition:pop={{ y: -10, scale: 0.98, duration: 300 }}
  >
    <div class="field">
      <Icon name="search" size={19} stroke={2} />
      <input
        bind:this={input}
        bind:value={ui.paletteQuery}
        placeholder="Search movies, shows, anime, manga, pages and commands…"
        spellcheck="false"
        role="combobox"
        aria-expanded="true"
        aria-controls="palette-list"
        aria-activedescendant="palette-{active}"
      />
      <Kbd combo="Escape" />
    </div>
    {#if !typed && globalSearch.history.length}
      <div class="history">
        {#each globalSearch.history.slice(0, 8) as h (h)}
          <span class="hchip">
            <button type="button" class="hq" onclick={() => (ui.paletteQuery = h)}>
              <Icon name="history" size={12} stroke={2} />{h}
            </button>
            <button
              type="button"
              class="hx"
              aria-label="Remove “{h}” from recent searches"
              onclick={() => globalSearch.forget(h)}
            >
              <Icon name="close" size={11} stroke={2.4} />
            </button>
          </span>
        {/each}
        <button type="button" class="hclear" onclick={() => globalSearch.clearHistory()}>Clear</button>
      </div>
    {/if}
    <div class="list" id="palette-list" role="listbox" bind:this={list}>
      {#each results as r, i (r.c.id + r.group)}
        {#if i === 0 || results[i - 1]?.group !== r.group}
          <div class="group t-overline">{r.group}</div>
        {/if}
        <button
          type="button"
          role="option"
          id="palette-{i}"
          data-i={i}
          aria-selected={i === active}
          class:active={i === active}
          class:see={r.see}
          onmousemove={() => (active = i)}
          onclick={() => run(r.c)}
        >
          {#if r.c.thumb !== undefined && r.c.id.startsWith('hit-')}
            <span class="poster"><Cover src={r.c.thumb} seed={r.c.id} title={r.c.label} /></span>
          {:else if r.c.thumb !== undefined}
            <span class="thumb"><Cover src={r.c.thumb} seed={r.c.id} title={r.c.label} /></span>
          {:else}
            <span class="ic"><Icon name={r.c.icon} size={16} stroke={1.9} /></span>
          {/if}
          <span class="label">{r.c.label}</span>
          {#if r.c.hint}<span class="hint">{r.c.hint}</span>{/if}
          {#if r.c.shortcut}<Kbd combo={r.c.shortcut} />{/if}
        </button>
      {:else}
        <div class="none">
          <strong>No matches for “{ui.paletteQuery}”</strong>
        </div>
      {/each}
      {#if online && globalSearch.searching}
        <div class="searching">
          Searching {globalSearch.pending} source{globalSearch.pending === 1 ? '' : 's'}…
        </div>
      {/if}
    </div>
    <footer>
      <span><Kbd combo="ArrowUp" /><Kbd combo="ArrowDown" /> to move</span>
      <span><Kbd combo="Enter" /> to open</span>
      <span><kbd class="pfx">&gt;</kbd> commands only</span>
      <label class="libt" title="Show titles from your library first">
        Library results
        <Toggle
          label="Show library results"
          checked={globalSearch.showLibrary}
          onchange={(on) => globalSearch.setShowLibrary(on)}
        />
      </label>
    </footer>
  </div>
{/if}

<style>
  .scrim {
    position: fixed;
    inset: 0;
    z-index: 300;
    background: var(--color-overlay);
  }
  .palette {
    position: fixed;
    z-index: 301;
    top: 12vh;
    left: 50%;
    width: min(640px, calc(100vw - 48px));
    margin-left: calc(min(640px, calc(100vw - 48px)) / -2);
    display: flex;
    flex-direction: column;
    border-radius: 18px;
    background: color-mix(in srgb, var(--color-elevated) 90%, transparent);
    backdrop-filter: blur(40px) saturate(1.8);
    -webkit-backdrop-filter: blur(40px) saturate(1.8);
    box-shadow:
      var(--shadow-3),
      0 0 0 0.5px var(--color-separator);
    overflow: hidden;
  }
  .field {
    display: flex;
    align-items: center;
    gap: 12px;
    height: 58px;
    padding: 0 16px 0 18px;
    color: var(--color-text-3);
    border-bottom: 0.5px solid var(--color-separator);
  }
  input {
    flex: 1;
    border: none;
    background: none;
    font-size: 17px;
    color: var(--color-text);
  }
  input::placeholder {
    color: var(--color-text-3);
  }
  .list {
    max-height: min(440px, 56vh);
    overflow-y: auto;
    padding: 6px 8px 8px;
  }
  .group {
    padding: 10px 10px 4px;
  }
  button {
    display: flex;
    align-items: center;
    gap: 12px;
    width: 100%;
    height: 40px;
    padding: 0 10px;
    border: none;
    border-radius: 10px;
    background: none;
    font-size: 14px;
    text-align: left;
  }
  button.active {
    background: var(--color-primary);
    color: var(--color-on-primary);
  }
  button.active .hint,
  button.active .ic {
    color: inherit;
    opacity: 0.85;
  }
  button.active :global(kbd) {
    background: rgb(255 255 255 / 0.18);
    color: inherit;
    box-shadow: none;
  }
  .ic {
    display: grid;
    place-items: center;
    width: 26px;
    height: 26px;
    border-radius: 7px;
    background: var(--color-fill);
    color: var(--color-text-2);
  }
  button.active .ic {
    background: rgb(255 255 255 / 0.18);
  }
  .thumb {
    width: 22px;
    margin: 0 2px;
    --art-radius: 4px;
  }
  .poster {
    width: 30px;
    margin: 0 -2px;
    --art-radius: 5px;
  }
  button:has(.poster) {
    height: 52px;
  }
  button.see {
    color: var(--color-accent-text);
    font-weight: 600;
  }
  button.see.active {
    color: var(--color-on-primary);
  }
  .searching {
    padding: 10px 12px 4px;
    font-size: 12.5px;
    color: var(--color-text-3);
  }
  .history {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    gap: 6px;
    padding: 10px 14px 4px;
  }
  .hchip {
    display: inline-flex;
    align-items: center;
    height: 26px;
    border-radius: 999px;
    background: var(--color-fill);
    font-size: 12.5px;
    overflow: hidden;
  }
  .hchip:hover {
    background: var(--color-fill-2);
  }
  .hq,
  .hx,
  .hclear {
    display: inline-flex;
    align-items: center;
    gap: 5px;
    width: auto;
    height: 100%;
    border: none;
    background: none;
    border-radius: 0;
    color: var(--color-text);
    font-size: 12.5px;
  }
  .hq {
    padding: 0 2px 0 10px;
  }
  .hx {
    padding: 0 8px 0 4px;
    color: var(--color-text-3);
  }
  .hclear {
    color: var(--color-accent-text);
    font-weight: 600;
    padding: 0 6px;
  }
  .label {
    flex: 1;
    white-space: nowrap;
    overflow: hidden;
    text-overflow: ellipsis;
  }
  .hint {
    font-size: 12px;
    color: var(--color-text-3);
  }
  .none {
    display: flex;
    flex-direction: column;
    align-items: center;
    gap: 4px;
    padding: 36px 0;
    color: var(--color-text-2);
    font-size: 13px;
  }
  .none strong {
    color: var(--color-text);
    font-size: 15px;
  }
  footer {
    display: flex;
    gap: 18px;
    padding: 9px 16px;
    border-top: 0.5px solid var(--color-separator);
    font-size: 12px;
    color: var(--color-text-3);
  }
  .libt {
    display: flex;
    align-items: center;
    gap: 7px;
    margin: -4px 0 -4px auto;
    --sw-on: var(--color-primary);
  }
  .libt :global(.sw) {
    transform: scale(0.76);
    margin: 0 -5px;
  }
  footer span {
    display: flex;
    align-items: center;
    gap: 4px;
  }
  .pfx {
    font-family: inherit;
    font-weight: 700;
    padding: 0 6px;
    border-radius: 5px;
    background: var(--color-fill);
  }
</style>
