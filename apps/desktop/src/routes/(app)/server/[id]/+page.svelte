<script lang="ts">
  import { untrack } from 'svelte';
  import { page } from '$app/state';
  import { errorText } from '$lib/api';
  import Button from '$lib/ds/components/Button.svelte';
  import EmptyState from '$lib/ds/components/EmptyState.svelte';
  import SearchField from '$lib/ds/components/SearchField.svelte';
  import Segmented from '$lib/ds/components/Segmented.svelte';
  import Skeleton from '$lib/ds/components/Skeleton.svelte';
  import { gridNav } from '$lib/ds/components/gridnav';
  import Page from '$lib/components/Page.svelte';
  import MangaCard from '$lib/manga/MangaCard.svelte';
  import type { MenuItem } from '$lib/ds/components/contextmenu.svelte';
  import { mediaApi } from '$lib/media';
  import { cardHref, interceptOpen, openCard } from '$lib/media/open';
  import { serverHealth } from '$lib/media/server-health.svelte';
  import { ui } from '$lib/stores/ui.svelte';
  import { serverLine, serversApi, type MediaServer, type MediaServerHome } from '$lib/media/servers';
  import type { MediaCard } from '$lib/media/types';

  /**
   * One of your own servers (Jellyfin, Emby): Home (Continue watching, Next up, Recently added per library), each
   * library as a poster grid paged 60 at a time, and search. Titles open the normal show page; right-click adds one
   * to the library (or takes it out) without opening it.
   */
  const sourceId = $derived(page.params.id ?? '');
  let server = $state<MediaServer | null>(null);
  let home = $state<MediaServerHome | null>(null);
  let error = $state<string | null>(null);
  let tab = $state('home');

  // A library's grid
  let items = $state<MediaCard[]>([]);
  let total = $state(0);
  let loadingMore = $state(false);
  let gridError = $state<string | null>(null);

  // Search
  let query = $state('');
  let results = $state<MediaCard[] | null>(null);

  $effect(() => {
    const id = sourceId;
    server = null;
    home = null;
    error = null;
    tab = 'home';
    void serversApi.list().then((list) => (server = list.find((s) => s.sourceId === id) ?? null));
    serversApi
      .home(id)
      .then((h) => {
        home = h;
        serverHealth.report(id, true);
      })
      .catch((e) => {
        error = errorText(e);
        serverHealth.failed(id, e);
      });
  });

  /** Add to library (or remove) from the card: the title is stored first when it has no row yet. */
  async function setInLibrary(c: MediaCard, on: boolean) {
    try {
      const id = c.mediaId ?? (await mediaApi.open(c));
      await mediaApi.setFavorite(id, on, []);
      c.mediaId = id;
      c.inLibrary = on;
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

  async function loadPage(reset: boolean) {
    const library = tab;
    if (library === 'home' || loadingMore) return;
    loadingMore = true;
    gridError = null;
    try {
      const p = await serversApi.library(sourceId, library, reset ? 0 : items.length);
      if (library !== tab) return;
      items = reset ? p.items : [...items, ...p.items.filter((c) => !items.some((x) => x.url === c.url))];
      total = p.total;
    } catch (e) {
      gridError = errorText(e);
    } finally {
      loadingMore = false;
    }
  }

  // A new library starts over (untracked: the loader reads and writes the grid's own state).
  $effect(() => {
    if (tab === 'home') return;
    untrack(() => {
      items = [];
      total = 0;
      void loadPage(true);
    });
  });

  $effect(() => {
    const q = query.trim();
    const provider = server?.provider ?? `jellyfin:${sourceId}`;
    if (!q) {
      results = null;
      return;
    }
    let gone = false;
    const t = setTimeout(() => {
      serversApi
        .search(provider, q)
        .then((r) => !gone && (results = r))
        .catch(() => !gone && (results = []));
    }, 400);
    return () => {
      gone = true;
      clearTimeout(t);
    };
  });

  const tabs = $derived([
    { value: 'home', label: 'Home' },
    ...(home?.libraries ?? []).map((l) => ({ value: l.id, label: l.name })),
  ]);
</script>

{#snippet card(c: MediaCard)}
  <div onclickcapture={interceptOpen(c)} role="presentation">
    <MangaCard
      id={c.url}
      title={c.title}
      thumbnailUrl={c.thumbnailUrl}
      href={cardHref(c)}
      subtitle={c.caption ?? (c.year ? String(c.year) : undefined)}
      inLibrary={c.inLibrary}
      menu={menuOf(c)}
    />
  </div>
{/snippet}

<Page
  title={server?.name ?? 'Server'}
  eyebrow={server?.kindName ?? 'Media server'}
  subtitle={server ? serverLine(server) : undefined}
  width="wide"
>
  {#snippet actions()}
    {#if tabs.length > 1 && !query.trim()}
      <Segmented label="Library" bind:value={tab} options={tabs} />
    {/if}
  {/snippet}

  <div class="field">
    <SearchField bind:value={query} placeholder="Search {server?.name ?? 'this server'}" />
  </div>

  {#if query.trim()}
    {#if results === null}
      <div class="grid">
        {#each Array.from({ length: 6 }, (_, k) => k) as k (k)}
          <div class="skc"><Skeleton ratio="2 / 3" radius="var(--radius-md)" /><Skeleton width="80%" /></div>
        {/each}
      </div>
    {:else if results.length}
      <div class="grid" use:gridNav>
        {#each results as c (c.url)}{@render card(c)}{/each}
      </div>
    {:else}
      <EmptyState
        icon="search"
        title="Nothing found"
        message="This server has nothing called “{query.trim()}”."
      />
    {/if}
  {:else if error}
    <EmptyState icon="alert" title="Couldn't reach the server" message={error} />
  {:else if !home}
    {#each [0, 1] as i (i)}
      <section class="block">
        <Skeleton width="30%" />
        <div class="shelf">
          {#each Array.from({ length: 7 }, (_, k) => k) as k (k)}
            <div class="skc">
              <Skeleton ratio="2 / 3" radius="var(--radius-md)" /><Skeleton width="80%" />
            </div>
          {/each}
        </div>
      </section>
    {/each}
  {:else if tab === 'home'}
    {#each home.rows as row (row.id)}
      <section class="block">
        <h2 class="t-headline">{row.title}</h2>
        <div class="shelf" use:gridNav>
          {#each row.items as c (c.url)}{@render card(c)}{/each}
        </div>
      </section>
    {:else}
      <EmptyState
        icon="film"
        title="Nothing here yet"
        message="Your server has no movies or shows this account can see."
      />
    {/each}
  {:else}
    {#if gridError && !items.length}
      <EmptyState icon="alert" title="Couldn't load this library" message={gridError} />
    {:else}
      <div class="grid" use:gridNav>
        {#each items as c (c.url)}{@render card(c)}{/each}
        {#if loadingMore && !items.length}
          {#each Array.from({ length: 12 }, (_, k) => k) as k (k)}
            <div class="skc">
              <Skeleton ratio="2 / 3" radius="var(--radius-md)" /><Skeleton width="80%" />
            </div>
          {/each}
        {/if}
      </div>
      {#if items.length < total}
        <div class="more">
          <Button loading={loadingMore} onclick={() => void loadPage(false)}>
            Load more · {items.length} of {total}
          </Button>
        </div>
      {/if}
    {/if}
  {/if}
</Page>

<style>
  .field {
    max-width: 520px;
  }
  .block {
    display: flex;
    flex-direction: column;
    gap: 14px;
  }
  .grid {
    display: grid;
    grid-template-columns: repeat(auto-fill, minmax(140px, 1fr));
    gap: 24px 18px;
  }
  .shelf {
    display: grid;
    grid-auto-flow: column;
    grid-auto-columns: 140px;
    gap: 18px;
    overflow-x: auto;
    padding: 6px 4px 12px;
    margin: -6px -4px 0;
    scrollbar-width: thin;
  }
  .skc {
    display: flex;
    flex-direction: column;
    gap: 8px;
  }
  .more {
    display: flex;
    justify-content: center;
    padding: 8px 0 24px;
  }
</style>
