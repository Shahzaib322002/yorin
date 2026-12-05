<script lang="ts">
  import { goto } from '$app/navigation';
  import { page } from '$app/state';
  import { untrack } from 'svelte';
  import { challengeOf, errorText } from '$lib/api';
  import Chip from '$lib/ds/components/Chip.svelte';
  import EmptyState from '$lib/ds/components/EmptyState.svelte';
  import SearchField from '$lib/ds/components/SearchField.svelte';
  import Skeleton from '$lib/ds/components/Skeleton.svelte';
  import Toggle from '$lib/ds/components/Toggle.svelte';
  import { gridNav } from '$lib/ds/components/gridnav';
  import Page from '$lib/components/Page.svelte';
  import Shelf from '$lib/components/Shelf.svelte';
  import ChallengeBanner from '$lib/manga/ChallengeBanner.svelte';
  import MangaCard from '$lib/manga/MangaCard.svelte';
  import SourceIcon from '$lib/manga/SourceIcon.svelte';
  import { mangaHref } from '$lib/manga/stores.svelte';
  import HitCard from '$lib/search/HitCard.svelte';
  import SearchHistory from '$lib/search/SearchHistory.svelte';
  import { parseScope, scopeTypes, searchTypes, type SearchSection } from '$lib/search/grouping';
  import { globalSearch, type SourceRow } from '$lib/search/store.svelte';
  import { parsePopular, popularFor, popularKinds, type PopularKind } from '$lib/search/popular';
  import { popular, PopularPager } from '$lib/search/popular.svelte';
  import DiscoverPoster from '$lib/tracking/DiscoverPoster.svelte';
  import { cardHref, interceptOpen } from '$lib/media/open';
  import { modeInfo } from '$lib/nav';
  import { settings } from '$lib/settings/settings.svelte';
  import type { MediaCard as MediaCardT } from '$lib/media/types';
  import type { DiscoverCard } from '$lib/tracking';

  /**
   * Search everything at once, split by type like Stremio: In your library, Movies, TV shows, Anime, Manga —
   * each a row of posters with "See all" (`?type=`). Library matches show at once; every enabled provider and
   * installed manga source answers once typing pauses. Recent searches sit under the empty field, then Popular
   * movies, TV shows and anime (`?popular=` shows one as a paged grid). `?scope=movies|anime|manga` is a section's
   * search: only that section's types, the library included. Without `?scope=` it opens on the section you're in;
   * `scope=all` searches everything.
   */
  type View = 'all' | 'library' | (typeof searchTypes)[number]['id'];
  const views: View[] = ['all', 'library', 'movie', 'tv', 'anime', 'manga'];

  let query = $state(page.url.searchParams.get('q') ?? globalSearch.query);
  const q = $derived(query.trim());
  // No `?scope=` means the section you're in (Manga, Anime, Movies & TV); `scope=all` searches everything.
  const scope = $derived(parseScope(page.url.searchParams.get('scope') ?? (settings.value.mode as string)));
  const inScope = $derived(scopeTypes(scope));
  const view = $derived.by((): View => {
    const t = page.url.searchParams.get('type') as View | null;
    if (!t || !views.includes(t)) return 'all';
    if (t === 'library') return globalSearch.showLibrary ? t : 'all';
    return t === 'all' || inScope[t] ? t : 'all';
  });
  const popularView = $derived(q ? null : parsePopular(page.url.searchParams.get('popular')));
  const popularShown = $derived(popularFor(scope, settings.value.enabledModes));
  $effect(() => {
    if (!q) void popular.load();
  });
  let pager = $state<PopularPager | null>(null);
  $effect(() => {
    const k = popularView;
    if (!k) {
      pager = null;
      return;
    }
    const p = new PopularPager(k);
    pager = p;
    void p.start();
  });
  let sentinel = $state<HTMLDivElement>();
  $effect(() => {
    const el = sentinel;
    const p = pager;
    if (!el || !p) return;
    const io = new IntersectionObserver(
      (entries) => {
        if (entries.some((e) => e.isIntersecting)) void p.more();
      },
      { rootMargin: '600px' },
    );
    io.observe(el);
    return () => io.disconnect();
  });
  const scopeLabel = $derived(scope === 'all' ? null : modeInfo(scope).label);

  // A new `?q=` (Discover, a tracker, the palette's "See all") replaces what is typed.
  $effect(() => {
    const fromUrl = page.url.searchParams.get('q');
    if (fromUrl !== null && fromUrl !== untrack(() => query)) query = fromUrl;
  });

  $effect(() => {
    const term = q;
    const sc = scope;
    void globalSearch.searchLibrary(term, sc);
    const t = setTimeout(() => void globalSearch.run(term, { scope: sc }), term ? 500 : 0);
    return () => clearTimeout(t);
  });

  const sections = $derived(globalSearch.sections(view === 'all' ? 20 : Infinity));
  const shown = $derived(view === 'all' ? sections : sections.filter((s) => s.id === view));
  const counts = $derived(Object.fromEntries(sections.map((s) => [s.id, s.hits.length])));

  function hrefFor(v: View, extra: { popular?: PopularKind; scope?: string } = {}) {
    const sc = extra.scope ?? scope;
    const parts = [
      q && `q=${encodeURIComponent(q)}`,
      v !== 'all' && `type=${v}`,
      extra.popular && `popular=${extra.popular}`,
      `scope=${sc}`,
    ].filter(Boolean);
    return `/search${parts.length ? `?${parts.join('&')}` : ''}`;
  }
  const popularLabel = (k: PopularKind) => popularKinds.find((x) => x.id === k)!.label;

  function pick(text: string) {
    query = text;
    globalSearch.remember(text);
  }

  const remember = () => q && globalSearch.remember(q);

  // Manga sources still answering or failed, for the Manga view (Cloudflare checks need a click).
  const sourceRows = $derived(
    [...globalSearch.sourceRows.entries()].sort(([ai, a], [bi, b]) => {
      const rank = (r: SourceRow) =>
        r.items.length ? 0 : r.state === 'loading' ? 1 : r.state === 'error' ? 3 : 2;
      return rank(a) - rank(b) || ai - bi;
    }),
  );

  const filterLabel = (v: View) =>
    v === 'all' ? 'All' : v === 'library' ? 'In your library' : searchTypes.find((t) => t.id === v)!.label;
