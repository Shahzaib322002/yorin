<script lang="ts">
  import { untrack } from 'svelte';
  import { goto } from '$app/navigation';
  import { api, errorText } from '$lib/api';
  import type { HistoryEntry } from '$lib/api/types';
  import Button from '$lib/ds/components/Button.svelte';
  import EmptyState from '$lib/ds/components/EmptyState.svelte';
  import IconButton from '$lib/ds/components/IconButton.svelte';
  import SearchField from '$lib/ds/components/SearchField.svelte';
  import Skeleton from '$lib/ds/components/Skeleton.svelte';
  import { contextMenu } from '$lib/ds/components/contextmenu.svelte';
  import { gridNav } from '$lib/ds/components/gridnav';
  import Page from '$lib/components/Page.svelte';
  import { keys } from '$lib/keys/scopes.svelte';
  import ConfirmSheet from '$lib/manga/ConfirmSheet.svelte';
  import Cover from '$lib/manga/Cover.svelte';
  import { groupByDay } from '$lib/manga/days';
  import { chapterNumber, clock } from '$lib/manga/format';
  import { mangaHref, readerHref } from '$lib/manga/stores.svelte';
  import { ui } from '$lib/stores/ui.svelte';
  import { libraryTitle } from '$lib/tracking/titles';

  /** Reading history, newest first, grouped by day: resume, remove one, clear all, search (Home › History). */
  const PAGE = 60;
  let rows = $state<HistoryEntry[] | null>(null);
  let query = $state('');
  let more = $state(false);
  let loadingMore = $state(false);
  let confirmClear = $state(false);
  let error = $state<string | null>(null);
  let searchEl = $state<HTMLInputElement>();

  async function load(q: string) {
    try {
      const res = await api.history(PAGE, 0, q);
      if (q !== query.trim()) return;
      rows = res;
      more = res.length === PAGE;
      error = null;
    } catch (e) {
      error = errorText(e);
    }
  }

  $effect(() => {
    const q = query.trim();
    const t = setTimeout(() => void load(q), untrack(() => rows) ? 160 : 0);
    return () => clearTimeout(t);
  });

  $effect(() => {
    let off: (() => void) | undefined;
    let gone = false;
    void api.onLibraryChanged(() => void load(query.trim())).then((u) => (gone ? u() : (off = u)));
    return () => {
      gone = true;
      off?.();
    };
  });

  $effect(() =>
    keys.push('history', [
      { combo: 'Mod+F', run: () => searchEl?.focus(), inInputs: true, label: 'Search history' },
    ]),
  );

  async function loadMore() {
    if (!rows || loadingMore) return;
    loadingMore = true;
    try {
      const res = await api.history(PAGE, rows.length, query.trim());
      rows = [...rows, ...res];
      more = res.length === PAGE;
    } finally {
      loadingMore = false;
    }
  }

  async function remove(h: HistoryEntry) {
    rows = rows?.filter((r) => r.chapterId !== h.chapterId) ?? null;
    try {
      await api.removeHistory(h.chapterId);
    } catch (e) {
      ui.toast({ title: 'Could not remove', detail: errorText(e), tone: 'danger' });
      void load(query.trim());
    }
  }

  async function clearAll() {
    try {
      await api.clearHistory();
      rows = [];
      ui.toast({ title: 'History cleared', tone: 'success' });
    } catch (e) {
      ui.toast({ title: 'Could not clear history', detail: errorText(e), tone: 'danger' });
    }
  }

  const groups = $derived(groupByDay(rows ?? [], (h) => h.lastRead));
  const resume = (h: HistoryEntry) => goto(readerHref(h.mangaId, h.chapterId));
</script>

