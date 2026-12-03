<script lang="ts">
  import TrackingChips from '$lib/tracking/TrackingChips.svelte';
  import { goto } from '$app/navigation';
  import { api, challengeOf, errorText } from '$lib/api';
  import type { Chapter, MangaDetails, UpdateSchedule } from '$lib/api/types';
  import Button from '$lib/ds/components/Button.svelte';
  import Chip from '$lib/ds/components/Chip.svelte';
  import EmptyState from '$lib/ds/components/EmptyState.svelte';
  import Icon from '$lib/ds/components/Icon.svelte';
  import IconButton from '$lib/ds/components/IconButton.svelte';
  import SearchField from '$lib/ds/components/SearchField.svelte';
  import Skeleton from '$lib/ds/components/Skeleton.svelte';
  import Tabs from '$lib/ds/components/Tabs.svelte';
  import { contextMenu, menuState, type MenuItem } from '$lib/ds/components/contextmenu.svelte';
  import RecommendSheet from '$lib/account/RecommendSheet.svelte';
  import { account } from '$lib/account/store.svelte';
  import { gridNav } from '$lib/ds/components/gridnav';
  import MetaLine from '$lib/components/title/MetaLine.svelte';
  import { keys } from '$lib/keys/scopes.svelte';
  import { ui } from '$lib/stores/ui.svelte';
  import CategoryPicker from './CategoryPicker.svelte';
  import ChallengeBanner from './ChallengeBanner.svelte';
  import Cover from './Cover.svelte';
  import CoverBackdrop from './CoverBackdrop.svelte';
  import MangaCard from './MangaCard.svelte';
  import SelectionBar from './SelectionBar.svelte';
  import DownloadButton from '$lib/downloads/DownloadButton.svelte';
  import ContinueHint from '$lib/downloads/ContinueHint.svelte';
  import { downloads } from '$lib/downloads/store.svelte';
  import VirtualGrid from './VirtualGrid.svelte';
  import {
    filterChapters,
    nextToRead,
    progressLabel,
    scanlatorsOf,
    sortChapters,
    type ChapterFilter,
    type ChapterSort,
  } from './chapters';
  import { chapterNumber, plural, shortDate, statusLabel } from './format';
  import { range } from './library';
  import { checkItem, openMenu } from './menu';
  import { libraryOtherTitle, libraryTitle } from '$lib/tracking/titles';
  import { library, mangaHref, readerHref } from './stores.svelte';

  /** The manga page: cover-forward header, then Chapters / Details / Relations (iOS details page). */
  let { id }: { id: number } = $props();

  let manga = $state<MangaDetails | null>(null);
  let recommendOpen = $state(false);
  let chapters = $state<Chapter[]>([]);
  let loadError = $state<string | null>(null);
  let refreshError = $state<unknown>(null);
  let refreshing = $state(false);
  let tab = $state<'chapters' | 'details' | 'relations'>('chapters');
  let expanded = $state(false);
  let pickerOpen = $state(false);

  let find = $state('');
  let sort = $state<ChapterSort>('source');
  let descending = $state(true);
  let filter = $state<ChapterFilter>({ unread: false, bookmarked: false, hiddenScanlators: [] });
  let selected = $state<number[]>([]);
  let anchor = $state<number | null>(null);

  /** When the library update next checks this title (the phone's fetch interval); `null` until loaded. */
  let schedule = $state<UpdateSchedule | null>(null);

  async function load(quiet = false) {
    try {
      const [m, chs] = await Promise.all([api.manga(id), api.chapters(id)]);
      manga = m;
      chapters = chs;
      loadError = null;
      if (m.inLibrary)
        void api.updateSchedule(id).then(
          (s) => (schedule = s),
          () => {},
        );
      if (!quiet && (!m.initialized || chs.length === 0)) void refresh(true);
    } catch (e) {
      if (!quiet) loadError = errorText(e);
    }
  }

  async function refresh(first = false) {
    if (refreshing) return;
    refreshing = true;
    refreshError = null;
    try {
      const n = await api.refreshManga(id);
      await load(true);
      if (!first) {
        ui.toast({
          title: n ? `${plural(n, 'new chapter')}` : 'Up to date',
          detail: manga ? libraryTitle(manga.title, 'manga') : undefined,
          tone: n ? 'success' : 'default',
        });
      }
    } catch (e) {
      refreshError = e;
      if (!challengeOf(e)) ui.toast({ title: 'Could not refresh', detail: errorText(e), tone: 'danger' });
    } finally {
      refreshing = false;
    }
  }

  $effect(() => {
    void load();
    let off: (() => void) | undefined;
    let gone = false;
    void api.onLibraryChanged(() => void load(true)).then((u) => (gone ? u() : (off = u)));
    return () => {
      gone = true;
      off?.();
    };
  });

  const shown = $derived.by(() => {
    const q = find.trim().toLowerCase();
    const base = filterChapters(chapters, filter).filter(
      (c) => !q || c.name.toLowerCase().includes(q) || chapterNumber(c.chapterNumber) === q,
    );
    return sortChapters(base, sort, descending);
  });
  const scanlators = $derived(scanlatorsOf(chapters));
  const next = $derived(nextToRead(chapters));
  const selectedSet = $derived(new Set(selected));
  const filterOn = $derived(filter.unread || filter.bookmarked || filter.hiddenScanlators.length > 0);
  const readCount = $derived(chapters.filter((c) => c.read).length);

  const primaryLabel = $derived.by(() => {
    if (!next) return 'Start reading';
    const num = chapterNumber(next.chapter.chapterNumber);
    if (next.kind === 'again') return 'Read again';
    if (next.kind === 'start') return 'Start reading';
    return num ? `Continue ch. ${num}` : 'Continue';
  });

  const byAuthor = $derived(
    manga?.author
      ? library.entries.filter(
          (e) => e.id !== id && e.author && e.author.toLowerCase() === manga!.author!.toLowerCase(),
        )
      : [],
  );
  const sameSource = $derived(
    manga
      ? library.entries
          .filter((e) => e.id !== id && e.sourceId === manga!.sourceId && !byAuthor.includes(e))
          .slice(0, 12)
      : [],
  );

  function open(c: Chapter) {
    void goto(readerHref(id, c.id));
  }

  // ── Read state and bookmarks (optimistic, with Undo) ──
  function patch(ids: number[], fn: (c: Chapter) => Partial<Chapter>) {
    const set = new Set(ids);
    chapters = chapters.map((c) => (set.has(c.id) ? { ...c, ...fn(c) } : c));
  }

  async function setRead(ids: number[], read: boolean, undo = true) {
    if (!ids.length) return;
    const before = chapters.filter((c) => ids.includes(c.id)).map((c) => [c.id, c.read] as const);
    patch(ids, () => (read ? { read } : { read, lastPageRead: 0 }));
    try {
      await api.setChaptersRead(ids, read);
      if (undo) {
        ui.toast({
          title: read
            ? `Marked ${plural(ids.length, 'chapter')} read`
            : `Marked ${plural(ids.length, 'chapter')} unread`,
          tone: 'success',
          action: {
            label: 'Undo',
            run: () => {
              const back = before.filter(([, r]) => r !== read).map(([cid]) => cid);
              void setRead(back, !read, false);
            },
          },
        });
      }
    } catch (e) {
      ui.toast({ title: 'Could not save', detail: errorText(e), tone: 'danger' });
      void load(true);
    }
  }

  async function setBookmark(ids: number[], bookmark: boolean) {
    patch(ids, () => ({ bookmark }));
    try {
      await api.setChaptersBookmark(ids, bookmark);
    } catch (e) {
      ui.toast({ title: 'Could not save', detail: errorText(e), tone: 'danger' });
      void load(true);
    }
  }

  async function markPrevious(c: Chapter) {
    const ids = chapters.filter((x) => x.sourceOrder > c.sourceOrder && !x.read).map((x) => x.id);
    patch(ids, () => ({ read: true }));
    try {
      await api.markPreviousRead(c.id);
      ui.toast({
        title: `Marked ${plural(ids.length, 'earlier chapter')} read`,
        tone: 'success',
        action: { label: 'Undo', run: () => void setRead(ids, false, false) },
      });
    } catch (e) {
      ui.toast({ title: 'Could not save', detail: errorText(e), tone: 'danger' });
      void load(true);
    }
  }

  // ── Library ──
  async function setFavorite(fav: boolean, cats: number[] = []) {
    if (!manga) return;
    const title = libraryTitle(manga.title, 'manga');
    manga = { ...manga, inLibrary: fav, categoryIds: cats };
    try {
      await api.setFavorite(id, fav, cats);
      ui.toast({
        title: fav ? 'Added to library' : 'Removed from library',
        detail: title,
        action: { label: 'Undo', run: () => void setFavorite(!fav, cats) },
      });
      void library.load();
    } catch (e) {
      ui.toast({ title: 'Could not save', detail: errorText(e), tone: 'danger' });
      void load(true);
    }
  }

  function addToLibrary() {
    if (library.categories.some((c) => c.id !== 0)) pickerOpen = true;
    else void setFavorite(true, []);
  }

  // ── Selection ──
  function click(e: MouseEvent, c: Chapter, index: number) {
    if (e.shiftKey && anchor !== null) {
      e.preventDefault();
      const ids = range(anchor, index)
        .map((i) => shown[i]?.id)
        .filter((x): x is number => x !== undefined);
      selected = [...new Set([...selected, ...ids])];
      return;
    }
    if (e.metaKey || e.ctrlKey || selected.length) {
      e.preventDefault();
      selected = selectedSet.has(c.id) ? selected.filter((s) => s !== c.id) : [...selected, c.id];
      anchor = index;
      return;
    }
    open(c);
  }

  const clear = () => {
    selected = [];
    anchor = null;
  };

  $effect(() =>
    keys.push('manga', [
      ...(selected.length ? [{ combo: 'Escape', run: clear, label: 'Clear selection' }] : []),
      {
        combo: 'Mod+A',
        run: () => (selected = shown.map((c) => c.id)),
        label: 'Select all chapters',
      },
      { combo: 'Mod+R', run: () => void refresh(), label: 'Refresh this title' },
      ...(next ? [{ combo: 'Mod+Enter', run: () => open(next!.chapter), label: primaryLabel }] : []),
    ]),
  );

  function chapterMenu(c: Chapter): MenuItem[] {
    return [
      { label: 'Open', icon: 'manga', run: () => open(c) },
      { separator: true },
      {
        label: c.read ? 'Mark unread' : 'Mark read',
        icon: 'check-circle',
        run: () => void setRead([c.id], !c.read),
      },
      { label: 'Mark previous as read', icon: 'list-checks', run: () => void markPrevious(c) },
      ...(canDownload
        ? [
            downloads.of('chapter', c.id)?.state === 'done'
              ? {
                  label: 'Delete download',
                  icon: 'trash',
                  run: () => void downloads.remove([downloads.of('chapter', c.id)!.id]),
                }
              : { label: 'Download', icon: 'download', run: () => void downloads.enqueue('chapter', [c.id]) },
          ]
        : []),
      {
        label: c.bookmark ? 'Remove bookmark' : 'Bookmark',
        icon: 'bookmark',
        run: () => void setBookmark([c.id], !c.bookmark),
      },
      { separator: true },
      {
        label: 'Select',
        icon: 'square-check',
        run: () => {
          selected = [...selected, c.id];
          anchor = shown.indexOf(c);
        },
      },
    ];
  }

  function sortMenu(e: MouseEvent) {
    const pick = (s: ChapterSort) => () => {
      if (sort === s) descending = !descending;
      else {
        sort = s;
        descending = true;
      }
    };
    openMenu(e, [
      checkItem('Source order', sort === 'source', pick('source')),
      checkItem('Chapter number', sort === 'number', pick('number')),
      checkItem('Upload date', sort === 'upload', pick('upload')),
      { separator: true },
      {
        label: descending ? 'Newest first' : 'Oldest first',
        icon: 'sort',
        run: () => (descending = !descending),
      },
    ]);
  }

  function filterMenu(e: MouseEvent) {
    const items: MenuItem[] = [
      checkItem('Unread only', filter.unread, () => (filter = { ...filter, unread: !filter.unread })),
      checkItem(
        'Bookmarked only',
        filter.bookmarked,
        () => (filter = { ...filter, bookmarked: !filter.bookmarked }),
      ),
    ];
    if (scanlators.length > 1) {
      items.push({ separator: true });
      for (const s of scanlators) {
        const on = !filter.hiddenScanlators.includes(s);
        items.push(
          checkItem(s, on, () => {
            filter = {
              ...filter,
              hiddenScanlators: on
                ? [...filter.hiddenScanlators, s]
                : filter.hiddenScanlators.filter((x) => x !== s),
            };
          }),
        );
      }
    }
    if (filterOn) {
      items.push(
        { separator: true },
        {
          label: 'Show everything',
          icon: 'eye',
          run: () => (filter = { unread: false, bookmarked: false, hiddenScanlators: [] }),
        },
      );
    }
    openMenu(e, items);
  }

  const DAYS = [1, 2, 3, 4, 5, 6, 7, 14, 21, 28];

  /** "Update frequency" (the phone's "Custom update frequency"): automatic, from past releases, or every N days. */
  function frequencyMenu(x: number, y: number) {
    const s = schedule;
    const fi = s?.fetchInterval ?? 0;
    const items: MenuItem[] = [];
    if (s?.nextUpdate) {
      const every = Math.abs(fi);
      items.push(
        {
          label: `Next check around ${shortDate(s.nextUpdate)}${every ? `, about every ${plural(every, 'day')}` : ''}`,
          icon: 'calendar',
          disabled: true,
          run: () => {},
        },
        { separator: true },
      );
    }
    items.push(checkItem('Automatic', fi >= 0, () => void setFrequency(0)));
    for (const d of DAYS)
      items.push(checkItem(`Every ${plural(d, 'day')}`, fi === -d, () => void setFrequency(d)));
    requestAnimationFrame(() => menuState.show(items, x, y));
  }

  async function setFrequency(days: number) {
    try {
      schedule = await api.setFetchInterval(id, days);
    } catch (e) {
      ui.toast({ title: "Couldn't change the update frequency", detail: errorText(e), tone: 'danger' });
    }
  }

  function moreMenu(e: MouseEvent) {
    if (!manga) return;
    const m = manga;
    const r = (e.currentTarget as HTMLElement).getBoundingClientRect();
    const fi = schedule?.fetchInterval ?? 0;
    openMenu(e, [
      {
        label: 'Mark all read',
        icon: 'check-circle',
        disabled: readCount === chapters.length,
        run: () =>
          void setRead(
            chapters.filter((c) => !c.read).map((c) => c.id),
            true,
          ),
      },
      {
        label: 'Mark all unread',
        icon: 'circle-x',
        disabled: readCount === 0,
        run: () =>
          void setRead(
            chapters.filter((c) => c.read).map((c) => c.id),
            false,
          ),
      },
      { separator: true },
      ...(m.inLibrary
        ? [
            { label: 'Edit categories…', icon: 'tag', run: () => (pickerOpen = true) },
            {
              label: `Update frequency: ${fi < 0 ? `every ${plural(-fi, 'day')}` : 'automatic'}…`,
              icon: 'calendar',
              run: () => frequencyMenu(r.left, r.bottom + 6),
            },
            { label: 'Remove from library', icon: 'trash', danger: true, run: () => void setFavorite(false) },
          ]
        : []),
      ...(m.webUrl
        ? [{ label: 'Copy link', icon: 'link', run: () => void navigator.clipboard?.writeText(m.webUrl!) }]
        : []),
      ...(account.active
        ? [{ label: 'Recommend to a friend…', icon: 'send', run: () => (recommendOpen = true) }]
        : []),
    ]);
  }

  const selChapters = $derived(chapters.filter((c) => selectedSet.has(c.id)));
  /** The Local source is already on disk. */
  const canDownload = $derived(!!manga && manga.sourceId !== '0');
  $effect(() => downloads.start());
  const allBookmarked = $derived(selChapters.length > 0 && selChapters.every((c) => c.bookmark));