</script>

<Page title="Search" width="wide">
  <div class="top">
    <div class="field">
      <SearchField
        bind:value={query}
        size="lg"
        placeholder={scope === 'movies'
          ? 'Movies and TV shows — your library and every catalog'
          : scope === 'anime'
            ? 'Anime — your library and every source'
            : scope === 'manga'
              ? 'Manga — your library and every source'
              : 'Movies, shows, anime and manga — your library and every source'}
        autofocus
        onkeydown={(e) => {
          if (e.key === 'Enter') {
            remember();
            void globalSearch.run(q, { force: true, scope });
          }
        }}
      />
    </div>
  </div>

  {#if scopeLabel}
    <p class="scope t-2">
      Searching {scopeLabel} only.
      <a href={hrefFor(view, { scope: 'all' })}>Search everything</a>
    </p>
  {/if}

  {#if !q && popularView && pager}
    <div class="popular-head">
      <a class="back" href={hrefFor('all')}>‹ Search</a>
      <h2 class="t-title2">{popularLabel(popularView)}</h2>
    </div>
    <div class="grid" use:gridNav>
      {#each pager.items as it, i (i)}
        {@render popularItem(it, true)}
      {/each}
    </div>
    {#if pager.loading}{@render loading()}{/if}
    {#if pager.started && !pager.loading && !pager.items.length}
      <EmptyState
        icon="search"
        title="Nothing here yet"
        message="Your catalogs didn't answer. Try again later."
      />
    {/if}
    {#if pager.started && !pager.done}<div class="sentinel" bind:this={sentinel}></div>{/if}
  {:else if !q}
    <SearchHistory onpick={pick} />
    {#each popularShown as k (k)}
      {@const row = popular.rows[k]}
      {#if row?.items.length}
        <Shelf title={popularLabel(k)} href={hrefFor('all', { popular: k })} linkLabel="Show all">
          {#each row.items as it, i (i)}
            <div class="cell">{@render popularItem(it, false)}</div>
          {/each}
        </Shelf>
      {:else if popular.loading}
        <section class="block">
          <h2 class="t-headline">{popularLabel(k)}</h2>
          {@render loading()}
        </section>
      {/if}
    {/each}
    {#if !popularShown.some((k) => popular.rows[k]?.items.length) && !popular.loading}
      <EmptyState
        icon="search"
        title={scopeLabel ? `Search ${scopeLabel}` : 'Search your library and sources'}
        message={scopeLabel
          ? 'Results come from your library and this section’s sources only.'
          : 'Results come back split by type: movies, TV shows, anime and manga. Your library shows first.'}
      />
    {/if}
  {:else}
    <div class="filters" role="tablist" aria-label="Result type">
      {#each views.filter((v) => v === 'all' || v === 'library' || inScope[v]) as v (v)}
        {#if v === 'all' || counts[v] || view === v}
          <Chip selected={view === v} onclick={() => goto(hrefFor(v), { replaceState: true })}>
            {filterLabel(v)}
            {#if v !== 'all' && counts[v]}<span class="count">{counts[v]}</span>{/if}
          </Chip>
        {/if}
      {/each}
      {#if globalSearch.searching}<span class="busy t-3">Searching {globalSearch.pending} more…</span>{/if}
      <label class="libtoggle t-2" title="Show titles from your library first">
        Library results
        <Toggle
          label="Show library results"
          checked={globalSearch.showLibrary}
          onchange={(on) => globalSearch.setShowLibrary(on)}
        />
      </label>
    </div>

    <div class="results" onclick={remember} role="presentation">
      {#if view === 'all'}
        {#each shown as s (s.id)}
          <Shelf title={s.label} subtitle={String(s.hits.length)} href={hrefFor(s.id)} linkLabel="Show all">
            {#each s.hits as h (h.key)}
              <div class="cell"><HitCard hit={h} /></div>
            {/each}
          </Shelf>
        {:else}
          {#if globalSearch.searching}
            {@render loading()}
          {:else}
            <EmptyState
              icon="search"
              title="Nothing found"
              message="No library title, source or catalog has “{q}”."
            />
          {/if}
        {/each}
        {#if shown.length && globalSearch.searching}{@render loading()}{/if}
      {:else if view === 'manga'}
        {@render mangaView(shown[0])}
      {:else if shown[0]}
        <div class="grid" use:gridNav>
          {#each shown[0].hits as h (h.key)}<HitCard hit={h} />{/each}
        </div>
      {:else if globalSearch.searching}
        {@render loading()}
      {:else}
        <EmptyState
          icon="search"
          title="Nothing found"
          message="No {filterLabel(view).toLowerCase()} match “{q}”."
        />
      {/if}
      {#if globalSearch.mediaError && view !== 'manga'}<p class="t-2 err">{globalSearch.mediaError}</p>{/if}
    </div>
  {/if}
</Page>

{#snippet popularItem(it: MediaCardT | DiscoverCard, wide: boolean)}
  {#if 'provider' in it}
    <div onclickcapture={interceptOpen(it)} role="presentation">
      <MangaCard
        id={`${it.provider}|${it.url}`}
        title={it.title}
        thumbnailUrl={it.thumbnailUrl}
        href={cardHref(it)}
        subtitle={it.caption ?? (it.year ? String(it.year) : undefined)}
        inLibrary={it.inLibrary}
      />
    </div>
  {:else}
    <DiscoverPoster item={it} width={wide ? undefined : 140} />
  {/if}
{/snippet}

{#snippet loading()}
  <div class="shelf">
    {#each Array.from({ length: 7 }, (_, k) => k) as k (k)}
      <div class="skc"><Skeleton ratio="2 / 3" radius="var(--radius-md)" /><Skeleton width="80%" /></div>
    {/each}
  </div>
{/snippet}

{#snippet mangaView(merged: SearchSection | undefined)}
  {#if merged}
    <div class="grid" use:gridNav>
      {#each merged.hits as h (h.key)}<HitCard hit={h} />{/each}
    </div>
  {/if}
  <h2 class="t-headline by">By source</h2>
  {#each sourceRows as [i, r] (r.source.id)}
    {@const ch = challengeOf(r.error)}
    <section class="block">
      <h3 class="t-headline src">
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
                ? `${r.items.length}${r.items.length >= 24 ? '+' : ''}`
                : 'no results'}
        </span>
      </h3>
      {#if r.state === 'loading'}
        {@render loading()}
      {:else if ch}
        <ChallengeBanner host={ch.host} url={ch.url} onresolved={() => globalSearch.retrySource(i)} />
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
  {:else}
    <p class="t-2">No manga sources installed.</p>
  {/each}
{/snippet}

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
  .filters {
    display: flex;
    align-items: center;
    gap: 8px;
    flex-wrap: wrap;
  }
  .count {
    font-size: 11.5px;
    font-weight: 600;
    opacity: 0.7;
    margin-left: 2px;
  }
  .busy {
    font-size: 12.5px;
    margin-left: 6px;
  }
  .libtoggle {
    display: inline-flex;
    align-items: center;
    gap: 9px;
    margin-left: auto;
    font-size: 13px;
    --sw-on: var(--color-primary);
  }
  .results {
    display: flex;
    flex-direction: column;
    gap: 36px;
  }
  .cell {
    width: 140px;
  }
  .block {
    display: flex;
    flex-direction: column;
    gap: 14px;
  }
  .by {
    margin-top: 8px;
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
  .scope {
    margin: -4px 0 0;
    font-size: 13.5px;
  }
  .scope a,
  .back {
    color: var(--color-accent-text);
    font-weight: 600;
  }
  .scope a:hover,
  .back:hover {
    text-decoration: underline;
  }
  .popular-head {
    display: flex;
    flex-direction: column;
    gap: 4px;
  }
  .back {
    font-size: 13px;
  }
  .sentinel {
    height: 1px;
  }
</style>
