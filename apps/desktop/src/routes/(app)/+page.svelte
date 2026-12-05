<script lang="ts">
  import { goto } from '$app/navigation';
  import { api } from '$lib/api';
  import type { HistoryEntry } from '$lib/api/types';
  import Poster from '$lib/ds/components/Poster.svelte';
  import Button from '$lib/ds/components/Button.svelte';
  import Icon from '$lib/ds/components/Icon.svelte';
  import Shelf from '$lib/components/Shelf.svelte';
  import { readerHref, mangaHref } from '$lib/manga/stores.svelte';
  import ContinueStill from '$lib/media/ContinueStill.svelte';
  import { mediaApi } from '$lib/media';
  import { mediaHref, pressHref } from '$lib/media/format';
  import type { ContinueItem } from '$lib/media/types';
  import { modeInfo } from '$lib/nav';
  import { settings } from '$lib/settings/settings.svelte';
  import { ui } from '$lib/stores/ui.svelte';
  import DiscoverPoster from '$lib/tracking/DiscoverPoster.svelte';
  import { openDiscover, startOfToday } from '$lib/tracking/open';
  import { displayTitle, libraryTitle } from '$lib/tracking/titles';
  import { trackingApi, type AiringSlot, type DiscoverCard } from '$lib/tracking';

  /**
   * Home: Continue across every enabled mode (manga chapters, episodes and movies interleaved by recency), airing
   * today for anime, "Because you…" and trending in the current mode. The hero is the most recent item.
   */
  type Item =
    { type: 'manga'; at: number; entry: HistoryEntry } | { type: 'media'; at: number; entry: ContinueItem };

  const mode = $derived(settings.value.mode);
  const info = $derived(modeInfo(mode));
  const enabled = $derived(settings.value.enabledModes);

  let manga = $state<HistoryEntry[]>([]);
  let anime = $state<ContinueItem[]>([]);
  let video = $state<ContinueItem[]>([]);
  let airing = $state<AiringSlot[]>([]);
  let because = $state<DiscoverCard[]>([]);
  let trending = $state<DiscoverCard[]>([]);

  const load = async () => {
    const [h, a, v] = await Promise.all([
      api.history(30, 0, '').catch(() => [] as HistoryEntry[]),
      mediaApi.continueWatching('anime', 20).catch(() => [] as ContinueItem[]),
      mediaApi.continueWatching('movies', 20).catch(() => [] as ContinueItem[]),
    ]);
    // One entry per manga: the history is per chapter.
    manga = h.filter((e, i) => h.findIndex((x) => x.mangaId === e.mangaId) === i);
    anime = a;
    video = v;
  };

  $effect(() => {
    void load();
    const offs = [api.onLibraryChanged(() => void load()), mediaApi.onLibraryChanged(() => void load())];
    return () => offs.forEach((o) => void o.then((f) => f()));
  });

  $effect(() => {
    const m = mode;
    let alive = true;
    because = [];
    trending = [];
    void trackingApi
      .because(m)
      .then((b) => alive && (because = b))
      .catch(() => {});
    void trackingApi
      .discoverRows(m)
      .then((r) => alive && (trending = r[0]?.items ?? []))
      .catch(() => {});
    if (m === 'anime') {
      void trackingApi
        .schedule(startOfToday(), 1)
        .then((s) => alive && (airing = s))
        .catch(() => {});
    }
    return () => {
      alive = false;
    };
  });

  const items = $derived<Item[]>(
    [
      ...(enabled.manga ? manga.map((e): Item => ({ type: 'manga', at: e.lastRead, entry: e })) : []),
      ...(enabled.anime ? anime.map((e): Item => ({ type: 'media', at: e.lastSeenAt, entry: e })) : []),
      ...(enabled.movies ? video.map((e): Item => ({ type: 'media', at: e.lastSeenAt, entry: e })) : []),
    ]
      .sort((a, b) => b.at - a.at)
      .slice(0, 16),
  );
  const modeOf = (i: Item) => (i.type === 'manga' ? 'manga' : i.entry.kind === 'anime' ? 'anime' : 'movies');
  const featured = $derived(items.find((i) => modeOf(i) === mode) ?? items[0] ?? null);

  const hour = new Date().getHours();
  const greeting =
    hour < 5 ? 'Good night' : hour < 12 ? 'Good morning' : hour < 18 ? 'Good afternoon' : 'Good evening';
  const time = (ms: number) => new Date(ms).toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' });

  function resume(i: Item) {
    if (i.type === 'manga') void goto(readerHref(i.entry.mangaId, i.entry.chapterId));
    else void goto(pressHref(i.entry.episodeId, i.entry.mediaId));
  }
  function details(i: Item) {
    if (i.type === 'manga') void goto(mangaHref(i.entry.mangaId));
    else void goto(mediaHref(i.entry.kind, i.entry.mediaId));
  }
  const heroImage = (i: Item) =>
    i.type === 'manga' ? i.entry.thumbnailUrl : (i.entry.stillUrl ?? i.entry.thumbnailUrl);
  const heroTitle = (i: Item) =>
    i.type === 'manga'
      ? libraryTitle(i.entry.mangaTitle, 'manga')
      : libraryTitle(i.entry.title, i.entry.kind);
  const heroLine = (i: Item) =>
    i.type === 'manga'
      ? i.entry.chapterName
      : (i.entry.episodeLabel ?? (i.entry.kind === 'movie' ? 'Movie' : ''));