<Page title="History" eyebrow="Manga">
  {#snippet actions()}
    <div class="search">
      <SearchField bind:value={query} bind:el={searchEl} placeholder="Search history" />
    </div>
    <IconButton
      icon="trash"
      label="Clear history"
      disabled={!rows?.length}
      onclick={() => (confirmClear = true)}
    />
  {/snippet}

  {#if error}
    <EmptyState icon="alert" title="History didn't load" message={error}>
      {#snippet actions()}<Button variant="primary" onclick={() => load(query.trim())}>
          Try again
        </Button>{/snippet}
    </EmptyState>
  {:else if !rows}
    <div class="groups">
      {#each [0, 1, 2, 3, 4] as i (i)}<Skeleton height="56px" radius="14px" />{/each}
    </div>
  {:else if !rows.length}
    <EmptyState
      icon="history"
      title={query.trim() ? `Nothing in history matches “${query.trim()}”` : 'Nothing read yet'}
      message={query.trim()
        ? 'History search looks at titles.'
        : 'Chapters you open show up here, newest first, so you can pick up where you left off.'}
    >
      {#snippet actions()}
        {#if !query.trim()}<Button variant="primary" icon="library" onclick={() => goto('/library')}>
            Open your library
          </Button>{/if}
      {/snippet}
    </EmptyState>
  {:else}
    <div class="groups" use:gridNav>
      {#each groups as g (g.key)}
        <section>
          <h2 class="t-overline">{g.label}</h2>
          <div class="list">
            {#each g.items as h (h.chapterId)}
              <div
                class="row"
                use:contextMenu={[
                  { label: 'Resume', icon: 'manga', run: () => void resume(h) },
                  { label: 'Open title', icon: 'forward', run: () => void goto(mangaHref(h.mangaId)) },
                  { separator: true },
                  { label: 'Remove from history', icon: 'trash', danger: true, run: () => void remove(h) },
                ]}
              >
                <a class="hit" href={mangaHref(h.mangaId)} data-grid-item>
                  <span class="thumb">
                    <Cover
                      src={h.thumbnailUrl}
                      seed={String(h.mangaId)}
                      title={libraryTitle(h.mangaTitle, 'manga')}
                    />
                  </span>
                  <span class="main">
                    <span class="name">{libraryTitle(h.mangaTitle, 'manga')}</span>
                    <span class="label">
                      {h.chapterName}{#if h.lastPageRead > 0}<span class="dot">·</span>Page {h.lastPageRead +
                          1}{/if}
                    </span>
                  </span>
                </a>
                <span class="when tabular">{clock(h.lastRead)}</span>
                <span class="acts">
                  <IconButton icon="trash" label="Remove from history" size="sm" onclick={() => remove(h)} />
                </span>
                <Button size="sm" variant="secondary" icon="manga" onclick={() => resume(h)}>
                  {h.chapterNumber >= 0 ? `Ch. ${chapterNumber(h.chapterNumber)}` : 'Resume'}
                </Button>
              </div>
            {/each}
          </div>
        </section>
      {/each}
      {#if more}
        <div class="more">
          <Button variant="ghost" loading={loadingMore} onclick={loadMore}>Show older</Button>
        </div>
      {/if}
    </div>
  {/if}
</Page>

<ConfirmSheet
  bind:open={confirmClear}
  title="Clear all history?"
  message="Your read chapters and progress stay. Only the list of when you read them is removed."
  confirm="Clear history"
  onconfirm={clearAll}
/>

<style>
  .search {
    width: 260px;
  }
  .groups {
    display: flex;
    flex-direction: column;
    gap: 28px;
    max-width: 920px;
  }
  section {
    display: flex;
    flex-direction: column;
    gap: 8px;
  }
  h2 {
    padding-left: 4px;
  }
  .list {
    display: flex;
    flex-direction: column;
    gap: 2px;
  }
  .row {
    display: flex;
    align-items: center;
    gap: 14px;
    padding: 8px 12px 8px 8px;
    border-radius: 14px;
    transition: background var(--dur-fast);
  }
  .row:hover {
    background: var(--color-hover);
  }
  .hit {
    flex: 1;
    min-width: 0;
    display: flex;
    align-items: center;
    gap: 14px;
    border-radius: 10px;
    outline-offset: 2px;
  }
  .thumb {
    width: 42px;
    flex: none;
    --art-radius: 7px;
  }
  .main {
    flex: 1;
    min-width: 0;
    display: flex;
    flex-direction: column;
  }
  .name {
    font-weight: 600;
    white-space: nowrap;
    overflow: hidden;
    text-overflow: ellipsis;
  }
  .label {
    font-size: 13px;
    color: var(--color-text-2);
  }
  .dot {
    margin: 0 5px;
    opacity: 0.6;
  }
  .when {
    font-size: 12.5px;
    color: var(--color-text-3);
  }
  .acts {
    opacity: 0;
    transition: opacity var(--dur-fast);
  }
  .row:hover .acts,
  .row:focus-within .acts {
    opacity: 1;
  }
  .more {
    display: flex;
    justify-content: center;
  }
</style>
