<script lang="ts">
  import { goto } from '$app/navigation';
  import { page } from '$app/state';
  import { api, errorText } from '$lib/api';
  import type { LibraryEntry } from '$lib/api/types';
  import Button from '$lib/ds/components/Button.svelte';
  import EmptyState from '$lib/ds/components/EmptyState.svelte';
  import Icon from '$lib/ds/components/Icon.svelte';
  import IconButton from '$lib/ds/components/IconButton.svelte';
  import ProgressBar from '$lib/ds/components/ProgressBar.svelte';
  import SearchField from '$lib/ds/components/SearchField.svelte';
  import Skeleton from '$lib/ds/components/Skeleton.svelte';
  import { contextMenu, menuState, type MenuItem } from '$lib/ds/components/contextmenu.svelte';
  import { gridNav } from '$lib/ds/components/gridnav';
  import Page from '$lib/components/Page.svelte';
  import { keys } from '$lib/keys/scopes.svelte';
  import CategoryView from '$lib/library/CategoryView.svelte';
  import { toggled, viewFor, visibleCategories as shownCategories } from '$lib/library/layout';
  import { hiddenCategories } from '$lib/media/library-prefs.svelte';
  import { settings } from '$lib/settings/settings.svelte';
  import { downloads } from '$lib/downloads/store.svelte';
  import { ui } from '$lib/stores/ui.svelte';
  import { englishMatches, libraryTitle } from '$lib/tracking/titles';
  import CategoriesSheet from './CategoriesSheet.svelte';
  import CategoryPicker from './CategoryPicker.svelte';
  import Cover from './Cover.svelte';
  import LibraryOptionsSheet from './LibraryOptionsSheet.svelte';
  import MangaCard from './MangaCard.svelte';
  import SelectionBar from './SelectionBar.svelte';
  import VirtualGrid from './VirtualGrid.svelte';
  import { nextToRead } from './chapters';
  import { ago, plural, shortDate } from './format';
  import {
    activeFilterCount,
    filterEntries,
    inCategory,
    inSearchOrder,
    libraryDefaults,
    range,
    sortEntries,
    visibleCategories,
  } from './library';
  import { defaultCovered, smartTabs } from './smart';
  import {
    backupUi,
    library,
    libraryPrefs,
    mangaHref,
    readerHref,
    setLibraryPrefs,
    smartContext,
    sources as installedSources,
    updateJob,
  } from './stores.svelte';

  /**
   * The manga library: category tabs (your categories, then smart categories marked ✨), filters/sort/display, FTS
   * search and multi-select.
   */
  const prefs = $derived(libraryPrefs());
  const filtered = $derived(filterEntries(library.entries, prefs.filters));
  const ctx = $derived(smartContext());
  // Smart tabs hold the whole library (each tab filters with its own view); counts are of the whole library.
  const smart = $derived(smartTabs(library.entries, prefs.smartCategories, ctx));
  const smartCounts = $derived(new Map(smart.map((t) => [t.id, t.entries.length])));
  // Settings › Library › Categories: Default hides while the smart categories show every title in it.
  const hideDefault = $derived(
    defaultCovered(prefs.hideCoveredDefault, filtered, prefs.smartCategories, ctx),
  );
  // "Show in library" off hides a category (Default and your own here; smart ones keep their own switch).
  const tabs = $derived(
    shownCategories(
      [
        ...visibleCategories(library.categories, library.entries).filter((c) => !(hideDefault && c.id === 0)),
        ...smart.map((t) => ({ id: t.id, name: t.name, sort: 10000, flags: 0 })),
      ].map((c) => ({ ...c, key: String(c.id) })),
      hiddenCategories('manga'),
    ),
  );
  const layout = $derived(settings.value.categoryLayout);
  const fromUrl = page.url.searchParams.get('category');
  let category = $state<number>(
    fromUrl !== null && fromUrl !== '' ? Number(fromUrl) : libraryPrefs().category,
  );
  // The sidebar's category links (`/library?category=<id>`) also switch the tab while the library is open.
  const urlCategory = $derived(page.url.searchParams.get('category'));
  $effect(() => {
    if (urlCategory !== null && urlCategory !== '' && !Number.isNaN(Number(urlCategory))) {
      category = Number(urlCategory);
    }
  });
  const smartTab = $derived(smart.find((t) => t.id === category));
  let query = $state('');
  let searchIds = $state<number[] | null>(null);
  let searchEl = $state<HTMLInputElement>();
  let optionsOpen = $state(false);
  let optionsTab = $state<'filter' | 'sort' | 'display'>('filter');
  let categoriesOpen = $state(false);
  let moveOpen = $state(false);
  let selected = $state<number[]>([]);
  let anchor = $state<number | null>(null);

  // Keep the tab valid as categories change; remember it.
  $effect(() => {
    if (!library.loaded || !tabs.length) return;
    // First visit: the first of your own categories (Default only when it is all there is).
    if (!tabs.some((t) => t.id === category)) category = (tabs.find((t) => t.id !== 0) ?? tabs[0]!).id;
  });
  $effect(() => {
    if (library.loaded && category !== libraryPrefs().category && tabs.some((t) => t.id === category)) {
      setLibraryPrefs({ category });
    }
  });

  // Instant FTS search; results keep the order the core returns.
  $effect(() => {
    const q = query.trim();
    if (!q) {
      searchIds = null;
      return;
    }
    const t = setTimeout(() => {
      void api
        .searchLibrary(q)
        .then((ids) => {
          if (q === query.trim()) searchIds = ids;
        })
        .catch(() => (searchIds = []));
    }, 90);
    return () => clearTimeout(t);
  });

  const searching = $derived(query.trim().length > 0);
  // Sections show every category at once: their sort and filters are the library's own.
  const perCategory = $derived(prefs.perCategory && layout !== 'sections');
  const baseView = $derived({ sort: prefs.sort, ascending: prefs.ascending, filters: prefs.filters });
  const view = $derived(viewFor(baseView, perCategory, prefs.views, String(category)));
  /** One category's titles, filtered and sorted with that category's view. */
  function itemsOf(id: number) {
    const v = viewFor(baseView, perCategory, prefs.views, String(id));
    const st = smart.find((t) => t.id === id);
    const list = st
      ? st.entries.filter((e) => filterEntries([e], v.filters).length > 0)
      : filterEntries(inCategory(library.entries, id), v.filters);
    return sortEntries(list, v.sort, v.ascending, (e) => libraryTitle(e.title, 'manga'));
  }
  const items = $derived.by(() => {
    if (searching) {
      const q = query.trim();
      return filterEntries(
        inSearchOrder(library.entries, searchIds ?? [], (e) => englishMatches(e.title, 'manga', q)),
        view.filters,
      );
    }
    return itemsOf(category);
  });
  const filtersOn = $derived(activeFilterCount(view.filters));
  const langOf = $derived(new Map(installedSources.list.map((s) => [String(s.id), s.lang])));
  const downloadedIds = $derived(prefs.downloadedBadge ? smartContext().downloadedIds : new Set<number>());
  $effect(() => {
    if (prefs.downloadedBadge) downloads.start();
    if (prefs.languageBadge && !installedSources.loaded) void installedSources.load();
  });
  const selectedSet = $derived(new Set(selected));
  const sources = $derived.by(() => {
    const m: Record<string, string> = {};
    for (const e of library.entries) m[e.sourceId] = e.sourceName;
    return Object.entries(m).sort((a, b) => a[1].localeCompare(b[1]));
  });
  const currentName = $derived(tabs.find((t) => t.id === category)?.name ?? 'this category');
  // A smart category isn't a category the core knows: its tab updates the library.
  const updateCategory = $derived(searching || smartTab ? null : category);
  const updateName = $derived(searching || smartTab ? 'library' : currentName);

  function subtitle(e: LibraryEntry): string {
    switch (prefs.sort) {
      case 'lastRead':
        return e.lastRead ? `Read ${ago(e.lastRead)} ago`.replace('now ago', 'just now') : 'Not started';
      case 'lastUpdated':
        return e.latestFetch ? `Updated ${ago(e.latestFetch)} ago`.replace('now ago', 'just now') : '—';
      case 'dateAdded':
        return `Added ${shortDate(e.dateAdded)}`;
      default:
        return e.total ? `${e.readCount} of ${e.total} read` : 'No chapters';
    }
  }

  // ── Selection ──
  function onselect(e: MouseEvent, entry: LibraryEntry, index: number, list = items): boolean {
    if (e.shiftKey && anchor !== null) {
      const ids = range(anchor, index)
        .map((i) => list[i]?.id)
        .filter((x): x is number => x !== undefined);
      selected = [...new Set([...selected, ...ids])];
    } else {
      selected = selectedSet.has(entry.id) ? selected.filter((s) => s !== entry.id) : [...selected, entry.id];
      anchor = index;
    }
    return true;
  }
  const clear = () => {
    selected = [];
    anchor = null;
  };

  $effect(() =>
    keys.push('library', [
      ...(selected.length ? [{ combo: 'Escape', run: clear, label: 'Clear selection' }] : []),
      { combo: 'Mod+A', run: () => (selected = items.map((e) => e.id)), label: 'Select all' },
      { combo: 'Mod+F', run: () => searchEl?.focus(), inInputs: true, label: 'Search the library' },
      {
        combo: 'Mod+L',
        run: () => {
          optionsTab = 'filter';
          optionsOpen = true;
        },
        label: 'Filter and sort',
      },
    ]),
  );

  // ── Actions ──
  async function markAll(ids: number[], read: boolean) {
    try {
      const lists = await Promise.all(ids.map((id) => api.chapters(id)));
      const chapterIds = lists
        .flat()
        .filter((c) => c.read !== read)
        .map((c) => c.id);
      if (chapterIds.length) await api.setChaptersRead(chapterIds, read);
      ui.toast({
        title: `Marked ${plural(ids.length, 'title')} ${read ? 'read' : 'unread'}`,
        tone: 'success',
        action: chapterIds.length
          ? {
              label: 'Undo',
              run: () => void api.setChaptersRead(chapterIds, !read).then(() => library.load()),
            }
          : undefined,
      });
      await library.load();
    } catch (e) {
      ui.toast({ title: 'Could not save', detail: errorText(e), tone: 'danger' });
    }
  }

  async function remove(ids: number[]) {
    const back = library.entries.filter((e) => ids.includes(e.id)).map((e) => [e.id, e.categoryIds] as const);
    try {
      await api.removeFromLibrary(ids);
      ui.toast({
        title: ids.length === 1 ? 'Removed from library' : `Removed ${plural(ids.length, 'title')}`,
        detail: ids.length === 1 ? libraryTitle(library.byId(ids[0]!)?.title ?? '', 'manga') : undefined,
        action: {
          label: 'Undo',
          run: () =>
            void Promise.all(back.map(([id, cats]) => api.setFavorite(id, true, [...cats]))).then(() =>
              library.load(),
            ),
        },
      });
      await library.load();
    } catch (e) {
      ui.toast({ title: 'Could not remove', detail: errorText(e), tone: 'danger' });
    }
  }

  async function move(ids: number[], cats: number[]) {
    try {
      await api.setMangaCategories(ids, cats);
      await library.load();
      ui.toast({ title: `Moved ${plural(ids.length, 'title')}`, tone: 'success' });
    } catch (e) {
      ui.toast({ title: 'Could not move', detail: errorText(e), tone: 'danger' });
    }
  }

  async function continueReading(e: LibraryEntry) {
    try {
      const next = nextToRead(await api.chapters(e.id));
      if (next) void goto(readerHref(e.id, next.chapter.id));
      else void goto(mangaHref(e.id));
    } catch {
      void goto(mangaHref(e.id));
    }
  }

  let moveIds = $state<number[]>([]);
  const moveInitial = $derived.by(() => {
    const es = library.entries.filter((e) => moveIds.includes(e.id));
    if (!es.length) return [];
    return es[0]!.categoryIds.filter((c) => es.every((e) => e.categoryIds.includes(c)));
  });

  function menu(e: LibraryEntry): MenuItem[] {
    const ids = selectedSet.has(e.id) ? selected : [e.id];
    return [
      { label: 'Open', icon: 'forward', run: () => void goto(mangaHref(e.id)) },
      { label: 'Continue reading', icon: 'manga', run: () => void continueReading(e) },
      { separator: true },
      {
        label: 'Set categories…',
        icon: 'tag',
        run: () => {
          moveIds = ids;
          moveOpen = true;
        },
      },
      { label: 'Mark read', icon: 'check-circle', run: () => void markAll(ids, true) },
      { label: 'Mark unread', icon: 'circle-x', run: () => void markAll(ids, false) },
      { separator: true },
      {
        label: selected.length && selectedSet.has(e.id) ? 'Select none' : 'Select',
        icon: 'square-check',
        run: () => (selectedSet.has(e.id) ? clear() : (selected = [...selected, e.id])),
      },
      { label: 'Remove from library', icon: 'trash', danger: true, run: () => void remove(ids) },
    ];
  }

  const compact = $derived(prefs.display === 'compact');
