<script lang="ts">
  import { api, challengeOf, errorText } from '$lib/api';
  import type { MangaCard as Card, SourceInfo } from '$lib/api/types';
  import Chip from '$lib/ds/components/Chip.svelte';
  import EmptyState from '$lib/ds/components/EmptyState.svelte';
  import SearchField from '$lib/ds/components/SearchField.svelte';
  import Skeleton from '$lib/ds/components/Skeleton.svelte';
  import { gridNav } from '$lib/ds/components/gridnav';
  import Page from '$lib/components/Page.svelte';
  import ChallengeBanner from '$lib/manga/ChallengeBanner.svelte';
  import MangaCard from '$lib/manga/MangaCard.svelte';
  import SourceIcon from '$lib/manga/SourceIcon.svelte';
  import { inSearchOrder } from '$lib/manga/library';
  import { library, mangaHref, sources } from '$lib/manga/stores.svelte';
  import { mediaApi, type MediaMode } from '$lib/media';
  import { cardHref, interceptOpen } from '$lib/media/open';
  import type { MediaHomeRow } from '$lib/media/types';
  import { settings } from '$lib/settings/settings.svelte';

  /**
   * Search. Manga: your library first (FTS, instant), then every installed source in its own row as results
   * arrive. Anime and Movies & TV ask every enabled media source / Stremio catalog once typing pauses (600 ms),
   * one row per provider.
   */
  // Discover opens anime and manga cards here with `?q=`.
  let query = $state(new URLSearchParams(location.search).get('q') ?? '');
  const manga = $derived(settings.value.mode === 'manga');

  // ── Manga ──
  type Row = { source: SourceInfo; state: 'loading' | 'done' | 'error'; items: Card[]; error: unknown };
  let libIds = $state<number[]>([]);
  let rows = $state<Row[]>([]);
  let generation = 0;
  const q = $derived(query.trim());
  const libHits = $derived(inSearchOrder(library.entries, libIds).slice(0, 12));
  const recent = ['lantern', 'tea house', 'detective', 'Aoi Tsukimura'];

  $effect(() => {
    if (!manga) return;
    const term = q;
    if (!term) {
      libIds = [];
      rows = [];
      generation++;
      return;
    }
    const lib = setTimeout(() => {
      void api.searchLibrary(term).then((ids) => term === q && (libIds = ids));
    }, 80);
    const src = setTimeout(() => void searchSources(term), 450);
    return () => {
      clearTimeout(lib);
      clearTimeout(src);
    };
  });

  async function searchSources(term: string) {
    const gen = ++generation;
    const list = (sources.loaded ? sources.list : await sources.load()).filter((s) => !s.isLocal);
    if (gen !== generation) return;
    rows = list.map((source) => ({ source, state: 'loading', items: [], error: null }));
    await Promise.all(list.map((s, i) => runOne(s, i, term, gen)));
  }

  async function runOne(s: SourceInfo, i: number, term: string, gen: number) {
    try {
      const res = await api.search(s.id, 1, term, null);
      if (gen !== generation) return;
      rows[i] = { source: s, state: 'done', items: res.mangas.slice(0, 18), error: null };
    } catch (e) {
      if (gen !== generation) return;
      rows[i] = { source: s, state: 'error', items: [], error: e };
    }
  }

  // Sources with results first, then the ones still searching, then empty and failed.
  const ordered = $derived(
    [...rows.entries()].sort(([ai, a], [bi, b]) => {
      const rank = (r: Row) => (r.items.length ? 0 : r.state === 'loading' ? 1 : r.state === 'error' ? 3 : 2);
      return rank(a) - rank(b) || ai - bi;
    }),
  );

  // ── Anime / Movies & TV ──
  let mediaRows = $state<MediaHomeRow[] | null>(null);
  let mediaError = $state<string | null>(null);
  $effect(() => {
    if (manga) return;
    const term = q;
    const mode = settings.value.mode as MediaMode;
    mediaRows = null;
    mediaError = null;
    if (!term) return;
    let gone = false;
    const t = setTimeout(() => {
      mediaApi
        .searchAll(mode, term)
        .then((r) => !gone && (mediaRows = r))
        .catch((e) => !gone && ((mediaError = errorText(e)), (mediaRows = [])));
    }, 600);
    return () => {
      gone = true;
      clearTimeout(t);
    };
  });
</script>

