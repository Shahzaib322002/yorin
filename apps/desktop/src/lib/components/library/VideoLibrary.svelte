<script lang="ts">
  import { goto } from '$app/navigation';
  import { page } from '$app/state';
  import { errorText } from '$lib/api';
  import Button from '$lib/ds/components/Button.svelte';
  import Chip from '$lib/ds/components/Chip.svelte';
  import EmptyState from '$lib/ds/components/EmptyState.svelte';
  import IconButton from '$lib/ds/components/IconButton.svelte';
  import ProgressBar from '$lib/ds/components/ProgressBar.svelte';
  import Segmented from '$lib/ds/components/Segmented.svelte';
  import Skeleton from '$lib/ds/components/Skeleton.svelte';
  import Tabs from '$lib/ds/components/Tabs.svelte';
  import type { MenuItem } from '$lib/ds/components/contextmenu.svelte';
  import { gridNav } from '$lib/ds/components/gridnav';
  import Page from '$lib/components/Page.svelte';
  import Shelf from '$lib/components/Shelf.svelte';
  import { keys } from '$lib/keys/scopes.svelte';
  import Cover from '$lib/manga/Cover.svelte';
  import MangaCard from '$lib/manga/MangaCard.svelte';
  import SelectionBar from '$lib/manga/SelectionBar.svelte';
  import { checkItem, openMenu } from '$lib/manga/menu';
  import AddServerSheet from '$lib/media/AddServerSheet.svelte';
  import ContinueStill from '$lib/media/ContinueStill.svelte';
  import ServerLibrary from '$lib/media/ServerLibrary.svelte';
  import ServerStrip from '$lib/media/ServerStrip.svelte';
  import {
    chipServer,
    effectiveSourceFilter,
    filterBySource,
    librarySources,
    serverLook,
    serverOf,
    sourceFilterOptions,
    type LibraryServer,
  } from '$lib/media/library-sources';
  import { serversApi, type MediaServer } from '$lib/media/servers';
  import { sharesApi, type MediaShare } from '$lib/media/shares';
  import { libraryTitle } from '$lib/tracking/titles';
  import MediaCategoryPicker from '$lib/media/MediaCategoryPicker.svelte';
  import { mediaHref, plural, pressHref, watchHref } from '$lib/media/format';
  import { mediaApi, type MediaMode } from '$lib/media';
  import type { ContinueItem, MediaCategory, MediaLibraryEntry } from '$lib/media/types';
  import { modeInfo } from '$lib/nav';
  import { settings } from '$lib/settings/settings.svelte';
  import { ui } from '$lib/stores/ui.svelte';

  /**
   * The Anime and Movies & TV libraries (media-show-page.md "Library categories"): Continue watching, category
   * tabs, a Shows / Movies segment for Movies & TV, grid or list, sort, and multi-select (⌘/Shift-click) with
   * Categories · Watched · Remove. With your own servers (Jellyfin, Emby, WebDAV): "Your servers" above the grid,
   * a source filter (All · Sources & add-ons · each server) and a badge on their titles' posters.
   */
  const mode = $derived(settings.value.mode as MediaMode);
  const info = $derived(modeInfo(settings.value.mode));

  let entries = $state<MediaLibraryEntry[]>([]);
  let cats = $state<MediaCategory[]>([]);
  let cont = $state<ContinueItem[]>([]);
  let loaded = $state(false);
  let error = $state<string | null>(null);
  let category = $state('all');
  // The sidebar's category links (`/library?category=<id>`) pick the tab, also while the library is open.
  const fromUrl = $derived(page.url.searchParams.get('category'));
  $effect(() => {
    if (fromUrl) category = fromUrl;
  });
  let view = $state<'grid' | 'list'>('grid');
  let kindFilter = $state<'all' | 'tv' | 'movie'>('all');
  let sort = $state<'title' | 'watched' | 'added' | 'new'>('watched');
  let reverse = $state(false);
  let selected = $state<number[]>([]);
  let pickerOpen = $state(false);

  // Your servers: nothing of this shows without any.
  let servers = $state<MediaServer[]>([]);
  let shares = $state<MediaShare[]>([]);
  let addServerOpen = $state(false);
  let addPrefill = $state<MediaServer | MediaShare | null>(null);
  const sources = $derived(librarySources(servers, shares));
  const sourceOptions = $derived(sourceFilterOptions(sources));
  const sourceFilter = $derived(effectiveSourceFilter(settings.value.librarySource[mode], sources));
  /** A server chip shows that server's own library for the section (`ServerLibrary`), not the saved titles. */
  const chip = $derived(chipServer(sourceFilter, sources));
  function setSourceFilter(value: string) {
    settings.set('librarySource', { ...settings.value.librarySource, [mode]: value });
  }
  async function loadServers() {
    const [a, b] = await Promise.all([
      serversApi.list().catch(() => [] as MediaServer[]),
      sharesApi.list().catch(() => [] as MediaShare[]),
    ]);
    servers = a;
    shares = b;
  }
  function addServer(s?: LibraryServer) {
    addPrefill = s ? ([...servers, ...shares].find((x) => x.sourceId === s.sourceId) ?? null) : null;
    addServerOpen = true;
  }
  const badgeOf = (e: MediaLibraryEntry) => {
    const s = serverOf(e, sources);
    return s
      ? { icon: serverLook[s.type].icon, label: `From ${s.name} (${serverLook[s.type].name})` }
      : undefined;
  };

  async function load(m: MediaMode) {
    try {
      const [e, c, cw] = await Promise.all([
        mediaApi.library(m),
        mediaApi.categories(),
        mediaApi.continueWatching(m, 12),
      ]);
      if (m !== mode) return;
      entries = e;
      cats = c;
      cont = cw;
      error = null;
    } catch (e) {
      error = errorText(e);
    } finally {
      loaded = true;
    }
  }

  $effect(() => {
    const m = mode;
    loaded = false;
    selected = [];
    void load(m);
    void loadServers();
    let off: (() => void) | undefined;
    let gone = false;
    void mediaApi.onLibraryChanged(() => void load(m)).then((u) => (gone ? u() : (off = u)));
    return () => {
      gone = true;
      off?.();
    };
  });

  /** The title as shown: the English one for anime when "English titles" is on. */
  const shownTitle = (e: MediaLibraryEntry) => libraryTitle(e.title, e.kind);
  const firstSelected = $derived(entries.find((e) => e.id === selected[0]));
  const inCategory = (e: MediaLibraryEntry, c: string) => c === 'all' || e.categoryIds.includes(Number(c));
  /** The titles the source filter keeps (the category tabs count these). */
  const bySource = $derived(filterBySource(entries, sourceFilter, sources));
  const shown = $derived.by(() => {
    const list = bySource.filter(
      (e) => inCategory(e, category) && (kindFilter === 'all' || e.kind === kindFilter),
    );
    const by: Record<typeof sort, (a: MediaLibraryEntry, b: MediaLibraryEntry) => number> = {
      title: (a, b) => shownTitle(a).localeCompare(shownTitle(b)),
      watched: (a, b) => b.lastSeenAt - a.lastSeenAt || shownTitle(a).localeCompare(shownTitle(b)),
      added: (a, b) => b.dateAdded - a.dateAdded,
      new: (a, b) => b.newEpisodes - a.newEpisodes || shownTitle(a).localeCompare(shownTitle(b)),
    };
    const out = [...list].sort(by[sort]);
    return reverse ? out.reverse() : out;
  });
  const selectedSet = $derived(new Set(selected));
  const cover = $derived(
    settings.value.density === 'compact' ? 116 : settings.value.density === 'cozy' ? 136 : 156,
  );

  function progressText(e: MediaLibraryEntry): string {
    if (e.kind === 'movie') return e.seenEpisodes ? 'Watched' : e.year ? String(e.year) : 'Movie';
    if (!e.totalEpisodes) return 'No episodes yet';
    return e.seenEpisodes
      ? `${e.seenEpisodes} / ${e.totalEpisodes} watched`
      : plural(e.totalEpisodes, 'episode');
  }

  function select(e: MouseEvent, id: number): boolean {
    if (e.shiftKey && selected.length) {
      const ids = shown.map((x) => x.id);
      const a = ids.indexOf(selected[selected.length - 1]!);
      const b = ids.indexOf(id);
      const range = ids.slice(Math.min(a, b), Math.max(a, b) + 1);
      selected = [...new Set([...selected, ...range])];
    } else {
      selected = selectedSet.has(id) ? selected.filter((x) => x !== id) : [...selected, id];
    }
    return true;
  }

  $effect(() => {
    if (!selected.length) return;
    return keys.push('library-select', [
      { combo: 'Escape', run: () => (selected = []) },
      { combo: 'Mod+A', run: () => (selected = shown.map((e) => e.id)) },
    ]);
  });

  async function setSeen(ids: number[], seen: boolean) {
    try {
      const lists = await Promise.all(ids.map((id) => mediaApi.episodes(id)));
      await mediaApi.setEpisodesSeen(
        lists.flat().map((e) => e.id),
        seen,
      );
      ui.toast({ title: seen ? 'Marked as watched' : 'Marked as unwatched', tone: 'success' });
    } catch (e) {
      ui.toast({ title: 'Could not update', detail: errorText(e), tone: 'danger' });
    }
  }

  async function remove(ids: number[]) {
    const before = entries.filter((e) => ids.includes(e.id));
    await mediaApi.removeFromLibrary(ids);
    selected = [];
    ui.toast({
      title:
        ids.length === 1
          ? `Removed ${before[0] ? shownTitle(before[0]) : ''}`
          : `Removed ${ids.length} titles`,
      action: {
        label: 'Undo',
        run: () => void Promise.all(before.map((e) => mediaApi.setFavorite(e.id, true, e.categoryIds))),
      },
    });
  }

  async function applyCategories(fn: (old: number[]) => number[]) {
    const ids = selected.length ? selected : [];
    await Promise.all(
      entries.filter((e) => ids.includes(e.id)).map((e) => mediaApi.setCategories([e.id], fn(e.categoryIds))),
    );
    selected = [];
  }

  function menuFor(e: MediaLibraryEntry): () => MenuItem[] {
    return () => [
      { label: 'Open', icon: 'forward', run: () => void goto(mediaHref(e.kind, e.id)) },
      {
        label: 'Categories…',
        icon: 'tag',
        run: () => {
          selected = [e.id];
          pickerOpen = true;
        },
      },
      { label: 'Mark as watched', icon: 'check-circle', run: () => void setSeen([e.id], true) },
      { label: 'Mark as unwatched', icon: 'circle-x', run: () => void setSeen([e.id], false) },
      { separator: true },
      { label: 'Remove from library', icon: 'trash', danger: true, run: () => void remove([e.id]) },
    ];
  }

  function sortMenu(e: MouseEvent) {
    const pick = (s: typeof sort) => () => (sort = s);
    openMenu(e, [
      checkItem('Title', sort === 'title', pick('title')),
      checkItem('Last watched', sort === 'watched', pick('watched')),
      checkItem('Date added', sort === 'added', pick('added')),
      checkItem('New episodes', sort === 'new', pick('new')),
      { separator: true },
      checkItem('Reverse order', reverse, () => (reverse = !reverse)),
    ]);
  }
