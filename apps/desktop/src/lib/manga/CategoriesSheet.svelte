<script lang="ts">
  import { api, errorText } from '$lib/api';
  import type { Category } from '$lib/api/types';
  import Button from '$lib/ds/components/Button.svelte';
  import Icon from '$lib/ds/components/Icon.svelte';
  import IconButton from '$lib/ds/components/IconButton.svelte';
  import Sheet from '$lib/ds/components/Sheet.svelte';
  import { ui } from '$lib/stores/ui.svelte';
  import { inCategory } from './library';
  import { library } from './stores.svelte';

  /** Create, rename, reorder (arrows or drag) and delete categories. */
  let { open = $bindable(false) }: { open?: boolean } = $props();

  let order = $state<Category[]>([]);
  let editing = $state<number | null>(null);
  let draftName = $state('');
  let confirmDelete = $state<number | null>(null);
  let newName = $state('');
  let dragId = $state<number | null>(null);

  $effect(() => {
    if (open) order = library.categories.filter((c) => c.id !== 0);
  });

  async function run(task: () => Promise<unknown>, failMsg: string) {
    try {
      await task();
      await library.load();
      order = library.categories.filter((c) => c.id !== 0);
    } catch (e) {
      ui.toast({ title: failMsg, detail: errorText(e), tone: 'danger' });
    }
  }

  function move(i: number, d: number) {
    const j = i + d;
    if (j < 0 || j >= order.length) return;
    const next = [...order];
    [next[i], next[j]] = [next[j]!, next[i]!];
    order = next;
    void run(() => api.reorderCategories(next.map((c) => c.id)), 'Could not reorder');
  }

  function dropOn(target: number) {
    if (dragId === null || dragId === target) return;
    const from = order.findIndex((c) => c.id === dragId);
    const to = order.findIndex((c) => c.id === target);
    const next = [...order];
    const [m] = next.splice(from, 1);
    next.splice(to, 0, m!);
    order = next;
    dragId = null;
    void run(() => api.reorderCategories(next.map((c) => c.id)), 'Could not reorder');
  }

  function rename(c: Category) {
    const n = draftName.trim();
    editing = null;
    if (!n || n === c.name) return;
    void run(() => api.renameCategory(c.id, n), 'Could not rename');
  }
</script>

<Sheet bind:open label="Edit categories" width={480}>
  <div class="c">
    <h2 class="t-title3">Categories</h2>
    <p class="t-2 t-footnote">Drag to reorder. Titles in a deleted category move to Default.</p>
    <ul class="list">
      {#each order as c, i (c.id)}
        {@const count = inCategory(library.entries, c.id).length}
        <li
          class="row"
          class:dragging={dragId === c.id}
          draggable={editing !== c.id}
          ondragstart={(e) => {
            dragId = c.id;
            e.dataTransfer?.setData('text/plain', String(c.id));
          }}
          ondragend={() => (dragId = null)}
          ondragover={(e) => e.preventDefault()}
          ondrop={(e) => {
            e.preventDefault();
            dropOn(c.id);
          }}
        >
          <span class="grip"><Icon name="grip" size={15} /></span>
          {#if editing === c.id}
            <!-- svelte-ignore a11y_autofocus -->
            <input
              class="name-input"
              bind:value={draftName}
              autofocus
              aria-label="Category name"
              onkeydown={(e) => {
                if (e.key === 'Enter') rename(c);
                if (e.key === 'Escape') {
                  e.stopPropagation();
                  editing = null;
                }
              }}
              onblur={() => rename(c)}
            />
          {:else}
            <button
              type="button"
              class="name"
              onclick={() => {
                editing = c.id;
                draftName = c.name;
              }}
            >
              {c.name}
              <span class="n tabular">{count}</span>
            </button>
          {/if}
          {#if confirmDelete === c.id}
            <Button
              size="sm"
              variant="danger"
              onclick={() => {
                confirmDelete = null;
                void run(() => api.deleteCategory(c.id), 'Could not delete');
              }}
            >
              Delete
            </Button>
            <Button size="sm" variant="ghost" onclick={() => (confirmDelete = null)}>Keep</Button>
          {:else}
            <IconButton
              icon="arrow-up"
              label="Move up"
              size="sm"
              disabled={i === 0}
              onclick={() => move(i, -1)}
            />
            <IconButton
              icon="arrow-down"
              label="Move down"
              size="sm"
              disabled={i === order.length - 1}
              onclick={() => move(i, 1)}
            />
            <IconButton icon="trash" label="Delete" size="sm" onclick={() => (confirmDelete = c.id)} />
          {/if}
        </li>
      {:else}
        <li class="empty t-2">No categories. Everything lives in Default.</li>
      {/each}
    </ul>
    <form
      class="new"
      onsubmit={(e) => {
        e.preventDefault();
        const n = newName.trim();
        if (!n) return;
        newName = '';
        void run(() => api.createCategory(n), 'Could not add the category');
      }}
    >
      <Icon name="plus" size={15} stroke={2.2} />
      <input type="text" bind:value={newName} placeholder="New category" aria-label="New category" />
      {#if newName.trim()}<Button size="sm" type="submit">Add</Button>{/if}
    </form>
    <div class="end"><Button variant="primary" onclick={() => (open = false)}>Done</Button></div>
  </div>
</Sheet>

<style>
  .c {
    display: flex;
    flex-direction: column;
    gap: 10px;
  }
  .list {
    list-style: none;
    margin: 6px 0 0;
    padding: 0;
    border-radius: var(--radius-lg);
    background: var(--color-card);
    box-shadow: 0 0 0 0.5px var(--color-hairline);
    max-height: 380px;
    overflow-y: auto;
  }
  .row {
    display: flex;
    align-items: center;
    gap: 4px;
    height: 44px;
    padding: 0 8px 0 6px;
    border-bottom: 0.5px solid var(--color-separator);
  }
  .row:last-child {
    border-bottom: none;
  }
  .row.dragging {
    opacity: 0.4;
  }
  .grip {
    color: var(--color-text-3);
    display: grid;
    padding: 0 4px;
    cursor: grab;
  }
  .name {
    flex: 1;
    display: flex;
    align-items: center;
    gap: 8px;
    height: 32px;
    padding: 0 6px;
    border: none;
    border-radius: 7px;
    background: none;
    text-align: left;
    font-size: 14px;
    font-weight: 500;
  }
  .name:hover {
    background: var(--color-hover);
  }
  .n {
    font-size: 12px;
    color: var(--color-text-3);
  }
  .name-input {
    flex: 1;
    height: 32px;
    padding: 0 8px;
    border: none;
    border-radius: 7px;
    background: var(--color-fill);
    font-size: 14px;
    box-shadow: 0 0 0 2px var(--color-focus);
  }
  .empty {
    padding: 16px;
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
  .end {
    display: flex;
    justify-content: flex-end;
    margin-top: 6px;
  }
</style>
