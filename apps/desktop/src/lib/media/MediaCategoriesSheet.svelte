<script lang="ts">
  import { errorText } from '$lib/api';
  import Button from '$lib/ds/components/Button.svelte';
  import Icon from '$lib/ds/components/Icon.svelte';
  import IconButton from '$lib/ds/components/IconButton.svelte';
  import Sheet from '$lib/ds/components/Sheet.svelte';
  import { movedSmart } from '$lib/manga/smart';
  import { ui } from '$lib/stores/ui.svelte';
  import { mediaApi } from './index';
  import { mergedOrder, sectionCategories, type MediaSection } from './library-view';
  import type { MediaCategory } from './types';

  /**
   * One video library's categories (Anime, or Movies & TV): add, rename, reorder (arrows or drag), delete. New ones
   * belong to this library only; shared ones (made on a phone) show in both and can be kept here only.
   */
  let {
    open = $bindable(false),
    section,
    counts = {},
    onchange,
  }: {
    open?: boolean;
    section: MediaSection;
    /** Titles per category id, for the counts. */
    counts?: Record<number, number>;
    onchange?: () => void;
  } = $props();

  const otherName = $derived(section === 'anime' ? 'Movies & TV' : 'Anime');
  let all = $state<MediaCategory[]>([]);
  const order = $derived(sectionCategories(all, section));
  let editing = $state<number | null>(null);
  let draftName = $state('');
  let confirmDelete = $state<number | null>(null);
  let newName = $state('');
  let dragId = $state<number | null>(null);

  async function reload() {
    all = await mediaApi.categories();
  }
  $effect(() => {
    if (open) void reload();
  });

  async function run(task: () => Promise<unknown>, failMsg: string) {
    try {
      await task();
      await reload();
      onchange?.();
    } catch (e) {
      ui.toast({ title: failMsg, detail: errorText(e), tone: 'danger' });
    }
  }

  function reorder(next: MediaCategory[]) {
    const ids = mergedOrder(
      [...all].sort((a, b) => a.sort - b.sort).map((c) => c.id),
      next.map((c) => c.id),
    );
    all = all.map((c) => ({ ...c, sort: ids.indexOf(c.id) }));
    void run(() => mediaApi.reorderCategories(ids), 'Could not reorder');
  }

  function dropOn(target: number) {
    if (dragId === null || dragId === target) return;
    reorder(
      movedSmart(
        order,
        order.findIndex((c) => c.id === dragId),
        order.findIndex((c) => c.id === target),
      ),
    );
    dragId = null;
  }

  function rename(c: MediaCategory) {
    const n = draftName.trim();
    editing = null;
    if (!n || n === c.name) return;
    void run(() => mediaApi.renameCategory(c.id, n), 'Could not rename');
  }
</script>

<Sheet bind:open label="Edit categories" width={500}>
  <div class="c">
    <h2 class="t-title3">{section === 'anime' ? 'Anime' : 'Movies & TV'} categories</h2>
    <p class="t-2 t-footnote">
      Drag to reorder. Deleting a category keeps its titles in your library. Watching, Plan to watch and the
      other statuses are the status filters above the grid.
    </p>
    <ul class="list">
      {#each order as c, i (c.id)}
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
              <span class="n tabular">{counts[c.id] ?? 0}</span>
              {#if c.section == null}
                <span
                  class="shared"
                  title="Made on another device or before libraries had their own categories"
                >
                  Also in {otherName}
                </span>
              {/if}
            </button>
          {/if}
          {#if confirmDelete === c.id}
            <Button
              size="sm"
              variant="danger"
              onclick={() => {
                confirmDelete = null;
                void run(() => mediaApi.deleteCategory(c.id), 'Could not delete');
              }}
            >
              Delete
            </Button>
            <Button size="sm" variant="ghost" onclick={() => (confirmDelete = null)}>Keep</Button>
          {:else}
            {#if c.section == null}
              <IconButton
                icon="lock"
                label="Keep in this library only"
                size="sm"
                onclick={() => void run(() => mediaApi.setCategorySection(c.id, section), 'Could not move')}
              />
            {/if}
            <IconButton
              icon="arrow-up"
              label="Move up"
              size="sm"
              disabled={i === 0}
              onclick={() => reorder(movedSmart(order, i, i - 1))}
            />
            <IconButton
              icon="arrow-down"
              label="Move down"
              size="sm"
              disabled={i === order.length - 1}
              onclick={() => reorder(movedSmart(order, i, i + 1))}
            />
            <IconButton icon="trash" label="Delete" size="sm" onclick={() => (confirmDelete = c.id)} />
          {/if}
        </li>
      {:else}
        <li class="empty t-2">No categories yet. Everything is under All.</li>
      {/each}
    </ul>
    <form
      class="new"
      onsubmit={(e) => {
        e.preventDefault();
        const n = newName.trim();
        if (!n) return;
        newName = '';
        void run(() => mediaApi.createCategory(n, section), 'Could not add the category');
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
    min-width: 0;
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
  .shared {
    font-size: 11px;
    font-weight: 600;
    color: var(--color-text-3);
    white-space: nowrap;
    overflow: hidden;
    text-overflow: ellipsis;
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
