<script lang="ts">
  import Button from '$lib/ds/components/Button.svelte';
  import Group from '$lib/ds/components/Group.svelte';
  import IconButton from '$lib/ds/components/IconButton.svelte';
  import ListRow from '$lib/ds/components/ListRow.svelte';
  import Toggle from '$lib/ds/components/Toggle.svelte';
  import { setShown } from '$lib/library/layout';
  import { SMART_MARKER, movedSmart, newSmartCategory, savedSmart, smartName } from '$lib/manga/smart';
  import { mediaApi } from './index';
  import MediaCategoriesSheet from './MediaCategoriesSheet.svelte';
  import VideoSmartEditor from './VideoSmartEditor.svelte';
  import {
    hiddenCategories,
    setHiddenCategories,
    setVideoPrefs,
    videoPrefs,
    videoSmartContext,
  } from './library-prefs.svelte';
  import {
    entryStatus,
    orderedStatuses,
    pickableCategories,
    sectionCategories,
    videoSmartSummary,
    type MediaSection,
    type MediaStatusName,
    type VideoRuleKind,
    type VideoSmartCategory,
  } from './library-view';
  import type { MediaCategory, MediaLibraryEntry } from './types';

  /**
   * Settings › Library › Categories for the Anime or Movies & TV library: its categories (edit, Show in library for
   * All and each one) and its smart categories (Show in library, edit, add from presets, reorder, delete).
   */
  let { section }: { section: MediaSection } = $props();
  const name = $derived(section === 'anime' ? 'Anime' : 'Movies & TV');

  let cats = $state<MediaCategory[]>([]);
  let entries = $state<MediaLibraryEntry[]>([]);
  async function load() {
    const [c, e] = await Promise.all([
      mediaApi.categories().catch(() => [] as MediaCategory[]),
      mediaApi.library(section).catch(() => [] as MediaLibraryEntry[]),
    ]);
    cats = c;
    entries = e;
  }
  $effect(() => {
    void section;
    void load();
  });

  const own = $derived(sectionCategories(cats, section));
  const hidden = $derived(hiddenCategories(section));
  const smart = $derived(videoPrefs(section).smartCategories);
  const setSmart = (list: VideoSmartCategory[]) => setVideoPrefs(section, { smartCategories: list });
  const counts = $derived(
    Object.fromEntries(own.map((c) => [c.id, entries.filter((e) => e.categoryIds.includes(c.id)).length])),
  );

  // Statuses: the chips above the grid, in this order, without the ones switched off.
  const statuses = $derived(orderedStatuses(videoPrefs(section).statusOrder));
  const hiddenStatuses = $derived(videoPrefs(section).hiddenStatuses);
  const statusCounts = $derived(
    Object.fromEntries(
      statuses.map((s) => [s, entries.filter((e) => entryStatus(e, cats) === s).length]),
    ) as Record<MediaStatusName, number>,
  );
  function moveStatus(i: number, to: number) {
    const next = [...statuses];
    const [s] = next.splice(i, 1);
    next.splice(to, 0, s!);
    setVideoPrefs(section, { statusOrder: next });
  }
  const showStatus = (s: MediaStatusName, v: boolean) =>
    setVideoPrefs(section, {
      hiddenStatuses: v ? hiddenStatuses.filter((x) => x !== s) : [...hiddenStatuses, s],
    });

  let sheetOpen = $state(false);
  let editorOpen = $state(false);
  let editing = $state<VideoSmartCategory>(newSmartCategory<VideoRuleKind>());
  let editingNew = $state(true);
  let confirmDelete = $state<string | null>(null);

  function edit(c: VideoSmartCategory | null) {
    editingNew = c === null;
    editing = c ?? newSmartCategory<VideoRuleKind>();
    editorOpen = true;
  }
  const show = (key: string, v: boolean) => setHiddenCategories(section, setShown(hidden, key, v));
</script>

