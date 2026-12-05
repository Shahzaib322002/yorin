<script lang="ts">
  import type { Snippet } from 'svelte';
  import Icon from '$lib/ds/components/Icon.svelte';
  import Tabs from '$lib/ds/components/Tabs.svelte';
  import { keys } from '$lib/keys/scopes.svelte';
  import { checkItem, openMenu } from '$lib/manga/menu';
  import { SwipeSteps, stepKey, type CategoryLayout } from './layout';

  /**
   * A library's categories in the chosen layout (Settings › Library › Category layout), shared by the Manga, Anime
   * and Movies & TV libraries:
   *
   * - Tabs: the tab row, sticky under the title bar.
   * - Sections: each category as a collapsible section with a sticky header.
   * - Title only: a sticky header with the category's name and count (a dropdown switches) and `trailing` on the
   *   right; ←/→ and a horizontal trackpad swipe go to the previous or next category.
   *
   * `body(key)` draws one category's titles. Whatever comes before this component (Continue watching) scrolls away.
   */
  let {
    categories,
    current = $bindable(),
    layout,
    collapsed = [],
    oncollapse,
    trailing,
    body,
    label = 'Categories',
  }: {
    categories: { key: string; label: string; count: number }[];
    current: string;
    layout: CategoryLayout;
    collapsed?: string[];
    oncollapse?: (key: string) => void;
    /** Beside the tabs (an edit button) or on the right of the Title only header (sort). */
    trailing?: Snippet;
    body: Snippet<[string]>;
    label?: string;
  } = $props();

  const cur = $derived(categories.find((c) => c.key === current) ?? categories[0]);
  const ordered = $derived(categories.map((c) => c.key));
  const swipe = new SwipeSteps();

  function step(dir: 1 | -1) {
    current = stepKey(ordered, current, dir);
  }

  // ←/→ switch categories in Title only, unless a grid item or field has focus (the grid moves between titles).
  $effect(() => {
    if (layout !== 'title' || categories.length < 2) return;
    const free = () =>
      !(document.activeElement as HTMLElement | null)?.closest?.('[data-grid-item], [role="tab"]');
    return keys.push('library-categories', [
      { combo: 'ArrowLeft', run: () => free() && step(-1), label: 'Previous category' },
      { combo: 'ArrowRight', run: () => free() && step(1), label: 'Next category' },
    ]);
  });

  function wheel(e: WheelEvent) {
    if (layout !== 'title' || categories.length < 2) return;
    const dir = swipe.push(e.deltaX, e.deltaY, e.timeStamp || performance.now());
    if (dir) step(dir);
  }

  function pick(e: MouseEvent) {
    openMenu(
      e,
      categories.map((c) =>
        checkItem(`${c.label}  ·  ${c.count}`, c.key === current, () => (current = c.key)),
      ),
    );
  }
</script>

{#if layout === 'sections'}
  <div class="sections">
    {#each categories as c (c.key)}
      {@const open = !collapsed.includes(c.key)}
      <section>
        <button type="button" class="shead" aria-expanded={open} onclick={() => oncollapse?.(c.key)}>
          <span class="chev" class:open><Icon name="forward" size={14} stroke={2.4} /></span>
          <span class="sname">{c.label}</span>
          <span class="scount tabular">{c.count}</span>
        </button>
        {#if open}<div class="sbody">{@render body(c.key)}</div>{/if}
      </section>
    {/each}
  </div>
{:else}
  <div class="wrap" onwheel={wheel}>
    {#if layout === 'title' && cur}
      <div class="sticky title">
        <button
          type="button"
          class="pick"
          aria-haspopup="menu"
          title={categories.length > 1 ? 'Switch category (← →)' : undefined}
          onclick={pick}
        >
          <span class="tname">{cur.label}</span>
          <span class="tcount tabular">{cur.count}</span>
          {#if categories.length > 1}<Icon name="chevron-down" size={14} stroke={2.4} />{/if}
        </button>
        {#if trailing}<div class="trail">{@render trailing()}</div>{/if}
      </div>
    {:else if layout === 'tabs' && categories.length > 1}
      <div class="sticky tabs">
        <div class="tabrow">
          <Tabs
            {label}
            value={current}
            onchange={(v) => (current = v)}
            tabs={categories.map((c) => ({ value: c.key, label: c.label, count: c.count }))}
          />
        </div>
        {#if trailing}{@render trailing()}{/if}
      </div>
    {/if}
    {@render body(current)}
  </div>
{/if}

<style>
  .wrap {
    display: flex;
    flex-direction: column;
    gap: 22px;
  }
  .sticky {
    position: sticky;
    top: var(--layout-titlebar);
    z-index: 20;
    display: flex;
    align-items: center;
    gap: 8px;
    margin: -8px calc(-1 * var(--page-x)) 0;
    padding: 8px var(--page-x) 0;
    background: color-mix(in srgb, var(--color-bg) 86%, transparent);
    backdrop-filter: blur(20px) saturate(1.6);
    -webkit-backdrop-filter: blur(20px) saturate(1.6);
  }
  .tabrow {
    flex: 1;
    min-width: 0;
  }
  .title {
    justify-content: space-between;
    padding-bottom: 8px;
    border-bottom: 0.5px solid var(--color-separator);
  }
  .pick {
    display: inline-flex;
    align-items: baseline;
    gap: 8px;
    padding: 4px 8px;
    margin-left: -8px;
    border: none;
    border-radius: var(--radius-sm);
    background: none;
    color: var(--color-text);
    cursor: pointer;
  }
  .pick:hover {
    background: var(--color-hover);
  }
  .pick :global(.yorin-icon) {
    align-self: center;
    color: var(--color-text-2);
  }
  .tname {
    font-size: 20px;
    font-weight: 700;
    letter-spacing: -0.01em;
  }
  .tcount {
    font-size: 14px;
    font-weight: 600;
    color: var(--color-text-2);
  }
  .trail {
    display: flex;
    align-items: center;
    gap: 6px;
  }
  .sections {
    display: flex;
    flex-direction: column;
    gap: 18px;
  }
  .shead {
    position: sticky;
    top: var(--layout-titlebar);
    z-index: 20;
    display: flex;
    align-items: center;
    gap: 8px;
    width: calc(100% + 2 * var(--page-x));
    margin: 0 calc(-1 * var(--page-x));
    padding: 8px var(--page-x);
    border: none;
    border-bottom: 0.5px solid var(--color-separator);
    background: color-mix(in srgb, var(--color-bg) 86%, transparent);
    backdrop-filter: blur(20px) saturate(1.6);
    -webkit-backdrop-filter: blur(20px) saturate(1.6);
    color: var(--color-text);
    text-align: left;
    cursor: pointer;
  }
  .chev {
    display: grid;
    color: var(--color-text-2);
    transition: transform var(--dur-fast);
  }
  .chev.open {
    transform: rotate(90deg);
  }
  .sname {
    font-size: 16px;
    font-weight: 700;
  }
  .scount {
    font-size: 13px;
    font-weight: 600;
    color: var(--color-text-2);
  }
  .sbody {
    padding-top: 14px;
  }
</style>
