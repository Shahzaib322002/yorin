<script lang="ts">
  import { errorText } from '$lib/api';
  import Icon from '$lib/ds/components/Icon.svelte';
  import { pop } from '$lib/ds/components/motion';
  import { portal } from '$lib/ds/components/portal';
  import { keys } from '$lib/keys/scopes.svelte';
  import { ui } from '$lib/stores/ui.svelte';
  import { mediaApi } from './index';
  import {
    applyChange,
    explicitStatus,
    sectionCategories,
    statusNames,
    type CategoryChange,
    type MediaSection,
    type MediaStatusName,
  } from './library-view';
  import { saveCategoryChange } from './status';
  import type { MediaCategory } from './types';

  /**
   * The quick status and categories popover (title page, library right-click › Move to…, the selection bar): one
   * status (or Automatic: progress decides) and the library's own categories as checkboxes, each click applied
   * at once. For several titles a status shows only when all share it and a category box is mixed when some have it.
   */
  let {
    open = $bindable(false),
    /** Where it opens (the top-left corner, kept inside the window). */
    x = 0,
    y = 0,
    /** Opens upwards: `y` is its bottom edge (the selection bar). */
    up = false,
    titles,
    section,
    onchange,
  }: {
    open?: boolean;
    x?: number;
    y?: number;
    up?: boolean;
    titles: { id: number; categoryIds: number[] }[];
    section: MediaSection;
    onchange?: () => void;
  } = $props();

  const statusIcon: Record<MediaStatusName, string> = {
    Watching: 'play-circle',
    'Plan to watch': 'bookmark',
    Completed: 'check-circle',
    'On hold': 'pause-circle',
    Dropped: 'circle-x',
  };

  let cats = $state<MediaCategory[]>([]);
  /** The titles as edited here, so each click shows at once. */
  let local = $state<{ id: number; categoryIds: number[] }[]>([]);
  let el = $state<HTMLDivElement>();
  let pos = $state({ x: 0, y: 0 });

  $effect(() => {
    if (!open) return;
    local = titles.map((t) => ({ id: t.id, categoryIds: [...t.categoryIds] }));
    void mediaApi.categories().then((c) => (cats = c));
  });

  $effect(() => {
    if (!open || !el) return;
    const node = el;
    // Kept inside the window, also once the categories load and it grows.
    const place = () => {
      const w = node.offsetWidth;
      const h = node.offsetHeight;
      pos = {
        x: Math.max(8, Math.min(x, window.innerWidth - w - 8)),
        y: Math.max(8, Math.min(up ? y - h : y, window.innerHeight - h - 8)),
      };
    };
    place();
    const ro = new ResizeObserver(place);
    ro.observe(node);
    el.focus();
    const off = keys.push('quick-categories', [{ combo: 'Escape', run: () => (open = false) }], {
      modal: true,
    });
    // The button that opened it toggles it itself (`data-quick-anchor`).
    const outside = (e: MouseEvent) => {
      const t = e.target as HTMLElement;
      if (!el?.contains(t) && !t.closest?.('[data-quick-anchor]')) open = false;
    };
    window.addEventListener('mousedown', outside, true);
    window.addEventListener('resize', close);
    return () => {
      ro.disconnect();
      off();
      window.removeEventListener('mousedown', outside, true);
      window.removeEventListener('resize', close);
    };
  });
  const close = () => (open = false);

  const own = $derived(sectionCategories(cats, section));
  const statuses = $derived(local.map((t) => explicitStatus(t.categoryIds, cats)));
  /** The status every title shares (`null`: all Automatic), or undefined when they differ. */
  const shared = $derived(
    statuses.length && statuses.every((s) => s === statuses[0]) ? statuses[0] : undefined,
  );
  const boxOf = (id: number) => {
    const n = local.filter((t) => t.categoryIds.includes(id)).length;
    return n === 0 ? 'off' : n === local.length ? 'on' : 'some';
  };

  async function apply(change: CategoryChange) {
    const before = local;
    local = local.map((t) => ({ ...t, categoryIds: applyChange(t.categoryIds, cats, change) }));
    try {
      cats = await saveCategoryChange(before, change);
      // A first status pick may have created the status categories: recompute with their ids.
      local = before.map((t) => ({ ...t, categoryIds: applyChange(t.categoryIds, cats, change) }));
      onchange?.();
    } catch (e) {
      local = before;
      ui.toast({ title: 'Could not change the categories', detail: errorText(e), tone: 'danger' });
    }
  }
