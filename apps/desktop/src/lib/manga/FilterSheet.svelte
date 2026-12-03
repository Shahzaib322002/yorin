<script lang="ts">
  import Button from '$lib/ds/components/Button.svelte';
  import Icon from '$lib/ds/components/Icon.svelte';
  import Sheet from '$lib/ds/components/Sheet.svelte';
  import {
    TRI_EXCLUDE,
    TRI_INCLUDE,
    changedCount,
    cycleTri,
    isFilter,
    nextSort,
    resetFilters,
    withState,
    type FilterJSON,
  } from './filters';

  /**
   * A source's filters, drawn from the SDK's JSON: header, separator, text, checkbox, tri-state, select, sort
   * and groups. Edits a draft; Apply hands the whole list back in its original order.
   */
  let {
    open = $bindable(false),
    filters,
    defaults,
    onapply,
  }: {
    open?: boolean;
    filters: unknown[];
    defaults: unknown[];
    onapply: (filters: unknown[]) => void;
  } = $props();

  let draft = $state<unknown[]>([]);
  $effect(() => {
    if (open) draft = structuredClone($state.snapshot(filters) as unknown[]);
  });
  const changed = $derived(changedCount(draft, defaults));

  function set(path: number[], state: unknown) {
    draft = withState($state.snapshot(draft) as unknown[], path, state);
  }

  function groupActive(f: FilterJSON & { type: 'group' }, i: number): number {
    const def = defaults[i];
    return isFilter(def) && def.type === 'group' ? changedCount(f.state, def.state) : 0;
  }
</script>

