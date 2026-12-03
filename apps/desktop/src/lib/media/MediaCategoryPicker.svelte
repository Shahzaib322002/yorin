<script lang="ts">
  import { errorText } from '$lib/api';
  import Button from '$lib/ds/components/Button.svelte';
  import Icon from '$lib/ds/components/Icon.svelte';
  import Sheet from '$lib/ds/components/Sheet.svelte';
  import { ui } from '$lib/stores/ui.svelte';
  import { mediaApi } from './index';
  import type { MediaCategory } from './types';

  /**
   * The media categories sheet: three-state boxes when several titles are picked (a dash = only some have it;
   * untouched dashes are left alone), "New category", changes applied on Save.
   */
  let {
    open = $bindable(false),
    title = 'Categories',
    action = 'Save',
    /** The category ids each picked title has now (one array per title). */
    current = [],
    onsave,
  }: {
    open?: boolean;
    title?: string;
    action?: string;
    current?: number[][];
    onsave: (categoryIdsPerTitle: (old: number[]) => number[]) => void;
  } = $props();

  let cats = $state<MediaCategory[]>([]);
  /** id → 'on' | 'off' | 'some' */
  let picks = $state<Record<number, 'on' | 'off' | 'some'>>({});
  let touched = $state<Set<number>>(new Set());
  let name = $state('');

  $effect(() => {
    if (!open) return;
    name = '';
    touched = new Set();
    void mediaApi.categories().then((c) => {
      cats = c;
      const next: Record<number, 'on' | 'off' | 'some'> = {};
      for (const cat of c) {
        const n = current.filter((ids) => ids.includes(cat.id)).length;
        next[cat.id] = n === 0 ? 'off' : n === current.length ? 'on' : 'some';
      }
      picks = next;
    });
  });

  function toggle(id: number) {
    picks = { ...picks, [id]: picks[id] === 'on' ? 'off' : 'on' };
    touched = new Set([...touched, id]);
  }

  async function add() {
    const n = name.trim();
    if (!n) return;
    try {
      const c = await mediaApi.createCategory(n);
      cats = [...cats, c];
      picks = { ...picks, [c.id]: 'on' };
      touched = new Set([...touched, c.id]);
      name = '';
    } catch (e) {
      ui.toast({ title: 'Could not add the category', detail: errorText(e), tone: 'danger' });
    }
  }

  function save() {
    open = false;
    const snapshot = { ...picks };
    const changed = [...touched];
    onsave((old) => {
      let ids = [...old];
      for (const id of changed) {
        ids = ids.filter((x) => x !== id);
        if (snapshot[id] === 'on') ids.push(id);
      }
      return ids;
    });
  }
</script>

<Sheet bind:open label={title} width={420}>
  <div class="c">
    <h2 class="t-title3">{title}</h2>
    <div class="list">
      {#each cats as c (c.id)}
        {@const s = picks[c.id] ?? 'off'}
        <button
          type="button"
          class="row"
          role="checkbox"
          aria-checked={s === 'some' ? 'mixed' : s === 'on'}
          onclick={() => toggle(c.id)}
        >
          <span class="box" class:on={s !== 'off'}>
            {#if s === 'on'}<Icon name="check" size={12} stroke={3} />{:else if s === 'some'}<Icon
                name="minus"
                size={12}
                stroke={3}
              />{/if}
          </span>
          <span class="lbl">{c.name}</span>
        </button>
      {:else}
        <p class="t-2 empty">No categories yet.</p>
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
    <div class="row-end">
      <Button variant="ghost" onclick={() => (open = false)}>Cancel</Button>
      <Button variant="mode" data-autofocus onclick={save}>{action}</Button>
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
