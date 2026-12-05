<script lang="ts">
  import { untrack } from 'svelte';
  import { goto } from '$app/navigation';
  import { errorText } from '$lib/api';
  import Button from '$lib/ds/components/Button.svelte';
  import Chip from '$lib/ds/components/Chip.svelte';
  import EmptyState from '$lib/ds/components/EmptyState.svelte';
  import Icon from '$lib/ds/components/Icon.svelte';
  import Skeleton from '$lib/ds/components/Skeleton.svelte';
  import type { MenuItem } from '$lib/ds/components/contextmenu.svelte';
  import { gridNav } from '$lib/ds/components/gridnav';
  import MangaCard from '$lib/manga/MangaCard.svelte';
  import { mediaHref } from './format';
  import { mediaApi } from './index';
  import {
    itemsForSection,
    librariesForSection,
    libraryKindOf,
    markSaved,
    type LibraryServer,
    type LibrarySection,
    type ServerLibraryInfo,
  } from './library-sources';
  import { cardHref, interceptOpen, openCard } from './open';
  import { serverHealth } from './server-health.svelte';
  import { serverHref, serversApi } from './servers';
  import { shareHref, sharesApi, type MediaShareEntry } from './shares';
  import type { MediaCard } from './types';
  import { ui } from '$lib/stores/ui.svelte';

  /**
   * A server chip in the Library (`docs/MEDIA_SERVERS.md` › Your servers in Library): the server's own library for
   * the section, not only the titles saved from it. Jellyfin / Emby: the libraries that fit the section
   * (`librariesForSection`), a poster grid paged 60 at a time as you scroll, titles already in Yorin marked "In
   * library". A shared folder: its top folder. When it can't load: why, and "Open <server>".
   */
  let {
    server,
    section,
    saved,
    cover = 136,
    onsignin,
  }: {
    server: LibraryServer;
    section: LibrarySection;
    /** Ids of the titles in this section's Yorin library. */
    saved: number[];
    cover?: number;
    onsignin: (s: LibraryServer) => void;
  } = $props();

  type Lib = ServerLibraryInfo & { items: MediaCard[]; total: number };

  let libs = $state<Lib[] | null>(null);
  let files = $state<MediaShareEntry[] | null>(null);
  let error = $state<string | null>(null);
  let current = $state<string | null>(null);
  let loadingMore = $state(false);
  let sentinel = $state<HTMLElement>();

  const href = $derived(server.share ? shareHref(server) : serverHref(server));

  $effect(() => {
    const s = server;
    libs = null;
    files = null;
    error = null;
    current = null;
    if (!s.signedIn) return;
    let gone = false;
    const fail = (e: unknown) => {
      serverHealth.failed(s.sourceId, e);
      if (!gone) error = errorText(e);
    };
    if (s.share) {
      sharesApi
        .folder(s.sourceId, '/')
        .then((list) => {
          serverHealth.report(s.sourceId, true);
          if (!gone) files = list;
        })
        .catch(fail);
    } else {
      // The libraries, then each one's first page: what it holds decides whether the section shows it.
      serversApi
        .home(s.sourceId)
        .then((home) =>
          Promise.all(
            home.libraries.map(async (l): Promise<Lib> => {
              const p = await serversApi.library(s.sourceId, l.id, 0);
              return { ...l, kind: libraryKindOf(p.items), items: p.items, total: p.total };
            }),
          ),
        )
        .then((all) => {
          serverHealth.report(s.sourceId, true);
          if (!gone) libs = all;
        })
        .catch(fail);
    }
    return () => {
      gone = true;
    };
  });

  const shownLibs = $derived(libs ? librariesForSection(libs, section) : []);
  const lib = $derived(shownLibs.find((l) => l.id === current) ?? shownLibs[0]);
  const cards = $derived(lib ? markSaved(itemsForSection(lib.items, section, lib.name), saved) : []);
  const savedSet = $derived(new Set(saved));

  async function more() {
    const l = lib;
    if (!l || loadingMore || l.items.length >= l.total) return;
    loadingMore = true;
    try {
      const p = await serversApi.library(server.sourceId, l.id, l.items.length);
      const fresh = p.items.filter((c) => !l.items.some((x) => x.url === c.url));
      l.items = [...l.items, ...fresh];
      // A page that adds nothing new ends the list.
      l.total = fresh.length ? p.total : l.items.length;
    } catch (e) {
      ui.toast({ title: `Couldn't load more from ${server.name}`, detail: errorText(e), tone: 'danger' });
    } finally {
      loadingMore = false;
    }
  }

  // Lazy paging: the next page loads when the end of the grid scrolls into view.
  $effect(() => {
    const el = sentinel;
    if (!el || typeof IntersectionObserver === 'undefined') return;
    const io = new IntersectionObserver((e) => {
      if (e.some((x) => x.isIntersecting)) untrack(() => void more());
    });
    io.observe(el);
    return () => io.disconnect();
  });

  async function setInLibrary(c: MediaCard, on: boolean) {
    try {
      const id = c.mediaId ?? (await mediaApi.open(c));
      await mediaApi.setFavorite(id, on, []);
      for (const l of libs ?? [])
        l.items = l.items.map((x) => (x.url === c.url ? { ...x, mediaId: id, inLibrary: on } : x));
      ui.toast({ title: on ? `Added ${c.title} to your library` : `Removed ${c.title}`, tone: 'success' });
    } catch (e) {
      ui.toast({ title: 'Could not update the library', detail: errorText(e), tone: 'danger' });
    }
  }

  const menuOf = (c: MediaCard) => (): MenuItem[] => [
    { label: 'Open', icon: 'forward', run: () => void openCard(c) },
    c.inLibrary
      ? { label: 'Remove from library', icon: 'trash', run: () => void setInLibrary(c, false) }
      : { label: 'Add to library', icon: 'library', run: () => void setInLibrary(c, true) },
  ];

  async function openFile(e: MediaShareEntry) {
    try {
      const id =
        e.mediaId ??
        (await mediaApi.open({
          provider: `share:${server.sourceId}`,
          url: e.path,
          title: e.title,
          kind: 'movie',
          thumbnailUrl: null,
        }));
      await goto(mediaHref('movie', id));
    } catch (err) {
      ui.toast({ title: "Couldn't open this file", detail: errorText(err), tone: 'danger' });
    }
  }