</script>

{#if loadError}
  <div class="missing">
    <EmptyState icon="search" title="This title isn't here" message={loadError}>
      {#snippet actions()}<Button variant="primary" onclick={() => history.back()}>Go back</Button>{/snippet}
    </EmptyState>
  </div>
{:else}
  <div class="manga">
    <header class="head">
      <div class="backdrop" aria-hidden="true"><CoverBackdrop src={manga?.thumbnailUrl ?? null} /></div>
      <div class="inner">
        <div class="cover">
          {#if manga}<Cover
              src={manga.thumbnailUrl}
              seed={String(id)}
              title={libraryTitle(manga.title, 'manga')}
            />{:else}<Skeleton ratio="2 / 3" radius="var(--radius-md)" />{/if}
        </div>
        <div class="info">
          {#if manga}
            <span class="eyebrow">
              <Icon name="manga" size={14} stroke={2.2} /> Manga · {manga.sourceName}
            </span>
            <h1 class="t-title1">{libraryTitle(manga.title, 'manga')}</h1>
            {#if libraryOtherTitle(manga.title, 'manga')}
              <p class="alt-title">{libraryOtherTitle(manga.title, 'manga')}</p>
            {/if}
            <MetaLine
              parts={[
                manga.author ?? undefined,
                manga.initialized ? statusLabel(manga.status) : undefined,
                chapters.length ? plural(chapters.length, 'chapter') : undefined,
                readCount && readCount < chapters.length ? `${readCount} read` : undefined,
              ]}
            />
            {#if manga.description}
              <p class="synopsis" class:clamp-3={!expanded}>{manga.description}</p>
              {#if manga.description.length > 180}
                <button type="button" class="more" onclick={() => (expanded = !expanded)}>
                  {expanded ? 'Less' : 'More'}
                </button>
              {/if}
            {:else if refreshing}
              <Skeleton width="70%" />
              <Skeleton width="50%" />
            {/if}
            {#if manga.genres.length}
              <div class="chips">
                {#each manga.genres as g (g)}<Chip>{g}</Chip>{/each}
              </div>
            {/if}
            <div class="actions">
              <Button
                variant="mode"
                size="lg"
                icon="manga"
                disabled={!next}
                onclick={() => next && open(next.chapter)}
              >
                {primaryLabel}
              </Button>
              {#if manga.inLibrary}
                <Button variant="secondary" size="lg" icon="check" onclick={(e) => moreMenu(e)}>
                  In library
                </Button>
              {:else}
                <Button variant="secondary" size="lg" icon="plus" onclick={addToLibrary}>
                  Add to library
                </Button>
              {/if}
              <IconButton
                icon="refresh"
                label={refreshing ? 'Refreshing…' : 'Refresh details and chapters'}
                shortcut="Mod+R"
                size="lg"
                variant="filled"
                class={refreshing ? 'spinning' : ''}
                disabled={refreshing}
                onclick={() => refresh()}
              />
              {#if manga.webUrl}
                <IconButton
                  icon="external"
                  label="Open in browser"
                  size="lg"
                  variant="filled"
                  onclick={() => manga?.webUrl && void api.openExternal(manga.webUrl)}
                />
              {/if}
              <IconButton icon="more" label="More" size="lg" variant="filled" onclick={moreMenu} />
            </div>
            <ContinueHint
              kind="manga"
              {id}
              onopen={(cid) => {
                const c = chapters.find((x) => x.id === cid);
                if (c) open(c);
              }}
            />
            <div class="tracking-chips">
              <TrackingChips owner="manga" localId={id} oncaughtup={() => load(true)} />
            </div>
          {:else}
            <Skeleton width="30%" />
            <Skeleton width="60%" height="34px" />
            <Skeleton width="45%" />
          {/if}
        </div>
      </div>
    </header>

    <div class="body">
      {#if challengeOf(refreshError)}
        {@const ch = challengeOf(refreshError)!}
        <ChallengeBanner host={ch.host} url={ch.url} onresolved={() => refresh(true)} />
      {/if}
      <div class="bar">
        <Tabs
          label="Sections"
          bind:value={tab}
          tabs={[
            { value: 'chapters', label: 'Chapters', count: chapters.length || undefined },
            { value: 'details', label: 'Details' },
            { value: 'relations', label: 'Relations' },
          ]}
        />
        {#if tab === 'chapters'}
          <div class="tools">
            <div class="filter"><SearchField bind:value={find} placeholder="Find a chapter" /></div>
            <IconButton icon="sort" label="Sort" onclick={sortMenu} />
            <IconButton icon="filter" label="Filter" active={filterOn} onclick={filterMenu} />
          </div>
        {/if}
      </div>

      {#if tab === 'chapters'}
        {#if !chapters.length}
          {#if refreshing || !manga}
            <div class="sk">
              {#each [0, 1, 2, 3, 4, 5] as i (i)}<Skeleton height="46px" radius="12px" />{/each}
            </div>
          {:else}
            <EmptyState
              icon="manga"
              title="No chapters yet"
              message="The source hasn't listed any chapters for this title. Refresh to check again."
            >
              {#snippet actions()}<Button variant="primary" icon="refresh" onclick={() => refresh()}>
                  Refresh
                </Button>{/snippet}
            </EmptyState>
          {/if}
        {:else if !shown.length}
          <p class="t-2 none">
            No chapters match. <button
              type="button"
              class="link"
              onclick={() => {
                find = '';
                filter = { unread: false, bookmarked: false, hiddenScanlators: [] };
              }}
            >
              Show all
            </button>
          </p>
        {:else}
          <div use:gridNav>
            <VirtualGrid
              items={shown}
              key={(c) => c.id}
              minWidth={420}
              rowHeight={() => 58}
              gap={[2, 24]}
              overscan={6}
            >
              {#snippet item(c, i)}
                {@const prog = progressLabel(c)}
                {@const sel = selectedSet.has(c.id)}
                <div class="chwrap">
                  <button
                    type="button"
                    class="ch"
                    class:read={c.read}
                    class:sel
                    data-grid-item
                    aria-pressed={selected.length ? sel : undefined}
                    onclick={(e) => click(e, c, i)}
                    use:contextMenu={() => chapterMenu(c)}
                  >
                    {#if selected.length}
                      <span class="tick" class:on={sel}><Icon name="check" size={12} stroke={3} /></span>
                    {:else}
                      <span class="num tabular">{chapterNumber(c.chapterNumber) || '–'}</span>
                    {/if}
                    <span class="ch-main">
                      <span class="ch-name">{c.name}</span>
                      <span class="ch-sub">
                        {shortDate(c.dateUpload)}{#if c.scanlator}<span class="dot">
                            ·
                          </span>{c.scanlator}{/if}{#if prog}<span class="dot">·</span><span class="prog">
                            {prog}
                          </span>{/if}
                      </span>
                    </span>
                    {#if c.bookmark}<span class="bm" title="Bookmarked">
                        <Icon name="bookmark" size={15} fill />
                      </span>{/if}
                    {#if next && next.kind !== 'again' && next.chapter.id === c.id}<span class="next">
                        Next
                      </span>{/if}
                  </button>
                  {#if canDownload && !selected.length}
                    <DownloadButton
                      kind="chapter"
                      targetId={c.id}
                      label={c.name}
                      accent="var(--mode-manga)"
                    />
                  {/if}
                </div>
              {/snippet}
            </VirtualGrid>
          </div>
        {/if}
      {:else if tab === 'details' && manga}
        <dl class="details">
          <div>
            <dt>Author</dt>
            <dd>{manga.author ?? 'Unknown'}</dd>
          </div>
          {#if manga.artist && manga.artist !== manga.author}<div>
              <dt>Artist</dt>
              <dd>{manga.artist}</dd>
            </div>{/if}
          <div>
            <dt>Status</dt>
            <dd>{statusLabel(manga.status)}</dd>
          </div>
          <div>
            <dt>Source</dt>
            <dd>{manga.sourceName}</dd>
          </div>
          <div>
            <dt>Chapters</dt>
            <dd>{chapters.length}</dd>
          </div>
          <div>
            <dt>Read</dt>
            <dd>{readCount} of {chapters.length}</dd>
          </div>
          {#if manga.dateAdded}<div>
              <dt>Added</dt>
              <dd>{shortDate(manga.dateAdded)}</dd>
            </div>{/if}
          {#if manga.lastUpdate}<div>
              <dt>Last update</dt>
              <dd>{shortDate(manga.lastUpdate)}</dd>
            </div>{/if}
        </dl>
        {#if manga.description}
          <section class="desc">
            <h2 class="t-overline">About</h2>
            <p>{manga.description}</p>
          </section>
        {/if}
      {:else if tab === 'relations'}
        <div class="rel">
          {#if byAuthor.length}
            <section>
              <h2 class="t-headline">More from {manga?.author} in your library</h2>
              <div class="grid" use:gridNav>
                {#each byAuthor as e (e.id)}
                  <MangaCard
                    id={e.id}
                    title={e.title}
                    thumbnailUrl={e.thumbnailUrl}
                    href={mangaHref(e.id)}
                    unread={e.unread}
                    subtitle={e.sourceName}
                  />
                {/each}
              </div>
            </section>
          {/if}
          {#if sameSource.length}
            <section>
              <h2 class="t-headline">Also from {manga?.sourceName}</h2>
              <div class="grid" use:gridNav>
                {#each sameSource as e (e.id)}
                  <MangaCard
                    id={e.id}
                    title={e.title}
                    thumbnailUrl={e.thumbnailUrl}
                    href={mangaHref(e.id)}
                    unread={e.unread}
                    subtitle={e.author ?? undefined}
                  />
                {/each}
              </div>
            </section>
          {/if}
          {#if !byAuthor.length && !sameSource.length}
            <EmptyState
              icon="layers"
              title="Nothing related yet"
              message="Titles by the same author or from the same source show up here once they're in your library."
            />
          {/if}
        </div>
      {/if}
    </div>
  </div>

  <SelectionBar count={selected.length} onclear={clear}>
    <Button size="sm" variant="ghost" icon="check-circle" onclick={() => (setRead(selected, true), clear())}>
      Read
    </Button>
    {#if canDownload}
      <Button
        size="sm"
        variant="ghost"
        icon="download"
        onclick={() => (void downloads.enqueue('chapter', [...selected]), clear())}
      >
        Download
      </Button>
    {/if}
    <Button size="sm" variant="ghost" icon="circle-x" onclick={() => (setRead(selected, false), clear())}>
      Unread
    </Button>
    <Button
      size="sm"
      variant="ghost"
      icon="bookmark"
      onclick={() => (setBookmark(selected, !allBookmarked), clear())}
    >
      {allBookmarked ? 'Unbookmark' : 'Bookmark'}
    </Button>
    {#if selected.length === 1}
      <Button
        size="sm"
        variant="ghost"
        icon="list-checks"
        onclick={() => {
          const c = selChapters[0];
          if (c) void markPrevious(c);
          clear();
        }}
      >
        Mark previous read
      </Button>
    {/if}
  </SelectionBar>

  <CategoryPicker
    bind:open={pickerOpen}
    title={manga?.inLibrary ? 'Edit categories' : 'Add to library'}
    action={manga?.inLibrary ? 'Save' : 'Add'}
    initial={manga?.categoryIds ?? []}
    onsave={(cats) => {
      if (manga?.inLibrary) {
        manga = { ...manga, categoryIds: cats };
        void api.setMangaCategories([id], cats).then(() => library.load());
      } else void setFavorite(true, cats);
    }}
  />
  {#if account.active && manga}
    <RecommendSheet bind:open={recommendOpen} owner="manga" {id} title={libraryTitle(manga.title, 'manga')} />
  {/if}
{/if}

<style>
  .tracking-chips {
    margin-top: 12px;
  }
  .missing {
    padding: calc(var(--layout-titlebar) + 48px) var(--page-x);
  }
  .head {
    position: relative;
    padding: calc(var(--layout-titlebar) + 28px) var(--page-x) 36px;
    overflow: hidden;
    isolation: isolate;
  }
  .backdrop {
    position: absolute;
    inset: 0;
    z-index: -2;
    opacity: 0.6;
  }
  .head::after {
    content: '';
    position: absolute;
    inset: 0;
    z-index: -1;
    background: linear-gradient(
      180deg,
      color-mix(in srgb, var(--color-bg) 35%, transparent),
      var(--color-bg) 92%
    );
  }
  .inner {
    display: grid;
    grid-template-columns: clamp(180px, 18vw, 250px) 1fr;
    gap: clamp(24px, 3vw, 44px);
    align-items: end;
    max-width: var(--layout-contentMax);
    margin: 0 auto;
  }
  .cover {
    border-radius: var(--radius-md);
    box-shadow:
      0 30px 60px -24px rgb(0 0 0 / 0.5),
      0 0 0 0.5px var(--color-hairline);
    animation: yorin-fade-up 0.6s var(--ease-spring) both;
  }
  .info {
    display: flex;
    flex-direction: column;
    gap: 8px;
    max-width: 760px;
    animation: yorin-fade-up 0.6s 60ms var(--ease-out) both;
  }
  .eyebrow {
    display: flex;
    align-items: center;
    gap: 6px;
    font-size: 12px;
    font-weight: 700;
    letter-spacing: 0.08em;
    text-transform: uppercase;
    color: var(--mode-accent, var(--color-accent-text));
  }
  .info :global(.meta) {
    color: var(--color-text-2);
  }
  /* The other name (the original while English titles are on). */
  .alt-title {
    margin: -2px 0 2px;
    font-size: 15px;
    color: var(--color-text-2);
  }
  .synopsis {
    font-size: 15px;
    line-height: 1.55;
    max-width: 640px;
    margin-top: 4px;
  }
  .more,
  .link {
    align-self: flex-start;
    border: none;
    background: none;
    padding: 0;
    color: var(--color-accent-text);
    font-weight: 600;
    font-size: 13px;
  }
  .more {
    margin-top: -4px;
  }
  .chips {
    display: flex;
    gap: 6px;
    flex-wrap: wrap;
    margin: 4px 0 6px;
  }
  .actions {
    display: flex;
    align-items: center;
    gap: 10px;
    flex-wrap: wrap;
    margin-top: 6px;
  }
  .actions :global(.spinning .yorin-icon) {
    animation: spin 0.9s linear infinite;
  }
  @keyframes spin {
    to {
      transform: rotate(360deg);
    }
  }
  .body {
    padding: 0 var(--page-x) 96px;
    max-width: var(--layout-contentMax);
    margin: 0 auto;
    display: flex;
    flex-direction: column;
    gap: 18px;
  }
  .bar {
    position: relative;
  }
  .tools {
    position: absolute;
    right: 0;
    top: -4px;
    display: flex;
    align-items: center;
    gap: 4px;
  }
  .filter {
    width: 220px;
  }
  .sk {
    display: grid;
    grid-template-columns: repeat(auto-fill, minmax(420px, 1fr));
    gap: 8px 24px;
  }
  .none {
    padding: 24px 0;
  }
  .ch {
    display: flex;
    align-items: center;
    gap: 16px;
    height: 58px;
    padding: 0 14px;
    border: none;
    border-radius: 12px;
    background: none;
    text-align: left;
    min-width: 0;
    transition: background var(--dur-fast);
  }
  .ch:hover {
    background: var(--color-hover);
  }
  .ch.sel {
    background: color-mix(in srgb, var(--mode-accent, var(--color-primary)) 14%, transparent);
  }
  .num {
    width: 36px;
    flex: none;
    font-size: 15px;
    font-weight: 700;
    color: var(--color-text-2);
    text-align: right;
  }
  .tick {
    width: 22px;
    height: 22px;
    margin: 0 7px;
    flex: none;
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
  .ch-main {
    flex: 1;
    min-width: 0;
    display: flex;
    flex-direction: column;
  }
  .ch-name {
    font-weight: 600;
    font-size: 14px;
    white-space: nowrap;
    overflow: hidden;
    text-overflow: ellipsis;
  }
  .ch-sub {
    font-size: 12px;
    color: var(--color-text-2);
    white-space: nowrap;
    overflow: hidden;
    text-overflow: ellipsis;
  }
  .dot {
    margin: 0 5px;
    opacity: 0.6;
  }
  .prog {
    color: var(--mode-accent, var(--color-accent-text));
    font-weight: 600;
  }
  .read .ch-name,
  .read .num {
    color: var(--color-text-3);
    font-weight: 500;
  }
  .bm {
    color: var(--mode-accent, var(--color-accent-text));
    display: grid;
  }
  .next {
    height: 22px;
    padding: 0 9px;
    border-radius: 11px;
    background: color-mix(in srgb, var(--mode-accent, var(--color-primary)) 18%, transparent);
    color: var(--mode-accent, var(--color-accent-text));
    font-size: 11.5px;
    font-weight: 700;
    line-height: 22px;
  }
  .details {
    display: grid;
    grid-template-columns: repeat(auto-fill, minmax(220px, 1fr));
    gap: 12px;
    margin: 0;
  }
  .details div {
    padding: 14px 16px;
    border-radius: var(--radius-lg);
    background: var(--color-card);
  }
  dt {
    font-size: 12px;
    color: var(--color-text-2);
  }
  dd {
    margin: 2px 0 0;
    font-weight: 600;
  }
  .desc {
    display: flex;
    flex-direction: column;
    gap: 8px;
    max-width: 760px;
  }
  .desc p {
    font-size: 15px;
    line-height: 1.6;
    user-select: text;
  }
  .rel {
    display: flex;
    flex-direction: column;
    gap: 32px;
  }
  .rel section {
    display: flex;
    flex-direction: column;
    gap: 14px;
  }
  .grid {
    display: grid;
    grid-template-columns: repeat(auto-fill, minmax(150px, 1fr));
    gap: 24px 20px;
  }
  .chwrap {
    display: flex;
    align-items: center;
    gap: 2px;
    min-width: 0;
  }
  .chwrap .ch {
    flex: 1;
    min-width: 0;
  }
</style>
