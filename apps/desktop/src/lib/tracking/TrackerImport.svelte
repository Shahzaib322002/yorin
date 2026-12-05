<script lang="ts">
  import { goto } from '$app/navigation';
  import { errorText } from '$lib/api';
  import Button from '$lib/ds/components/Button.svelte';
  import ProgressBar from '$lib/ds/components/ProgressBar.svelte';
  import Sheet from '$lib/ds/components/Sheet.svelte';
  import Toggle from '$lib/ds/components/Toggle.svelte';
  import { sources } from '$lib/manga/stores.svelte';
  import { trackingApi } from './index';
  import {
    byOutcome,
    defaultLists,
    OUTCOMES,
    previewGroups,
    searchHref,
    selectedItems,
    type PreviewGroup,
  } from './import';
  import type { ImportItem, ImportOutcome, ImportProgress, ImportResult } from './types';

  /**
   * "Import from trackers": reads every logged-in tracker's lists, shows the counts per kind and status with a
   * switch per status list, then imports (progress from `tracker-import-progress`) and lists Added / Linked / Not
   * found, each not-found title with a Search button.
   */
  let { open = $bindable(false) }: { open?: boolean } = $props();

  let phase = $state<'loading' | 'preview' | 'running' | 'done' | 'error'>('loading');
  let error = $state('');
  let items = $state<ImportItem[]>([]);
  let failed = $state<string[]>([]);
  let groups = $state<PreviewGroup[]>([]);
  let on = $state(new Set<string>());
  let progress = $state<ImportProgress | null>(null);
  let results = $state<ImportResult[]>([]);
  let tab = $state<ImportOutcome>('added');

  const chosen = $derived(selectedItems(items, on));

  $effect(() => {
    if (open) void load();
  });

  async function load() {
    phase = 'loading';
    results = [];
    progress = null;
    try {
      const p = await trackingApi.importPreview();
      items = p.items;
      failed = p.failed;
      groups = previewGroups(p.items);
      on = defaultLists(groups);
      phase = 'preview';
    } catch (e) {
      error = errorText(e);
      phase = 'error';
    }
  }

  function toggle(key: string, v: boolean) {
    on = v ? new Set([...on, key]) : new Set([...on].filter((k) => k !== key));
  }

  async function run() {
    phase = 'running';
    progress = { done: 0, total: chosen.length, title: '' };
    const off = trackingApi.onImportProgress((p) => (progress = p));
    try {
      const list = sources.loaded ? sources.list : await sources.load();
      const ids = list.filter((s) => !s.isLocal).map((s) => s.id);
      results = await trackingApi.importRun($state.snapshot(chosen) as ImportItem[], ids);
      tab = byOutcome(results, 'added').length
        ? 'added'
        : byOutcome(results, 'linked').length
          ? 'linked'
          : 'notFound';
      phase = 'done';
    } catch (e) {
      error = errorText(e);
      phase = 'error';
    } finally {
      void off.then((f) => f());
    }
  }

  function search(r: ImportResult) {
    open = false;
    void goto(searchHref(r));
  }
</script>