<Page title="Search" width="wide">
  <div class="top">
    <div class="field">
      <SearchField
        bind:value={query}
        size="lg"
        placeholder={manga
          ? 'Titles in your library and every source…'
          : settings.value.mode === 'anime'
            ? 'Search anime'
            : 'Search movies and shows'}
        autofocus
      />
    </div>
  </div>

  {#if !q}
    {#if manga}
      <section class="block">
        <h2 class="t-overline">Try</h2>
        <div class="chips">
          {#each recent as r (r)}<Chip icon="search" onclick={() => (query = r)}>{r}</Chip>{/each}
        </div>
      </section>
    {/if}
    <EmptyState
      icon="search"
      title={manga ? 'Search your library and sources' : 'Search your sources'}
      message={manga
        ? 'Library matches show at once. Each installed source answers in its own row.'
        : 'Every enabled source and add-on catalog answers in its own row.'}
    />
  {:else if manga}
    <section class="block">
      <h2 class="t-headline">In your library <span class="t-2 n">{libHits.length}</span></h2>
      {#if libHits.length}
        <div class="grid" use:gridNav>
          {#each libHits as e (e.id)}
            <MangaCard
              id={e.id}
              title={e.title}
              thumbnailUrl={e.thumbnailUrl}
              href={mangaHref(e.id)}
              unread={e.unread}
              subtitle={e.author ?? e.sourceName}
            />
          {/each}
        </div>
      {:else}
        <p class="t-2">No titles in your library match “{q}”.</p>
      {/if}
    </section>
    {#each ordered as [i, r] (r.source.id)}
      {@const ch = challengeOf(r.error)}
      <section class="block">
        <h2 class="t-headline src">
          <SourceIcon src={r.source.iconUrl} name={r.source.name} size={22} />
          <a href="/sources/{r.source.id}">{r.source.name}</a>
          <span class="t-3 n">
            {r.state === 'loading'
              ? 'searching…'
              : r.state === 'error'
                ? ch
                  ? 'needs a check'
                  : 'failed'
                : r.items.length
                  ? `${r.items.length}${r.items.length >= 18 ? '+' : ''}`
                  : 'no results'}
          </span>
        </h2>
        {#if r.state === 'loading'}
          <div class="shelf">
            {#each Array.from({ length: 7 }, (_, k) => k) as k (k)}
              <div class="skc">
                <Skeleton ratio="2 / 3" radius="var(--radius-md)" /><Skeleton width="80%" />
              </div>
            {/each}
          </div>
        {:else if ch}
          <ChallengeBanner
            host={ch.host}
            url={ch.url}
            onresolved={() => void runOne(r.source, i, q, generation)}
          />
        {:else if r.state === 'error'}
          <p class="t-2 err">{errorText(r.error)}</p>
        {:else if r.items.length}
          <div class="shelf" use:gridNav>
            {#each r.items as m (m.id)}
              <MangaCard
                id={m.id}
                title={m.title}
                thumbnailUrl={m.thumbnailUrl}
                href={mangaHref(m.id)}
                inLibrary={m.inLibrary}
              />
            {/each}
          </div>
        {/if}
      </section>
    {/each}
  {:else if mediaRows === null}
    <div class="shelf">
      {#each Array.from({ length: 7 }, (_, k) => k) as k (k)}
        <div class="skc"><Skeleton ratio="2 / 3" radius="var(--radius-md)" /><Skeleton width="80%" /></div>
      {/each}
    </div>
  {:else if mediaError}
    <p class="t-2 err">{mediaError}</p>
  {:else if mediaRows.length === 0}
    <EmptyState icon="search" title="Nothing found" message="No source or catalog has “{q}”." />
  {:else}
    {#each mediaRows as row (row.id)}
      <section class="block">
        <h2 class="t-headline">{row.title} <span class="t-3 n">{row.caption ?? ''}</span></h2>
        <div class="shelf" use:gridNav>
          {#each row.items as c (c.provider + c.url)}
            <div onclickcapture={interceptOpen(c)} role="presentation">
              <MangaCard
                id={c.url}
                title={c.title}
                thumbnailUrl={c.thumbnailUrl}
                href={cardHref(c)}
                subtitle={c.caption ?? undefined}
                inLibrary={c.inLibrary}
              />
            </div>
          {/each}
        </div>
      </section>
    {/each}
  {/if}
</Page>

<style>
  .top {
    display: flex;
    gap: 16px;
    align-items: center;
  }
  .field {
    flex: 1;
    max-width: 720px;
  }
  .block {
    display: flex;
    flex-direction: column;
    gap: 14px;
  }
  .chips {
    display: flex;
    gap: 8px;
    flex-wrap: wrap;
  }
  .n {
    font-weight: 500;
    font-size: 14px;
    margin-left: 4px;
  }
  .src {
    display: flex;
    align-items: center;
    gap: 9px;
  }
  .src a:hover {
    text-decoration: underline;
  }
  .grid {
    display: grid;
    grid-template-columns: repeat(auto-fill, minmax(150px, 1fr));
    gap: 24px 20px;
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
  .err {
    font-size: 13.5px;
  }
</style>