</script>

{#snippet openServer()}
  <Button variant="primary" icon="forward" onclick={() => goto(href)}>Open {server.name}</Button>
{/snippet}

{#if !server.signedIn}
  <EmptyState
    icon="server"
    title="Sign in to {server.name}"
    message="This device has no sign-in for it any more. Sign in again to see its library here."
  >
    {#snippet actions()}
      <Button variant="primary" onclick={() => onsignin(server)}>Sign in</Button>
    {/snippet}
  </EmptyState>
{:else if error}
  <EmptyState icon="alert" title="Couldn't load {server.name}" message={error}>
    {#snippet actions()}{@render openServer()}{/snippet}
  </EmptyState>
{:else if server.share}
  {#if !files}
    <div class="list">
      {#each [0, 1, 2] as i (i)}<div class="row"><Skeleton width="50%" /></div>{/each}
    </div>
  {:else if !files.length}
    <EmptyState
      icon="folder"
      title="{server.name} is empty"
      message="This shared folder has no folders or videos."
    >
      {#snippet actions()}{@render openServer()}{/snippet}
    </EmptyState>
  {:else}
    <div class="list" use:gridNav>
      {#each files as e (e.path)}
        {#if e.folder}
          <a class="row" href={shareHref(server, e.path)} data-grid-item>
            <Icon name="folder" size={18} />
            <span class="name">{e.name}</span>
            <Icon name="forward" size={16} class="chev" />
          </a>
        {:else}
          <button type="button" class="row" data-grid-item onclick={() => void openFile(e)}>
            <Icon name="film" size={18} />
            <span class="name">{e.title}</span>
            {#if e.mediaId != null && savedSet.has(e.mediaId)}<span class="tag">In library</span>{/if}
            <Icon name="forward" size={16} class="chev" />
          </button>
        {/if}
      {/each}
    </div>
  {/if}
{:else if !libs}
  <div class="grid" style:--cover="{cover}px">
    {#each [0, 1, 2, 3, 4, 5] as i (i)}<Skeleton ratio="2 / 3" radius="var(--radius-md)" />{/each}
  </div>
{:else if !lib}
  <EmptyState
    icon="popcorn"
    title="Nothing for this section on {server.name}"
    message={section.mode === 'anime'
      ? 'This server has no anime or show library this account can see.'
      : 'This server has no movie or show library this account can see.'}
  >
    {#snippet actions()}{@render openServer()}{/snippet}
  </EmptyState>
{:else}
  {#if shownLibs.length > 1}
    <div class="libs" role="group" aria-label="{server.name} libraries">
      {#each shownLibs as l (l.id)}
        <Chip selected={l.id === lib.id} onclick={() => (current = l.id)}>{l.name}</Chip>
      {/each}
    </div>
  {/if}
  {#if !cards.length && lib.items.length >= lib.total}
    <EmptyState icon="popcorn" title="Nothing here" message="{lib.name} has nothing for this section.">
      {#snippet actions()}{@render openServer()}{/snippet}
    </EmptyState>
  {:else}
    <div class="grid" use:gridNav style:--cover="{cover}px">
      {#each cards as c (c.url)}
        <div onclickcapture={interceptOpen(c)} role="presentation">
          <MangaCard
            id={c.url}
            title={c.title}
            thumbnailUrl={c.thumbnailUrl}
            href={cardHref(c)}
            subtitle={c.inLibrary ? 'In library' : (c.caption ?? (c.year ? String(c.year) : undefined))}
            inLibrary={c.inLibrary}
            menu={menuOf(c)}
          />
        </div>
      {/each}
    </div>
    {#if lib.items.length < lib.total}
      <div class="more" bind:this={sentinel}>
        <Button loading={loadingMore} onclick={() => void more()}>
          Load more · {lib.items.length} of {lib.total}
        </Button>
      </div>
    {/if}
  {/if}
{/if}

<style>
  .libs {
    display: flex;
    flex-wrap: wrap;
    gap: 8px;
  }
  .grid {
    display: grid;
    grid-template-columns: repeat(auto-fill, minmax(var(--cover), 1fr));
    gap: 28px 22px;
  }
  .more {
    display: flex;
    justify-content: center;
    padding: 8px 0 24px;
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
    display: flex;
    align-items: center;
    gap: 12px;
    min-height: 48px;
    padding: 10px 16px;
    border: none;
    border-bottom: 0.5px solid var(--color-separator);
    background: none;
    color: var(--color-text-2);
    font: inherit;
    text-align: left;
    cursor: pointer;
    transition: background var(--dur-fast);
  }
  .row:last-child {
    border-bottom: none;
  }
  .row:hover {
    background: var(--color-hover);
  }
  .name {
    flex: 1;
    min-width: 0;
    color: var(--color-text);
    font-weight: 600;
    white-space: nowrap;
    overflow: hidden;
    text-overflow: ellipsis;
  }
  .tag {
    height: 18px;
    padding: 0 6px;
    border-radius: 5px;
    font-size: 10.5px;
    font-weight: 700;
    line-height: 18px;
    background: color-mix(in srgb, var(--mode-accent) 16%, transparent);
    color: var(--mode-accent);
  }
  .row :global(.chev) {
    color: var(--color-text-3);
  }
</style>