<Sheet bind:open label="Import from trackers" width={520} dismissible={phase !== 'running'}>
  <div class="imp">
    <h2>Import from trackers</h2>
    {#if phase === 'loading'}
      <p class="muted">Reading your lists…</p>
    {:else if phase === 'error'}
      <p class="muted">{error}</p>
      <div class="actions"><Button variant="secondary" onclick={() => void load()}>Try again</Button></div>
    {:else if phase === 'preview'}
      <p class="muted">
        Titles not in your library are added into their status, with your progress marked; manga come from the
        first of your sources that has them. Titles already in your library are only linked.
      </p>
      {#if failed.length}<p class="warn">Couldn’t read: {failed.join(' · ')}</p>{/if}
      {#if !groups.length}
        <p class="muted">Your lists are empty.</p>
      {/if}
      {#each groups as g (g.group)}
        <section>
          <h3>{g.label} <span class="count">{g.total}</span></h3>
          {#each g.lists as l (l.key)}
            <div class="row">
              <span>{l.bucket}</span>
              <span class="count">{l.count}</span>
              <Toggle
                label="Import {g.label} {l.bucket}"
                checked={on.has(l.key)}
                onchange={(v) => toggle(l.key, v)}
              />
            </div>
          {/each}
        </section>
      {/each}
      <div class="actions">
        <Button variant="ghost" onclick={() => (open = false)}>Cancel</Button>
        <Button variant="mode" disabled={!chosen.length} onclick={() => void run()}>
          Import {chosen.length}
          {chosen.length === 1 ? 'title' : 'titles'}
        </Button>
      </div>
    {:else if phase === 'running' && progress}
      <p class="muted">Importing {progress.done} of {progress.total}…</p>
      <ProgressBar
        value={progress.total ? progress.done / progress.total : 0}
        label="Import progress"
        height={6}
      />
      <p class="muted small">{progress.title}</p>
    {:else if phase === 'done'}
      <div class="tabs" role="tablist">
        {#each OUTCOMES as o (o.outcome)}
          <button
            role="tab"
            class:sel={tab === o.outcome}
            aria-selected={tab === o.outcome}
            onclick={() => (tab = o.outcome)}
          >
            {o.label} <span class="count">{byOutcome(results, o.outcome).length}</span>
          </button>
        {/each}
      </div>
      <ul class="list">
        {#each byOutcome(results, tab) as r (r.key)}
          <li>
            <span class="t">{r.title}</span>
            {#if r.outcome === 'notFound'}
              <Button size="sm" variant="secondary" icon="search" onclick={() => search(r)}>Search</Button>
            {/if}
          </li>
        {:else}
          <li class="muted">None</li>
        {/each}
      </ul>
      <div class="actions"><Button variant="mode" onclick={() => (open = false)}>Done</Button></div>
    {/if}
  </div>
</Sheet>

<style>
  .imp {
    display: flex;
    flex-direction: column;
    gap: 12px;
  }
  h2 {
    margin: 0;
    font-size: 18px;
  }
  h3 {
    margin: 4px 0 6px;
    font-size: 13px;
    font-weight: 600;
    color: var(--color-text-2);
  }
  .muted {
    margin: 0;
    color: var(--color-text-2);
    font-size: 13px;
  }
  .small {
    font-size: 12px;
    min-height: 16px;
  }
  .warn {
    margin: 0;
    color: var(--color-danger);
    font-size: 13px;
  }
  .row {
    display: flex;
    align-items: center;
    gap: 10px;
    padding: 6px 0;
    font-size: 14px;
  }
  .row > span:first-child {
    flex: 1;
  }
  .count {
    color: var(--color-text-2);
    font-variant-numeric: tabular-nums;
    font-size: 13px;
    font-weight: 400;
  }
  .actions {
    display: flex;
    justify-content: flex-end;
    gap: 8px;
    margin-top: 4px;
  }
  .tabs {
    display: flex;
    gap: 4px;
  }
  .tabs button {
    border: none;
    background: var(--color-fill);
    color: var(--color-text);
    border-radius: var(--radius-sm);
    padding: 6px 12px;
    font: inherit;
    font-size: 13px;
    cursor: pointer;
  }
  .tabs button.sel {
    background: var(--mode-accent, var(--color-primary));
    color: white;
  }
  .tabs button.sel .count {
    color: inherit;
  }
  .list {
    list-style: none;
    margin: 0;
    padding: 0;
    max-height: 340px;
    overflow: auto;
  }
  .list li {
    display: flex;
    align-items: center;
    gap: 8px;
    padding: 6px 0;
    font-size: 14px;
    border-bottom: 1px solid var(--color-separator);
  }
  .t {
    flex: 1;
    min-width: 0;
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
  }
</style>