</script>

<section class="hero {featured ? modeOf(featured) : mode}">
  {#if featured && heroImage(featured)}
    {#key heroImage(featured)}
      <div class="bg" aria-hidden="true">
        <Poster src={heroImage(featured)} ratio={null} rounded={false} bare />
      </div>
    {/key}
  {/if}
  <div class="scrim" aria-hidden="true"></div>
  <div class="content">
    {#if featured}
      <span class="eyebrow">{greeting} · Continue {featured.type === 'manga' ? 'reading' : 'watching'}</span>
      <h1 class="t-display title">{heroTitle(featured)}</h1>
      {#if heroLine(featured)}<p class="meta">{heroLine(featured)}</p>{/if}
      <div class="actions">
        <Button
          variant="mode"
          size="lg"
          icon={featured.type === 'manga' ? 'manga' : 'play'}
          onclick={() => resume(featured)}
        >
          {featured.type === 'manga' ? 'Read' : 'Resume'}
        </Button>
        <Button variant="glass" size="lg" icon="info" onclick={() => details(featured)}>Details</Button>
      </div>
    {:else}
      <span class="eyebrow">{greeting}</span>
      <h1 class="t-display title">Find something to start</h1>
      <p class="meta">What you read and watch shows up here, across manga, anime, movies and TV.</p>
      <div class="actions">
        <Button variant="mode" size="lg" icon="discover" onclick={() => goto('/discover')}>
          Discover {info.label}
        </Button>
      </div>
    {/if}
  </div>
</section>

<div class="sections">
  {#if items.length}
    <Shelf title="Continue" subtitle="Across all modes">
      {#each items as i (i.type + (i.type === 'manga' ? i.entry.chapterId : i.entry.episodeId))}
        {#if i.type === 'media'}
          <ContinueStill item={i.entry} width={ui.width > 1600 ? 340 : 296} />
        {:else}
          {@const e = i.entry}
          <a
            class="mc"
            href={readerHref(e.mangaId, e.chapterId)}
            style:width="{ui.width > 1600 ? 340 : 296}px"
          >
            <span class="mcv">
              <Poster
                src={e.thumbnailUrl}
                title={libraryTitle(e.mangaTitle, 'manga')}
                kind="manga"
                ratio={null}
                rounded={false}
              />
            </span>
            <span class="mt">
              <span class="badge"><Icon name="manga" size={12} /> Manga</span>
              <strong class="clamp-2">{libraryTitle(e.mangaTitle, 'manga')}</strong>
              <span class="t-footnote t-2 clamp-1">{e.chapterName}</span>
            </span>
          </a>
        {/if}
      {/each}
    </Shelf>
  {/if}

  {#if mode === 'anime' && airing.length}
    <section class="airing">
      <header>
        <h2 class="t-title3">Airing today</h2>
        <a href="/discover" class="all">Schedule</a>
      </header>
      <div class="air-list">
        {#each airing.slice(0, 8) as a (a.at + a.item.title)}
          <button type="button" class="air" onclick={() => openDiscover(a.item)}>
            <span class="time tabular">{time(a.at)}</span>
            <span class="dot"></span>
            <span class="air-title">{displayTitle(a.item)}</span>
            <span class="ep">Episode {a.episode}</span>
          </button>
        {/each}
      </div>
    </section>
  {/if}

  {#if because.length}
    <Shelf title="Because you liked {because[0]?.because}" href="/discover">
      {#each because as item (item.title)}<DiscoverPoster {item} />{/each}
    </Shelf>
  {/if}

  {#if trending.length}
    <Shelf title="Trending in {info.label}" href="/discover">
      {#each trending as item, i (item.title + i)}<DiscoverPoster {item} />{/each}
    </Shelf>
  {/if}
</div>

<style>
  .hero {
    position: relative;
    height: 440px;
    overflow: hidden;
    color: #fff;
    isolation: isolate;
  }
  .bg {
    position: absolute;
    inset: 0;
    opacity: 0.6;
  }
  .bg :global(img) {
    object-position: center 30%;
  }
  .scrim {
    position: absolute;
    inset: 0;
    background:
      radial-gradient(
        120% 90% at 15% 100%,
        color-mix(in srgb, var(--mode-accent) 42%, transparent),
        transparent 60%
      ),
      linear-gradient(to right, rgb(8 8 12 / 0.9) 0%, rgb(8 8 12 / 0.55) 60%, rgb(8 8 12 / 0.25) 100%),
      linear-gradient(to top, var(--color-bg) 0%, transparent 35%);
  }
  .content {
    position: relative;
    height: 100%;
    display: flex;
    flex-direction: column;
    justify-content: flex-end;
    gap: 10px;
    padding: calc(var(--layout-titlebar) + 24px) var(--page-x) 56px;
    max-width: var(--layout-contentMax);
    margin: 0 auto;
  }
  .eyebrow {
    font-size: 13px;
    font-weight: 700;
    letter-spacing: 0.08em;
    text-transform: uppercase;
    opacity: 0.85;
  }
  .title {
    font-size: clamp(36px, 4.4vw, 60px);
    text-wrap: balance;
    text-shadow: 0 2px 30px rgb(0 0 0 / 0.25);
    margin: 0;
  }
  .meta {
    margin: 0;
    font-size: 15px;
    opacity: 0.88;
  }
  .actions {
    display: flex;
    gap: 10px;
    margin-top: 8px;
  }
  .sections {
    padding: 8px var(--page-x) 72px;
    display: flex;
    flex-direction: column;
    gap: 44px;
    max-width: var(--layout-contentMax);
    margin: 0 auto;
  }
  .mc {
    flex: none;
    display: flex;
    gap: 14px;
    padding: 10px;
    aspect-ratio: 16 / 9;
    box-sizing: border-box;
    border-radius: var(--radius-lg);
    background: var(--color-card);
    color: inherit;
    text-decoration: none;
    transition: background var(--dur-fast);
  }
  .mc:hover {
    background: var(--color-fill-2);
  }
  .mcv {
    height: 100%;
    aspect-ratio: 2 / 3;
    border-radius: 8px;
    overflow: hidden;
    flex: none;
  }
  .mt {
    display: flex;
    flex-direction: column;
    justify-content: flex-end;
    gap: 4px;
    min-width: 0;
  }
  .badge {
    display: inline-flex;
    align-items: center;
    gap: 4px;
    font-size: 11px;
    font-weight: 700;
    text-transform: uppercase;
    letter-spacing: 0.06em;
    color: var(--color-text-2);
  }
  .airing header {
    display: flex;
    justify-content: space-between;
    align-items: flex-end;
    margin-bottom: 12px;
  }
  .all {
    font-size: 13px;
    font-weight: 600;
    color: var(--color-accent-text);
  }
  .air-list {
    display: grid;
    grid-template-columns: repeat(auto-fill, minmax(360px, 1fr));
    gap: 10px;
  }
  .air {
    display: flex;
    align-items: center;
    gap: 14px;
    height: 56px;
    padding: 0 18px;
    border: none;
    border-radius: var(--radius-lg);
    background: var(--color-card);
    color: var(--color-text-2);
    font: inherit;
    text-align: left;
    cursor: pointer;
    transition: background var(--dur-fast);
  }
  .air:hover {
    background: var(--color-fill-2);
  }
  .time {
    font-weight: 700;
    color: var(--color-text);
  }
  .dot {
    width: 8px;
    height: 8px;
    border-radius: 50%;
    background: var(--mode-accent);
    box-shadow: 0 0 0 4px color-mix(in srgb, var(--mode-accent) 20%, transparent);
  }
  .air-title {
    flex: 1;
    font-weight: 600;
    color: var(--color-text);
    white-space: nowrap;
    overflow: hidden;
    text-overflow: ellipsis;
  }
  .ep {
    font-size: 13px;
  }
</style>