</script>

{#if open}
  <div
    bind:this={el}
    use:portal
    class="pop"
    role="dialog"
    aria-label="Status and categories"
    tabindex="-1"
    style:left="{pos.x}px"
    style:top="{pos.y}px"
    transition:pop={{ y: -4, scale: 0.98, duration: 200 }}
  >
    <div class="h">Status</div>
    <div class="statuses" role="radiogroup" aria-label="Status">
      {#each statusNames as s (s)}
        <button
          type="button"
          role="radio"
          aria-checked={shared === s}
          class="st"
          class:on={shared === s}
          onclick={() => void apply({ status: shared === s ? null : s })}
        >
          <Icon name={statusIcon[s]} size={15} stroke={2} />
          <span>{s}</span>
        </button>
      {/each}
      <button
        type="button"
        role="radio"
        aria-checked={shared === null}
        class="st auto"
        class:on={shared === null}
        title="No status of its own: what you watched decides (Plan to watch, Watching, Completed)"
        onclick={() => void apply({ status: null })}
      >
        <Icon name="wand" size={15} stroke={2} />
        <span>Automatic</span>
      </button>
    </div>
    {#if own.length}
      <div class="h">Categories</div>
      <div class="list">
        {#each own as c (c.id)}
          {@const s = boxOf(c.id)}
          <button
            type="button"
            class="row"
            role="checkbox"
            aria-checked={s === 'some' ? 'mixed' : s === 'on'}
            onclick={() => void apply(s === 'on' ? { remove: [c.id] } : { add: [c.id] })}
          >
            <span class="box" class:on={s !== 'off'}>
              {#if s === 'on'}<Icon name="check" size={11} stroke={3} />{:else if s === 'some'}<Icon
                  name="minus"
                  size={11}
                  stroke={3}
                />{/if}
            </span>
            <span class="lbl">{c.name}</span>
          </button>
        {/each}
      </div>
    {/if}
  </div>
{/if}

<style>
  .pop {
    position: fixed;
    z-index: 960;
    width: 268px;
    max-height: calc(100vh - 16px);
    overflow-y: auto;
    overscroll-behavior: contain;
    padding: 8px;
    border-radius: 14px;
    background: color-mix(in srgb, var(--color-elevated) 90%, transparent);
    backdrop-filter: blur(28px) saturate(1.7);
    -webkit-backdrop-filter: blur(28px) saturate(1.7);
    box-shadow:
      var(--shadow-3),
      0 0 0 0.5px var(--color-separator);
    transform-origin: top left;
    outline: none;
  }
  .h {
    padding: 4px 6px 6px;
    font-size: 11px;
    font-weight: 600;
    letter-spacing: 0.04em;
    text-transform: uppercase;
    color: var(--color-text-2);
  }
  .h:not(:first-child) {
    margin-top: 6px;
  }
  .statuses {
    display: grid;
    grid-template-columns: 1fr 1fr;
    gap: 4px;
  }
  .st {
    display: flex;
    align-items: center;
    gap: 7px;
    height: 32px;
    padding: 0 9px;
    border: none;
    border-radius: 8px;
    background: var(--color-fill);
    font-size: 12.5px;
    text-align: left;
    color: var(--color-text);
    white-space: nowrap;
  }
  .st:hover {
    background: var(--color-hover);
  }
  .st.on {
    background: var(--mode-accent, var(--color-primary));
    color: var(--mode-on, #fff);
  }
  .st.auto:not(.on) {
    color: var(--color-text-2);
  }
  .list {
    display: flex;
    flex-direction: column;
  }
  .row {
    display: flex;
    align-items: center;
    gap: 10px;
    height: 30px;
    padding: 0 8px;
    border: none;
    border-radius: 7px;
    background: none;
    font-size: 13px;
    text-align: left;
  }
  .row:hover {
    background: var(--color-hover);
  }
  .box {
    width: 16px;
    height: 16px;
    border-radius: 4px;
    display: grid;
    place-items: center;
    box-shadow: inset 0 0 0 1.5px var(--color-text-3);
    color: var(--mode-on, #fff);
  }
  .box.on {
    background: var(--mode-accent, var(--color-primary));
    box-shadow: none;
  }
  .lbl {
    flex: 1;
    white-space: nowrap;
    overflow: hidden;
    text-overflow: ellipsis;
  }
</style>