</script>

<Page title="Library" eyebrow="Manga">
  {#snippet actions()}
    <div class="search">
      <SearchField bind:value={query} bind:el={searchEl} placeholder="Titles, authors, genres…" />
    </div>
    <IconButton
      icon="sliders"
      label="Filter, sort and display"
      shortcut="Mod+L"
      active={filtersOn > 0}
      badge={filtersOn || undefined}
      onclick={() => {
        optionsTab = filtersOn ? 'filter' : 'sort';
        optionsOpen = true;
      }}
    />
    <IconButton
      icon="refresh"
      label={updateJob.running ? 'Updating…' : `Update ${updateName}`}
      shortcut="Mod+R"
      class={updateJob.running ? 'spinning' : ''}
      onclick={() => void updateJob.start(updateCategory)}
      oncontextmenu={(e: MouseEvent) => {
        e.preventDefault();
        menuState.show(
          [
            {
              label: `Update ${updateName}`,
              icon: 'refresh',
              disabled: updateJob.running,
              run: () => void updateJob.start(updateCategory),
            },
            {
              label: 'Update everything',
              icon: 'refresh',
              disabled: updateJob.running,
              run: () => void updateJob.start(null, true),
            },
          ],
          e.clientX,
          e.clientY,
        );
      }}
    />
  {/snippet}

  {#if searching}
    <p class="t-2 found">
      {searchIds === null ? 'Searching…' : `${plural(items.length, 'title')} in your library`}
    </p>
  {/if}

  {#if !library.loaded}
    <div class="sk" style:--cover="{prefs.coverSize}px">
      {#each Array.from({ length: 12 }, (_, i) => i) as i (i)}
        <div class="skc"><Skeleton ratio="2 / 3" radius="var(--radius-md)" /><Skeleton width="70%" /></div>
      {/each}
    </div>
  {:else if library.error && !library.entries.length}
    <EmptyState icon="alert" title="The library didn't load" message={library.error}>
      {#snippet actions()}<Button variant="primary" onclick={() => library.load()}>
          Try again
        </Button>{/snippet}
    </EmptyState>
  {:else if !library.entries.length}
    <EmptyState
      icon="library"
      title="Your library is empty"
      message="Add titles from your sources, or bring your library over from a backup. You can also drop a .tachibk on the window."
    >
      {#snippet actions()}
        <Button variant="primary" icon="puzzle" onclick={() => goto('/sources')}>Browse sources</Button>
        <Button variant="secondary" icon="search" onclick={() => goto('/search?scope=manga')}>
          Search manga
        </Button>
        <Button variant="secondary" icon="upload" onclick={() => backupUi.openRestore()}>
          Restore a backup
        </Button>
      {/snippet}
    </EmptyState>
  {:else if searching}
    {@render titles(items)}
  {:else}
    <CategoryView
      categories={tabs.map((c) => ({
        key: c.key,
        label: c.name,
        count: c.id < 0 ? (smartCounts.get(c.id) ?? 0) : inCategory(library.entries, c.id).length,
      }))}
      bind:current={() => String(category), (v) => (category = Number(v))}
      {layout}
      collapsed={prefs.collapsed}
      oncollapse={(k) => setLibraryPrefs({ collapsed: toggled(prefs.collapsed, k) })}
    >
      {#snippet trailing()}
        {#if layout === 'title'}
          <IconButton
            icon="sliders"
            label="Filter, sort and display"
            size="sm"
            onclick={() => {
              optionsTab = 'sort';
              optionsOpen = true;
            }}
          />
        {/if}
        <IconButton icon="pencil" label="Edit categories" size="sm" onclick={() => (categoriesOpen = true)} />
      {/snippet}
      {#snippet body(key)}
        {@render titles(key === String(category) ? items : itemsOf(Number(key)))}
      {/snippet}
    </CategoryView>
  {/if}
</Page>

{#snippet titles(items: LibraryEntry[])}
  {#if !items.length}
    <EmptyState
      icon={searching ? 'search' : filtersOn ? 'filter' : 'library'}
      title={searching
        ? `Nothing matches “${query.trim()}”`
        : filtersOn
          ? 'No titles match the filters'
          : 'Nothing here yet'}
      message={searching
        ? 'Library search looks at titles, authors, artists, genres and descriptions.'
        : filtersOn
          ? 'Loosen a filter to see more.'
          : smartTab
            ? 'Smart categories fill themselves from their rules. Edit them in Settings › Library › Categories.'
            : 'Move titles here with right-click › Set categories, or select a few and use Move.'}
    >
      {#snippet actions()}
        {#if filtersOn}
          <Button
            variant="primary"
            onclick={() => setLibraryPrefs({ filters: structuredClone(libraryDefaults.filters) })}
          >
            Clear filters
          </Button>
        {/if}
      {/snippet}
    </EmptyState>
  {:else if prefs.display === 'list'}
    <div class="list" use:gridNav>
      <VirtualGrid {items} key={(e) => e.id} minWidth={600} columns={1} rowHeight={() => 62} gap={[0, 0]}>
        {#snippet item(e, i)}
          {@const sel = selectedSet.has(e.id)}
          <a
            class="row"
            class:sel
            href={mangaHref(e.id)}
            data-grid-item
            onclick={(ev) => {
              if (selected.length || ev.metaKey || ev.ctrlKey || ev.shiftKey) {
                ev.preventDefault();
                onselect(ev, e, i, items);
              }
            }}
            use:contextMenu={() => menu(e)}
          >
            <span class="thumb">
              <Cover src={e.thumbnailUrl} seed={String(e.id)} title={libraryTitle(e.title, 'manga')} />
            </span>
            <span class="main">
              <span class="name">{libraryTitle(e.title, 'manga')}</span>
              <span class="by">{[e.author, e.sourceName].filter(Boolean).join(' · ')}</span>
            </span>
            <span class="prog">
              <span class="t-footnote t-2">{subtitle(e)}</span>
              <ProgressBar value={e.total ? e.readCount / e.total : 0} height={3} />
            </span>
            {#if prefs.unreadBadge && e.unread}<span class="unread tabular">{e.unread}</span>{:else}<span
                class="nob"
              ></span>{/if}
            {#if selected.length}
              <span class="tick" class:on={sel}><Icon name="check" size={12} stroke={3} /></span>
            {:else}
              <Icon name="forward" size={16} class="chev" />
            {/if}
          </a>
        {/snippet}
      </VirtualGrid>
    </div>
  {:else}
    <div use:gridNav>
      <VirtualGrid
        {items}
        key={(e) => e.id}
        minWidth={prefs.coverSize}
        rowHeight={(w) => w * 1.5 + (compact ? 0 : 66)}
        gap={compact ? [14, 14] : [26, 22]}
      >
        {#snippet item(e, i)}
          <MangaCard
            id={e.id}
            title={libraryTitle(e.title, 'manga')}
            thumbnailUrl={e.thumbnailUrl}
            href={mangaHref(e.id)}
            subtitle={subtitle(e)}
            unread={prefs.unreadBadge ? e.unread : 0}
            source={prefs.sourceBadge ? e.sourceName : undefined}
            downloaded={prefs.downloadedBadge && downloadedIds.has(e.id)}
            language={prefs.languageBadge ? langOf.get(e.sourceId) || undefined : undefined}
            {compact}
            selected={selectedSet.has(e.id)}
            selecting={selected.length > 0}
            menu={() => menu(e)}
            onselect={(ev) => onselect(ev, e, i, items)}
          />
        {/snippet}
      </VirtualGrid>
    </div>
  {/if}
{/snippet}

<SelectionBar count={selected.length} onclear={clear}>
  <Button
    size="sm"
    variant="ghost"
    icon="tag"
    onclick={() => {
      moveIds = [...selected];
      moveOpen = true;
    }}
  >
    Move to…
  </Button>
  <Button
    size="sm"
    variant="ghost"
    icon="check-circle"
    onclick={() => (markAll([...selected], true), clear())}
  >
    Mark read
  </Button>
  <Button size="sm" variant="ghost" icon="circle-x" onclick={() => (markAll([...selected], false), clear())}>
    Mark unread
  </Button>
  <Button size="sm" variant="ghost" icon="trash" onclick={() => (remove([...selected]), clear())}>
    Remove
  </Button>
</SelectionBar>

<LibraryOptionsSheet
  bind:open={optionsOpen}
  bind:tab={optionsTab}
  {sources}
  categoryKey={perCategory ? String(category) : ''}
  categoryName={currentName}
/>
<CategoriesSheet bind:open={categoriesOpen} />
<CategoryPicker
  bind:open={moveOpen}
  title={moveIds.length > 1 ? `Move ${moveIds.length} titles` : 'Set categories'}
  action="Move"
  initial={moveInitial}
  onsave={(cats) => {
    void move([...moveIds], cats);
    clear();
  }}
/>

<style>
  .search {
    width: 280px;
  }
  .found {
    margin-top: -12px;
  }
  .sk {
    display: grid;
    grid-template-columns: repeat(auto-fill, minmax(var(--cover), 1fr));
    gap: 26px 22px;
  }
  .skc {
    display: flex;
    flex-direction: column;
    gap: 8px;
  }
  :global(.spinning .yorin-icon) {
    animation: lib-spin 0.9s linear infinite;
  }
  @keyframes lib-spin {
    to {
      transform: rotate(360deg);
    }
  }
  .list {
    background: var(--color-card);
    border-radius: var(--radius-lg);
    overflow: hidden;
    box-shadow: 0 0 0 0.5px var(--color-hairline);
  }
  .row {
    display: grid;
    grid-template-columns: 36px 1fr 220px 40px 22px;
    align-items: center;
    gap: 16px;
    height: 62px;
    padding: 0 16px;
    border-bottom: 0.5px solid var(--color-separator);
    transition: background var(--dur-fast);
  }
  .row:hover {
    background: var(--color-hover);
  }
  .row.sel {
    background: color-mix(in srgb, var(--mode-accent, var(--color-primary)) 14%, transparent);
  }
  .thumb {
    width: 36px;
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
    white-space: nowrap;
    overflow: hidden;
    text-overflow: ellipsis;
  }
  .prog {
    display: flex;
    flex-direction: column;
    gap: 6px;
  }
  .unread {
    justify-self: end;
    height: 20px;
    min-width: 20px;
    padding: 0 6px;
    border-radius: 10px;
    background: var(--mode-accent, var(--color-primary));
    color: var(--mode-on, #fff);
    font-size: 11px;
    font-weight: 700;
    line-height: 20px;
    text-align: center;
  }
  .row :global(.chev) {
    color: var(--color-text-3);
  }
  .tick {
    width: 20px;
    height: 20px;
    border-radius: 50%;
    display: grid;
    place-items: center;
    color: transparent;
    box-shadow: inset 0 0 0 1.5px var(--color-text-3);
  }
  .tick.on {
    background: var(--mode-accent, var(--color-primary));
    color: var(--mode-on, #fff);
    box-shadow: none;
  }
</style>