{#snippet tri(f: FilterJSON & { type: 'tristate' }, path: number[], chip: boolean)}
  <button
    type="button"
    class={chip ? 'chip' : 'row'}
    class:inc={f.state === TRI_INCLUDE}
    class:exc={f.state === TRI_EXCLUDE}
    role="checkbox"
    aria-checked={f.state === TRI_INCLUDE ? 'true' : f.state === TRI_EXCLUDE ? 'mixed' : 'false'}
    title={f.state === TRI_EXCLUDE ? 'Excluded' : f.state === TRI_INCLUDE ? 'Included' : 'Click to include'}
    onclick={() => set(path, cycleTri(f.state))}
  >
    <span class="box">
      {#if f.state === TRI_INCLUDE}<Icon
          name="check"
          size={12}
          stroke={3}
        />{:else if f.state === TRI_EXCLUDE}<Icon name="close" size={12} stroke={3} />{/if}
    </span>
    <span class="lbl">{f.name}</span>
  </button>
{/snippet}

{#snippet check(f: FilterJSON & { type: 'checkbox' }, path: number[], chip: boolean)}
  <button
    type="button"
    class={chip ? 'chip' : 'row'}
    class:inc={f.state}
    role="checkbox"
    aria-checked={f.state}
    onclick={() => set(path, !f.state)}
  >
    <span class="box">
      {#if f.state}<Icon name="check" size={12} stroke={3} />{/if}
    </span>
    <span class="lbl">{f.name}</span>
  </button>
{/snippet}

{#snippet field(f: FilterJSON, path: number[], inGroup: boolean)}
  {#if f.type === 'header'}
    <h3 class="t-overline head">{f.name}</h3>
  {:else if f.type === 'separator'}
    <hr />
  {:else if f.type === 'text'}
    <label class="text">
      <span class="t-footnote t-2">{f.name}</span>
      <input
        type="text"
        value={f.state}
        placeholder={f.name}
        oninput={(e) => set(path, e.currentTarget.value)}
      />
    </label>
  {:else if f.type === 'checkbox'}
    {@render check(f, path, inGroup)}
  {:else if f.type === 'tristate'}
    {@render tri(f, path, inGroup)}
  {:else if f.type === 'select'}
    <label class="select">
      <span class="lbl">{f.name}</span>
      <span class="sel">
        <select value={f.state} onchange={(e) => set(path, Number(e.currentTarget.value))}>
          {#each f.values as v, vi (vi)}<option value={vi}>{v}</option>{/each}
        </select>
        <Icon name="chevron-down" size={14} stroke={2.2} />
      </span>
    </label>
  {:else if f.type === 'sort'}
    <div class="sort">
      <span class="t-footnote t-2">{f.name}</span>
      <div class="opts">
        {#each f.values as v, vi (vi)}
          {@const on = f.state?.index === vi}
          <button
            type="button"
            class="opt"
            class:on
            aria-pressed={on}
            onclick={() => set(path, nextSort(f.state, vi))}
          >
            {v}
            {#if on}<Icon name={f.state?.ascending ? 'arrow-up' : 'arrow-down'} size={13} stroke={2.4} />{/if}
          </button>
        {/each}
      </div>
    </div>
  {:else if f.type === 'group'}
    {@const n = path.length === 1 ? groupActive(f, path[0]!) : 0}
    <details class="group" open={n > 0}>
      <summary>
        <Icon name="forward" size={14} stroke={2.2} class="chev" />
        <span class="lbl">{f.name}</span>
        {#if n}<span class="count tabular">{n}</span>{/if}
      </summary>
      <div class="kids">
        {#each f.state as child, ci (ci)}
          {#if isFilter(child)}{@render field(child, [...path, ci], true)}{/if}
        {/each}
      </div>
    </details>
  {/if}
{/snippet}

<Sheet bind:open label="Filters" width={560} padded={false}>
  <header>
    <h2 class="t-title3">Filters</h2>
    <Button
      size="sm"
      variant="ghost"
      disabled={changed === 0}
      onclick={() => (draft = resetFilters(defaults))}
    >
      Reset
    </Button>
  </header>
  <div class="body">
    {#each draft as f, i (i)}
      {#if isFilter(f)}{@render field(f, [i], false)}{/if}
    {/each}
  </div>
  <footer>
    <Button variant="ghost" onclick={() => (open = false)}>Cancel</Button>
    <Button
      variant="primary"
      onclick={() => {
        onapply($state.snapshot(draft) as unknown[]);
        open = false;
      }}
    >
      {changed ? `Apply ${changed} filter${changed === 1 ? '' : 's'}` : 'Apply'}
    </Button>
  </footer>
</Sheet>

<style>
  header,
  footer {
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: 8px;
    padding: 20px 24px 12px;
  }
  footer {
    justify-content: flex-end;
    padding: 12px 24px 20px;
    border-top: 0.5px solid var(--color-separator);
  }
  .body {
    flex: 1;
    min-height: 0;
    overflow-y: auto;
    padding: 4px 24px 20px;
    display: flex;
    flex-direction: column;
    gap: 6px;
  }
  .head {
    padding: 10px 0 2px;
    text-transform: none;
    letter-spacing: 0;
    font-size: 12.5px;
    font-weight: 500;
    color: var(--color-text-2);
  }
  hr {
    width: 100%;
    border: none;
    height: 0.5px;
    background: var(--color-separator);
    margin: 8px 0;
  }
  .row,
  .select {
    display: flex;
    align-items: center;
    gap: 12px;
    min-height: 40px;
    padding: 0 12px;
    border: none;
    border-radius: 10px;
    background: var(--color-card);
    text-align: left;
    font-size: 14px;
  }
  .row:hover {
    background: var(--color-hover);
  }
  .lbl {
    flex: 1;
  }
  .box {
    width: 18px;
    height: 18px;
    flex: none;
    border-radius: 5px;
    display: grid;
    place-items: center;
    box-shadow: inset 0 0 0 1.5px var(--color-text-3);
    color: var(--mode-on, #fff);
  }
  .inc .box {
    background: var(--mode-accent, var(--color-primary));
    box-shadow: none;
  }
  .exc .box {
    background: var(--color-danger);
    box-shadow: none;
    color: #fff;
  }
  .exc .lbl {
    text-decoration: line-through;
    color: var(--color-text-2);
  }
  .chip {
    display: inline-flex;
    align-items: center;
    gap: 7px;
    height: 32px;
    padding: 0 12px 0 8px;
    border: none;
    border-radius: var(--radius-pill);
    background: var(--color-fill);
    font-size: 13px;
  }
  .chip:hover {
    background: var(--color-fill-2);
  }
  .chip .lbl {
    flex: none;
  }
  .chip .box {
    width: 16px;
    height: 16px;
    border-radius: 50%;
  }
  .text {
    display: flex;
    flex-direction: column;
    gap: 5px;
    padding: 4px 0;
  }
  input[type='text'] {
    height: 38px;
    padding: 0 12px;
    border: none;
    border-radius: 10px;
    background: var(--color-fill);
    font-size: 14px;
  }
  input[type='text']:focus-visible {
    box-shadow: 0 0 0 2px var(--color-focus);
  }
  .sel {
    position: relative;
    display: flex;
    align-items: center;
    color: var(--color-text-2);
  }
  select {
    appearance: none;
    border: none;
    background: var(--color-fill);
    border-radius: 8px;
    height: 28px;
    padding: 0 28px 0 10px;
    font-size: 13px;
    color: var(--color-text);
  }
  .sel :global(.yorin-icon) {
    position: absolute;
    right: 8px;
    pointer-events: none;
  }
  .sort {
    display: flex;
    flex-direction: column;
    gap: 6px;
    padding: 4px 0;
  }
  .opts {
    display: flex;
    flex-wrap: wrap;
    gap: 6px;
  }
  .opt {
    display: inline-flex;
    align-items: center;
    gap: 5px;
    height: 32px;
    padding: 0 12px;
    border: none;
    border-radius: var(--radius-pill);
    background: var(--color-fill);
    font-size: 13px;
  }
  .opt.on {
    background: var(--mode-accent, var(--color-primary));
    color: var(--mode-on, #fff);
    font-weight: 600;
  }
  .group {
    border-radius: 12px;
    background: var(--color-card);
  }
  summary {
    display: flex;
    align-items: center;
    gap: 8px;
    height: 42px;
    padding: 0 12px;
    list-style: none;
    font-size: 14px;
    font-weight: 600;
  }
  summary::-webkit-details-marker {
    display: none;
  }
  summary :global(.chev) {
    color: var(--color-text-3);
    transition: transform var(--dur-fast);
  }
  .group[open] summary :global(.chev) {
    transform: rotate(90deg);
  }
  .count {
    min-width: 20px;
    height: 20px;
    padding: 0 6px;
    border-radius: 10px;
    background: var(--mode-accent, var(--color-primary));
    color: var(--mode-on, #fff);
    font-size: 11px;
    line-height: 20px;
    text-align: center;
  }
  .kids {
    display: flex;
    flex-wrap: wrap;
    gap: 6px;
    padding: 0 12px 12px;
  }
  .kids .select,
  .kids .text,
  .kids .sort {
    width: 100%;
  }
</style>
