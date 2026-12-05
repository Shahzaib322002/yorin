<script lang="ts">
  import Button from '$lib/ds/components/Button.svelte';
  import Group from '$lib/ds/components/Group.svelte';
  import Icon from '$lib/ds/components/Icon.svelte';
  import IconButton from '$lib/ds/components/IconButton.svelte';
  import ListRow from '$lib/ds/components/ListRow.svelte';
  import Toggle from '$lib/ds/components/Toggle.svelte';
  import CategoriesSheet from './CategoriesSheet.svelte';
  import SmartCategoryEditor from './SmartCategoryEditor.svelte';
  import {
    SMART_MARKER,
    movedSmart,
    newSmartCategory,
    savedSmart,
    smartName,
    smartSummary,
    type SmartCategory,
  } from './smart';
  import { library, libraryPrefs, setLibraryPrefs } from './stores.svelte';
  import { setShown } from '$lib/library/layout';
  import { hiddenCategories, setHiddenCategories } from '$lib/media/library-prefs.svelte';
  import { DEFAULT_CATEGORY } from './library';

  /**
   * Settings › Library › Categories, in one place (as iOS): your categories (the Edit categories sheet: add, rename,
   * reorder, delete), smart categories (Show in library, edit, add from presets, reorder, delete) and "Hide Default
   * when smart categories cover it".
   */
  $effect(() => library.init());
  const prefs = $derived(libraryPrefs());
  const smart = $derived(prefs.smartCategories);
  const stored = $derived(library.categories.filter((c) => c.id !== 0));
  const sourceNames = $derived(new Map(library.entries.map((e) => [e.sourceId, e.sourceName])));
  const hidden = $derived(hiddenCategories('manga'));
  const showable = $derived([DEFAULT_CATEGORY, ...stored]);

  let categoriesOpen = $state(false);
  let editorOpen = $state(false);
  let editing = $state<SmartCategory>(newSmartCategory());
  let editingNew = $state(true);
  let dragId = $state<string | null>(null);
  let confirmDelete = $state<string | null>(null);

  const setSmart = (list: SmartCategory[]) => setLibraryPrefs({ smartCategories: list });

  function edit(c: SmartCategory | null) {
    editingNew = c === null;
    editing = c ?? newSmartCategory();
    editorOpen = true;
  }

  function dropOn(target: string) {
    if (dragId === null || dragId === target) return;
    setSmart(
      movedSmart(
        smart,
        smart.findIndex((c) => c.id === dragId),
        smart.findIndex((c) => c.id === target),
      ),
    );
    dragId = null;
  }
</script>

<div id="categories"></div>
<Group
  header="Categories"
  footer="Your own categories: you put titles in them with right-click › Set categories. Titles in no category are in Default. Switch one off to leave it out of the library (its titles stay)."
>
  <ListRow
    title="Edit categories"
    subtitle={stored.length ? stored.map((c) => c.name).join(', ') : 'None yet'}
    icon="tag"
    color="orange"
    chevron
    onclick={() => (categoriesOpen = true)}
  />
  {#each showable as c (c.id)}
    <ListRow title={c.name} subtitle={c.id === 0 ? 'Titles in no category' : undefined}>
      {#snippet trailing()}<Toggle
          label="Show {c.name} in library"
          checked={!hidden.includes(String(c.id))}
          onchange={(v) => setHiddenCategories('manga', setShown(hidden, String(c.id), v))}
        />{/snippet}
    </ListRow>
  {/each}
</Group>

<Group
  header="Smart categories"
  footer="Smart categories fill themselves from rules and show after your categories in the library, marked with {SMART_MARKER}. Titles can't be moved into them by hand. Drag to reorder."
>
  {#each smart as c, i (c.id)}
    <div
      class="srow"
      class:dragging={dragId === c.id}
      role="listitem"
      draggable="true"
      ondragstart={(e) => {
        dragId = c.id;
        e.dataTransfer?.setData('text/plain', c.id);
      }}
      ondragend={() => (dragId = null)}
      ondragover={(e) => e.preventDefault()}
      ondrop={(e) => {
        e.preventDefault();
        dropOn(c.id);
      }}
    >
      <span class="grip"><Icon name="grip" size={15} /></span>
      <button type="button" class="main" onclick={() => edit(c)} title="Edit the smart category">
        <span class="name" class:off={c.hidden}>{smartName(c)}</span>
        <span class="sum">{smartSummary(c, sourceNames)}</span>
      </button>
      {#if confirmDelete === c.id}
        <Button
          size="sm"
          variant="danger"
          onclick={() => {
            confirmDelete = null;
            setSmart(smart.filter((x) => x.id !== c.id));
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
          onclick={() => setSmart(movedSmart(smart, i, i - 1))}
        />
        <IconButton
          icon="arrow-down"
          label="Move down"
          size="sm"
          disabled={i === smart.length - 1}
          onclick={() => setSmart(movedSmart(smart, i, i + 1))}
        />
        <IconButton icon="trash" label="Delete" size="sm" onclick={() => (confirmDelete = c.id)} />
      {/if}
      <span class="tg">
        <Toggle
          label="Show in library"
          checked={!c.hidden}
          onchange={(v) => setSmart(savedSmart(smart, { ...c, hidden: !v }))}
        />
      </span>
    </div>
  {/each}
  <ListRow
    title="New smart category"
    subtitle={smart.length
      ? undefined
      : 'Start from Binge-ready, Finished on tracker, Updated this week or Stalled'}
    icon="sparkles"
    color="purple"
    onclick={() => edit(null)}
  />
</Group>

<Group
  footer="Default hides while every title in it also shows in a smart category, and comes back as soon as one doesn't."
>
  <ListRow title="Hide Default when smart categories cover it" icon="eye-off" color="gray">
    {#snippet trailing()}<Toggle
        label="Hide Default when smart categories cover it"
        checked={prefs.hideCoveredDefault}
        onchange={(v) => setLibraryPrefs({ hideCoveredDefault: v })}
      />{/snippet}
  </ListRow>
</Group>

<CategoriesSheet bind:open={categoriesOpen} />
<SmartCategoryEditor
  bind:open={editorOpen}
  category={editing}
  isNew={editingNew}
  onsave={(c) => setSmart(savedSmart(smart, c))}
  ondelete={(id) => setSmart(smart.filter((x) => x.id !== id))}
/>

<style>
  .srow {
    display: flex;
    align-items: center;
    gap: 4px;
    min-height: 56px;
    padding: 6px 16px 6px 8px;
    position: relative;
  }
  .srow::after {
    content: '';
    position: absolute;
    left: 40px;
    right: 0;
    bottom: 0;
    height: 0.5px;
    background: var(--color-separator);
  }
  .srow.dragging {
    opacity: 0.4;
  }
  .grip {
    color: var(--color-text-3);
    display: grid;
    padding: 0 4px;
    cursor: grab;
  }
  .main {
    flex: 1;
    min-width: 0;
    display: flex;
    flex-direction: column;
    gap: 1px;
    padding: 4px 6px;
    border: none;
    border-radius: 7px;
    background: none;
    text-align: left;
    cursor: pointer;
  }
  .main:hover {
    background: var(--color-hover);
  }
  .name {
    font-size: 14px;
    font-weight: 500;
  }
  .name.off {
    color: var(--color-text-2);
  }
  .sum {
    font-size: 12px;
    color: var(--color-text-2);
    white-space: nowrap;
    overflow: hidden;
    text-overflow: ellipsis;
  }
  .tg {
    display: flex;
    margin-left: 8px;
  }
</style>
