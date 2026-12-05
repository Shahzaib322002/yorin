<script lang="ts">
  import { goto } from '$app/navigation';
  import { untrack } from 'svelte';
  import { page } from '$app/state';
  import { errorText } from '$lib/api';
  import Button from '$lib/ds/components/Button.svelte';
  import Chip from '$lib/ds/components/Chip.svelte';
  import EmptyState from '$lib/ds/components/EmptyState.svelte';
  import IconButton from '$lib/ds/components/IconButton.svelte';
  import ProgressBar from '$lib/ds/components/ProgressBar.svelte';
  import Segmented from '$lib/ds/components/Segmented.svelte';
  import Skeleton from '$lib/ds/components/Skeleton.svelte';
  import { menuState, type MenuItem } from '$lib/ds/components/contextmenu.svelte';
  import { gridNav } from '$lib/ds/components/gridnav';
  import Page from '$lib/components/Page.svelte';
  import Shelf from '$lib/components/Shelf.svelte';
  import { keys } from '$lib/keys/scopes.svelte';
  import CategoryView from '$lib/library/CategoryView.svelte';
  import { smartKey, toggled, validKey, viewFor, visibleCategories, withView } from '$lib/library/layout';
  import { smartName } from '$lib/manga/smart';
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
  import MediaCategoriesSheet from '$lib/media/MediaCategoriesSheet.svelte';
  import MediaQuickCategories from '$lib/media/MediaQuickCategories.svelte';
  import { saveCategoryChange } from '$lib/media/status';
  import VideoLibraryOptions from '$lib/media/VideoLibraryOptions.svelte';
  import {
    hiddenCategories,
    setVideoPrefs,
    videoPrefs,
    videoSmartContext,
  } from '$lib/media/library-prefs.svelte';
  import {
    entryStatus,
    matchesVideoSmart,
    orderedStatuses,
    sectionCategories,
    sortVideo,
    videoSorts,
    type CategoryChange,
    type StatusFilter,
    type VideoLibraryPrefs,
    type VideoView,
  } from '$lib/media/library-view';
  import { downloads } from '$lib/downloads/store.svelte';
  import { mediaHref, plural, pressHref, watchHref } from '$lib/media/format';
  import { mediaApi, type MediaMode } from '$lib/media';
  import type { ContinueItem, MediaCategory, MediaLibraryEntry } from '$lib/media/types';
  import { modeInfo } from '$lib/nav';
  import { settings } from '$lib/settings/settings.svelte';
  import { ui } from '$lib/stores/ui.svelte';

  /**
   * The Anime and Movies & TV libraries (media-show-page.md "Library categories"): Continue watching (scrolls away),
   * status chips, this library's own categories and smart categories (✨) in the chosen category layout (tabs,
   * sections or title only; `$lib/library/CategoryView.svelte`), a Shows / Movies segment for Movies & TV, the
   * display menu (layout, poster size, badges, per-category sort), and multi-select (⌘/Shift-click) with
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
  const vp = $derived(videoPrefs(mode));
  const setVp = (patch: Partial<VideoLibraryPrefs>) => setVideoPrefs(mode, patch);
  const layout = $derived(settings.value.categoryLayout);
  let category = $state(videoPrefs(settings.value.mode as MediaMode).category);
  // The sidebar's category links (`/library?category=<id>`) pick the tab, also while the library is open.
  const fromUrl = $derived(page.url.searchParams.get('category'));
  $effect(() => {
    if (fromUrl) category = fromUrl;
  });
  let kindFilter = $state<'all' | 'tv' | 'movie'>('all');
  let selected = $state<number[]>([]);
  let pickerOpen = $state(false);
  let optionsOpen = $state(false);
  let categoriesOpen = $state(false);
  /** The quick status and categories popover: where it opens and for which titles. */
  let quick = $state<{ x: number; y: number; up: boolean; ids: number[] } | null>(null);
  let quickOpen = $state(false);
  function openQuick(x: number, y: number, ids: number[], up = false) {
    quick = { x, y, up, ids };
    quickOpen = true;
  }
  const view = $derived(vp.view);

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
    if (!vp.badges.server) return undefined;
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
    // Each library remembers its own category (a link's ?category= wins).
    category = untrack(() => fromUrl ?? videoPrefs(m).category);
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
  /** The titles the source filter and the Shows / Movies segment keep (the categories count these). */
  const bySource = $derived(
    filterBySource(entries, sourceFilter, sources).filter(
      (e) => kindFilter === 'all' || e.kind === kindFilter,
    ),
  );
  const ctx = $derived(videoSmartContext(cats));
  const ownCats = $derived(sectionCategories(cats, mode));
  /** Every category this library has, in order: All, its own and shared ones, then the smart ones. */
  const allTabs = $derived([
    { key: 'all', label: 'All', match: (_e: MediaLibraryEntry) => true },
    ...ownCats.map((c) => ({
      key: String(c.id),
      label: c.name,
      match: (e: MediaLibraryEntry) => e.categoryIds.includes(c.id),
    })),
    ...vp.smartCategories
      .filter((c) => !c.hidden)
      .map((c) => ({
        key: smartKey(c.id),
        label: smartName(c),
        match: (e: MediaLibraryEntry) => matchesVideoSmart(e, c, ctx),
      })),
  ]);
  const tabs = $derived(
    visibleCategories(allTabs, hiddenCategories(mode)).map((t) => ({
      ...t,
      count: bySource.filter(t.match).length,
    })),
  );
  // Keep the category valid as categories change; remember it.
  $effect(() => {
    if (!loaded || !tabs.length) return;
    const k = validKey(
      tabs.map((t) => t.key),
      category,
    );
    if (k !== category) category = k;
    else if (vp.category !== k) setVp({ category: k });
  });
  // Sections show every category at once: their sort and status are the library's own.
  const perCategory = $derived(vp.perCategory && layout !== 'sections');
  const baseView = $derived<VideoView>({ sort: vp.sort, reverse: vp.reverse, status: vp.status });
  const current = $derived(viewFor(baseView, perCategory, vp.views, category));
  function setView(patch: Partial<VideoView>) {
    const r = withView(baseView, perCategory, vp.views, category, patch);
    setVp({ ...r.base, views: r.views });
  }
  /** The titles of one category, after the status filter and sorted. */
  function itemsOf(key: string): MediaLibraryEntry[] {
    const t = tabs.find((x) => x.key === key) ?? tabs[0];
    if (!t) return [];
    const v = viewFor(baseView, perCategory, vp.views, key);
    return sortVideo(
      bySource.filter((e) => t.match(e) && (v.status === 'all' || entryStatus(e, cats) === v.status)),
      v.sort,
      v.reverse,
      shownTitle,
    );
  }
  const shown = $derived(itemsOf(category));
  /** Status chip counts, in the current category. */
  const statusCounts = $derived.by(() => {
    const t = tabs.find((x) => x.key === category) ?? tabs[0];
    // eslint-disable-next-line svelte/prefer-svelte-reactivity -- built fresh on each run, never mutated after.
    const m = new Map<string, number>();
    for (const e of bySource) {
      if (t && !t.match(e)) continue;
      const s = entryStatus(e, cats);
      m.set(s, (m.get(s) ?? 0) + 1);
    }
    return m;
  });
  const selectedSet = $derived(new Set(selected));
  const cover = $derived(vp.coverSize);
  const compact = $derived(vp.display === 'compact');
  const downloadedIds = $derived(ctx.downloadedIds);
  const counts = $derived(
    Object.fromEntries(
      ownCats.map((c) => [c.id, entries.filter((e) => e.categoryIds.includes(c.id)).length]),
    ),
  );

  function progressText(e: MediaLibraryEntry): string {
    if (e.kind === 'movie') return e.seenEpisodes ? 'Watched' : e.year ? String(e.year) : 'Movie';
    if (!e.totalEpisodes) return 'No episodes yet';
    return e.seenEpisodes
      ? `${e.seenEpisodes} / ${e.totalEpisodes} watched`
      : plural(e.totalEpisodes, 'episode');
  }

  function select(e: MouseEvent, id: number, list: MediaLibraryEntry[] = shown): boolean {
    if (e.shiftKey && selected.length) {
      const ids = list.map((x) => x.id);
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
  // Downloads feed the downloaded badge and the "Has downloaded episodes" rule.
  $effect(() => {
    if (vp.badges.downloaded || vp.smartCategories.length) downloads.start();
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

  async function applyCategories(change: CategoryChange) {
    const ids = selected.length ? selected : [];
    try {
      await saveCategoryChange(
        entries.filter((e) => ids.includes(e.id)),
        change,
      );
      selected = [];
    } catch (e) {
      ui.toast({ title: 'Could not change the categories', detail: errorText(e), tone: 'danger' });
    }
  }

  function menuFor(e: MediaLibraryEntry): () => MenuItem[] {
    // On a selected title the menu acts on the whole selection.
    const ids = () => (selectedSet.has(e.id) ? [...selected] : [e.id]);
    return () => [
      { label: 'Open', icon: 'forward', run: () => void goto(mediaHref(e.kind, e.id)) },
      {
        label: selectedSet.has(e.id) && selected.length > 1 ? `Move to… (${selected.length})` : 'Move to…',
        icon: 'folder',
        run: () => openQuick(menuState.x, menuState.y, ids()),
      },
      {
        label:
          selectedSet.has(e.id) && selected.length > 1
            ? `Edit categories (${selected.length})…`
            : 'Edit categories…',
        icon: 'tag',
        run: () => {
          selected = ids();
          pickerOpen = true;
        },
      },
      { label: 'Mark as watched', icon: 'check-circle', run: () => void setSeen(ids(), true) },
      { label: 'Mark as unwatched', icon: 'circle-x', run: () => void setSeen(ids(), false) },
      { separator: true },
      {
        label: selectedSet.has(e.id) ? 'Deselect' : 'Select',
        icon: 'square-check',
        run: () =>
          (selected = selectedSet.has(e.id) ? selected.filter((x) => x !== e.id) : [...selected, e.id]),
      },
      { label: 'Remove from library', icon: 'trash', danger: true, run: () => void remove(ids()) },
    ];
  }

  function sortMenu(e: MouseEvent) {
    openMenu(e, [
      ...videoSorts.map((o) =>
        checkItem(o.label, current.sort === o.value, () => setView({ sort: o.value })),
      ),
      { separator: true },
      checkItem('Reverse order', current.reverse, () => setView({ reverse: !current.reverse })),
    ]);
  }
  /** All, then the statuses in the library's order without the ones switched off in Settings. */
  const statusChips = $derived<{ value: StatusFilter; label: string }[]>([
    { value: 'all', label: 'All' },
    ...orderedStatuses(vp.statusOrder)
      .filter((s) => !vp.hiddenStatuses.includes(s))
      .map((s) => ({ value: s as StatusFilter, label: s })),
  ]);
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
    <IconButton icon="sort" label="Sort" onclick={sortMenu} />
    <IconButton icon="sliders" label="Display" onclick={() => (optionsOpen = true)} />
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

  {#if sourceOptions.length || !chip}
    <div class="chips">
      {#if !chip}
        <div class="sources" role="group" aria-label="Status">
          {#each statusChips as o (o.value)}
            {@const n = o.value === 'all' ? null : (statusCounts.get(o.value) ?? 0)}
            {#if o.value === 'all' || n || current.status === o.value}
              <Chip selected={current.status === o.value} onclick={() => setView({ status: o.value })}>
                {o.label}{n !== null ? ` · ${n}` : ''}
              </Chip>
            {/if}
          {/each}
        </div>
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
    </div>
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
  {:else if entries.length === 0}
    <EmptyState
      icon="popcorn"
      title={`Your ${info.label} library is empty`}
      message="Titles you add from Search or your sources land here."
    >
      {#snippet actions()}
        <Button variant="primary" icon="search" onclick={() => goto(`/search?scope=${mode}`)}>
          Find something to watch
        </Button>
      {/snippet}
    </EmptyState>
  {:else}
    <CategoryView
      categories={tabs}
      bind:current={category}
      {layout}
      collapsed={vp.collapsed}
      oncollapse={(k) => setVp({ collapsed: toggled(vp.collapsed, k) })}
    >
      {#snippet trailing()}
        {#if layout === 'title'}
          <IconButton icon="sort" label="Sort" size="sm" onclick={sortMenu} />
        {/if}
        <IconButton icon="pencil" label="Edit categories" size="sm" onclick={() => (categoriesOpen = true)} />
      {/snippet}
      {#snippet body(key)}
        {@render titles(key === category ? shown : itemsOf(key))}
      {/snippet}
    </CategoryView>
  {/if}
</Page>

{#snippet titles(list: MediaLibraryEntry[])}
  {#if list.length === 0}
    <EmptyState
      icon="popcorn"
      title="Nothing here yet"
      message={current.status !== 'all'
        ? `No titles are ${current.status.toLowerCase()} in this category.`
        : 'Put titles here with right-click › Edit categories, or select a few and use Categories.'}
    />
  {:else if view === 'grid'}
    <div class="grid" class:compact use:gridNav style:--cover="{cover}px">
      {#each list as e (e.id)}
        <MangaCard
          id={e.id}
          title={shownTitle(e)}
          thumbnailUrl={e.thumbnailUrl}
          href={mediaHref(e.kind, e.id)}
          subtitle={progressText(e)}
          serverBadge={badgeOf(e)}
          unread={vp.badges.unwatched ? Math.max(0, e.totalEpisodes - e.seenEpisodes) : 0}
          downloaded={vp.badges.downloaded && downloadedIds.has(e.id)}
          language={vp.badges.language && e.language ? e.language : undefined}
          {compact}
          selected={selectedSet.has(e.id)}
          selecting={selected.length > 0}
          menu={menuFor(e)}
          onselect={(ev) => select(ev, e.id, list)}
        />
      {/each}
    </div>
  {:else}
    <div class="list" use:gridNav>
      {#each list as e (e.id)}
        <a
          class="row"
          class:sel={selectedSet.has(e.id)}
          href={mediaHref(e.kind, e.id)}
          data-grid-item
          onclick={(ev) => {
            if (selected.length || ev.metaKey || ev.ctrlKey || ev.shiftKey) {
              ev.preventDefault();
              select(ev, e.id, list);
            }
          }}
        >
          <span class="thumb">
            <Cover src={e.thumbnailUrl} seed={String(e.id)} title={shownTitle(e)} kind={e.kind} />
          </span>
          <span class="main">
            <span class="name">{shownTitle(e)}</span>
            <span class="by">
              {e.sourceName}{e.year ? ` · ${e.year}` : ''}{vp.badges.language && e.language
                ? ` · ${e.language.toUpperCase()}`
                : ''}
            </span>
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
{/snippet}

<SelectionBar count={selected.length} onclear={() => (selected = [])}>
  <IconButton
    icon="folder"
    label="Move to…"
    onclick={(ev: MouseEvent) => {
      const r = (ev.currentTarget as HTMLElement).getBoundingClientRect();
      openQuick(r.left, r.top - 10, [...selected], true);
    }}
  />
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
  section={mode}
  onsave={(change) => void applyCategories(change)}
/>
{#if quick}
  <MediaQuickCategories
    bind:open={quickOpen}
    x={quick.x}
    y={quick.y}
    up={quick.up}
    titles={entries.filter((e) => quick?.ids.includes(e.id))}
    section={mode}
    onchange={() => void load(mode)}
  />
{/if}
<MediaCategoriesSheet bind:open={categoriesOpen} section={mode} {counts} onchange={() => void load(mode)} />
<VideoLibraryOptions bind:open={optionsOpen} section={mode} />

<AddServerSheet bind:open={addServerOpen} prefill={addPrefill} onadded={() => void loadServers()} />

<style>
  .chips {
    display: flex;
    flex-wrap: wrap;
    gap: 8px 20px;
    margin-bottom: -8px;
  }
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
  .grid.compact {
    gap: 14px;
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