</script>

<Page title="Library" eyebrow={info.label}>
  {#snippet actions()}
    {#if mode === 'movies'}
      <Segmented
        label="Kind"
        size="sm"
        bind:value={kindFilter}
        options={[
          { value: 'all', label: 'All' },
          { value: 'tv', label: 'Shows' },
          { value: 'movie', label: 'Movies' },
        ]}
      />
    {/if}
    <Segmented
      label="Display"
      size="sm"
      bind:value={view}
      options={[
        { value: 'grid', label: 'Grid', icon: 'grid' },
        { value: 'list', label: 'List', icon: 'list' },
      ]}
    />
    <IconButton icon="sort" label="Sort" onclick={sortMenu} />
    <IconButton
      icon="search"
      label={mode === 'anime' ? 'Search anime' : 'Search movies and TV shows'}
      onclick={() => goto(`/search?scope=${mode}`)}
    />
  {/snippet}

  {#if cont.length && !selected.length}
    <Shelf title="Continue watching">
      {#each cont as c (c.episodeId)}
        <ContinueStill
          item={c}
          width={300}
          menu={() => [
            { label: 'Resume', icon: 'play', run: () => void goto(pressHref(c.episodeId, c.mediaId)) },
            {
              label: 'Where to watch…',
              icon: 'layers',
              run: () => void goto(watchHref(c.episodeId, { press: 'ask', media: c.mediaId })),
            },
            { label: 'Open title', icon: 'forward', run: () => void goto(mediaHref(c.kind, c.mediaId)) },
          ]}
        />
      {/each}
    </Shelf>
  {/if}

  {#if sources.length && !selected.length}
    <ServerStrip list={sources} onadd={() => addServer()} onsignin={addServer} />
  {/if}

  {#if sourceOptions.length}
    <div class="sources" role="group" aria-label="Source">
      {#each sourceOptions as o (o.value)}
        <Chip
          selected={sourceFilter === o.value}
          icon={o.type ? serverLook[o.type].icon : undefined}
          onclick={() => setSourceFilter(o.value)}
        >
          {o.label}
        </Chip>
      {/each}
    </div>
  {/if}

  {#if !chip}
    <Tabs
      label="Categories"
      bind:value={category}
      tabs={[
        { value: 'all', label: 'All', count: bySource.length },
        ...cats.map((c) => ({
          value: String(c.id),
          label: c.name,
          count: bySource.filter((e) => inCategory(e, String(c.id))).length,
        })),
      ]}
    />
  {/if}

  {#if chip}
    <ServerLibrary
      server={chip}
      section={mode === 'anime' ? { mode: 'anime' } : { mode: 'movies', kind: kindFilter }}
      saved={entries.map((e) => e.id)}
      {cover}
      onsignin={addServer}
    />
  {:else if !loaded}
    <div class="grid" style:--cover="{cover}px">
      {#each [0, 1, 2, 3, 4, 5] as i (i)}<Skeleton ratio="2 / 3" radius="var(--radius-md)" />{/each}
    </div>
  {:else if error}
    <EmptyState icon="alert" title="Couldn't load the library" message={error} />
  {:else if shown.length === 0}
    <EmptyState
      icon="popcorn"
      title={entries.length ? 'Nothing here yet' : `Your ${info.label} library is empty`}
      message="Titles you add from Search or your sources land here."
    >
      {#snippet actions()}
        <Button variant="primary" icon="search" onclick={() => goto(`/search?scope=${mode}`)}>
          Find something to watch
        </Button>
      {/snippet}
    </EmptyState>
  {:else if view === 'grid'}
    <div class="grid" use:gridNav style:--cover="{cover}px">
      {#each shown as e (e.id)}
        <MangaCard
          id={e.id}
          title={shownTitle(e)}
          thumbnailUrl={e.thumbnailUrl}
          href={mediaHref(e.kind, e.id)}
          subtitle={progressText(e)}
          serverBadge={badgeOf(e)}
          unread={e.newEpisodes}
          selected={selectedSet.has(e.id)}
          selecting={selected.length > 0}
          menu={menuFor(e)}
          onselect={(ev) => select(ev, e.id)}
        />
      {/each}
    </div>
  {:else}
    <div class="list" use:gridNav>
      {#each shown as e (e.id)}
        <a
          class="row"
          class:sel={selectedSet.has(e.id)}
          href={mediaHref(e.kind, e.id)}
          data-grid-item
          onclick={(ev) => {
            if (selected.length || ev.metaKey || ev.ctrlKey || ev.shiftKey) {
              ev.preventDefault();
              select(ev, e.id);
            }
          }}
        >
          <span class="thumb">
            <Cover src={e.thumbnailUrl} seed={String(e.id)} title={shownTitle(e)} kind={e.kind} />
          </span>
          <span class="main">
            <span class="name">{shownTitle(e)}</span>
            <span class="by">{e.sourceName}{e.year ? ` · ${e.year}` : ''}</span>
          </span>
          <span class="prog">
            <span class="t-footnote t-2">{progressText(e)}</span>
            <ProgressBar value={e.totalEpisodes ? e.seenEpisodes / e.totalEpisodes : 0} height={3} />
          </span>
          <span class="new">{e.newEpisodes ? `${e.newEpisodes} new` : ''}</span>
        </a>
      {/each}
    </div>
  {/if}
</Page>

<SelectionBar count={selected.length} onclear={() => (selected = [])}>
  <IconButton icon="tag" label="Categories" onclick={() => (pickerOpen = true)} />
  <IconButton icon="check-circle" label="Mark as watched" onclick={() => void setSeen(selected, true)} />
  <IconButton icon="circle-x" label="Mark as unwatched" onclick={() => void setSeen(selected, false)} />
  <IconButton icon="trash" label="Remove from library" onclick={() => void remove(selected)} />
</SelectionBar>

<MediaCategoryPicker
  bind:open={pickerOpen}
  title={selected.length > 1
    ? `${selected.length} selected`
    : firstSelected
      ? shownTitle(firstSelected)
      : 'Categories'}
  current={entries.filter((e) => selectedSet.has(e.id)).map((e) => e.categoryIds)}
  onsave={(fn) => void applyCategories(fn)}
/>

<AddServerSheet bind:open={addServerOpen} prefill={addPrefill} onadded={() => void loadServers()} />

<style>
  .sources {
    display: flex;
    flex-wrap: wrap;
    gap: 8px;
  }
  .grid {
    display: grid;
    grid-template-columns: repeat(auto-fill, minmax(var(--cover), 1fr));
    gap: 28px 22px;
  }
  .list {
    display: flex;
    flex-direction: column;
    background: var(--color-card);
    border-radius: var(--radius-lg);
    overflow: hidden;
    box-shadow: 0 0 0 0.5px var(--color-hairline);
  }
  .row {
    display: grid;
    grid-template-columns: 40px 1fr 220px 64px;
    align-items: center;
    gap: 16px;
    padding: 10px 16px;
    border-bottom: 0.5px solid var(--color-separator);
    transition: background var(--dur-fast);
  }
  .row:last-child {
    border-bottom: none;
  }
  .row:hover {
    background: var(--color-hover);
  }
  .row.sel {
    background: color-mix(in srgb, var(--mode-accent) 14%, transparent);
  }
  .thumb {
    width: 40px;
    --art-radius: 6px;
  }
  .main {
    display: flex;
    flex-direction: column;
    min-width: 0;
  }
  .name {
    font-weight: 600;
    white-space: nowrap;
    overflow: hidden;
    text-overflow: ellipsis;
  }
  .by {
    font-size: 12.5px;
    color: var(--color-text-2);
  }
  .prog {
    display: flex;
    flex-direction: column;
    gap: 6px;
  }
  .new {
    font-size: 12px;
    font-weight: 700;
    color: var(--mode-accent);
    text-align: right;
  }
</style>
