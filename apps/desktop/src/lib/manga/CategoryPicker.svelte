<script lang="ts">
  import { api, errorText } from '$lib/api';
  import Button from '$lib/ds/components/Button.svelte';
  import Icon from '$lib/ds/components/Icon.svelte';
  import Sheet from '$lib/ds/components/Sheet.svelte';
  import { ui } from '$lib/stores/ui.svelte';
  import { library } from './stores.svelte';

  /** Pick categories for one or more titles (Add to library, Move to category). None = Default. */
  let {
    open = $bindable(false),
    title = 'Set categories',
    action = 'Save',
    initial = [],
    onsave,
  }: {
    open?: boolean;
    title?: string;
    action?: string;
    initial?: number[];
    onsave: (categoryIds: number[]) => void;
  } = $props();

  let picked = $state<number[]>([]);
  let name = $state('');
  const cats = $derived(library.categories.filter((c) => c.id !== 0));

  $effect(() => {
    if (open) {
      picked = [...initial];
      name = '';
    }
  });

  function toggle(id: number) {
    picked = picked.includes(id) ? picked.filter((p) => p !== id) : [...picked, id];
  }

  async function add() {
    const n = name.trim();
    if (!n) return;
    try {
      const c = await api.createCategory(n);
      await library.load();
      picked = [...picked, c.id];
      name = '';
    } catch (e) {
      ui.toast({ title: 'Could not add the category', detail: errorText(e), tone: 'danger' });
    }
  }
</script>

<Sheet bind:open label={title} width={420}>
  <div class="c">
    <h2 class="t-title3">{title}</h2>
    <div class="list">
      {#each cats as c (c.id)}
        {@const on = picked.includes(c.id)}
        <button type="button" class="row" role="checkbox" aria-checked={on} onclick={() => toggle(c.id)}>
          <span class="box" class:on>
            {#if on}<Icon name="check" size={12} stroke={3} />{/if}
          </span>
          <span class="lbl">{c.name}</span>
        </button>
      {:else}
        <p class="t-2 empty">No categories yet. Titles go to Default.</p>
      {/each}
    </div>
    <form
      class="new"
      onsubmit={(e) => {
        e.preventDefault();
        void add();
      }}
    >
      <Icon name="plus" size={15} stroke={2.2} />
      <input type="text" bind:value={name} placeholder="New category" aria-label="New category" />
      {#if name.trim()}<Button size="sm" type="submit">Add</Button>{/if}
    </form>
    <p class="t-footnote t-3">With nothing ticked, titles go to Default.</p>
    <div class="row-end">
      <Button variant="ghost" onclick={() => (open = false)}>Cancel</Button>
      <Button
        variant="primary"
        data-autofocus
        onclick={() => {
          open = false;
          onsave([...picked]);
        }}
      >
        {action}
      </Button>
    </div>
  </div>
</Sheet>

<style>
  .c {
    display: flex;
    flex-direction: column;
    gap: 12px;
  }
  .list {
    display: flex;
    flex-direction: column;
    max-height: 320px;
    overflow-y: auto;
    border-radius: var(--radius-lg);
    background: var(--color-card);
    box-shadow: 0 0 0 0.5px var(--color-hairline);
  }
  .row {
    display: flex;
    align-items: center;
    gap: 12px;
    height: 42px;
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
  .row:hover {
    background: var(--color-hover);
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
  .box.on {
    background: var(--mode-accent, var(--color-primary));
    box-shadow: none;
  }
  .lbl {
    flex: 1;
  }
  .empty {
    padding: 14px;
    font-size: 13.5px;
  }
  .new {
    display: flex;
    align-items: center;
    gap: 10px;
    height: 40px;
    padding: 0 6px 0 14px;
    border-radius: 10px;
    background: var(--color-fill);
    color: var(--color-text-2);
  }
  .new input {
    flex: 1;
    border: none;
    background: none;
    font-size: 14px;
    color: var(--color-text);
  }
  .row-end {
    display: flex;
    justify-content: flex-end;
    gap: 8px;
    margin-top: 4px;
  }
</style>