<Group
  header="{name} statuses"
  footer="The status filters above the {name} grid, in this order. Every title has one: the one you pick (title page › the tag beside In library, or right-click › Move to…), else what you watched decides. Statuses sync with your phone. Switch one off to hide its filter (its titles stay under All)."
>
  {#each statuses as s, i (s)}
    <div class="srow">
      <span class="main static">
        <span class="sname" class:off={hiddenStatuses.includes(s)}>{s}</span>
        <span class="sum">
          {statusCounts[s] ? `${statusCounts[s]} ${statusCounts[s] === 1 ? 'title' : 'titles'}` : 'No titles'}
        </span>
      </span>
      <IconButton
        icon="arrow-up"
        label="Move up"
        size="sm"
        disabled={i === 0}
        onclick={() => moveStatus(i, i - 1)}
      />
      <IconButton
        icon="arrow-down"
        label="Move down"
        size="sm"
        disabled={i === statuses.length - 1}
        onclick={() => moveStatus(i, i + 1)}
      />
      <span class="tg">
        <Toggle
          label="Show {s} in library"
          checked={!hiddenStatuses.includes(s)}
          onchange={(v) => showStatus(s, v)}
        />
      </span>
    </div>
  {/each}
</Group>

<Group
  header="{name} categories"
  footer="Only the {name} library shows these. Switch a category off to leave it out of the library (its titles stay)."
>
  <ListRow
    title="Edit categories"
    subtitle={own.length ? own.map((c) => c.name).join(', ') : 'None yet'}
    icon="tag"
    color={section === 'anime' ? 'pink' : 'indigo'}
    chevron
    onclick={() => (sheetOpen = true)}
  />
  {#each [{ key: 'all', label: 'All', sub: 'Every title in the library' }, ...own.map( (c) => ({ key: String(c.id), label: c.name, sub: c.section == null ? 'Shared with the other library' : undefined }) )] as c (c.key)}
    <ListRow title={c.label} subtitle={c.sub}>
      {#snippet trailing()}<Toggle
          label="Show {c.label} in library"
          checked={!hidden.includes(c.key)}
          onchange={(v) => show(c.key, v)}
        />{/snippet}
    </ListRow>
  {/each}
</Group>

<Group
  header="{name} smart categories"
  footer="Smart categories fill themselves from rules (unwatched episodes, airing, finished on a tracker, added or watched recently, downloaded, in a category) and show after your categories, marked with {SMART_MARKER}."
>
  {#each smart as c, i (c.id)}
    <div class="srow">
      <button type="button" class="main" onclick={() => edit(c)} title="Edit the smart category">
        <span class="sname" class:off={c.hidden}>{smartName(c)}</span>
        <span class="sum">{videoSmartSummary(c)}</span>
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
      : 'Start from Ready to binge, Airing now, Finished on tracker or Stalled'}
    icon="sparkles"
    color="purple"
    onclick={() => edit(null)}
  />
</Group>

<MediaCategoriesSheet bind:open={sheetOpen} {section} {counts} onchange={() => void load()} />
<VideoSmartEditor
  bind:open={editorOpen}
  category={editing}
  isNew={editingNew}
  {entries}
  categoryNames={pickableCategories(cats, section).map((c) => c.name)}
  ctx={videoSmartContext(cats)}
  onsave={(c) => setSmart(savedSmart(smart, c))}
  ondelete={(id) => setSmart(smart.filter((x) => x.id !== id))}
/>

<style>
  .srow {
    display: flex;
    align-items: center;
    gap: 4px;
    min-height: 56px;
    padding: 6px 16px 6px 10px;
    border-bottom: 0.5px solid var(--color-separator);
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
  .main.static {
    cursor: default;
  }
  .main:not(.static):hover {
    background: var(--color-hover);
  }
  .sname {
    font-size: 14px;
    font-weight: 500;
  }
  .sname.off {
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
