<script lang="ts">
  import { cardHref, interceptOpen } from './open';
  import { downloads } from '$lib/downloads/store.svelte';
  import ContinueHint from '$lib/downloads/ContinueHint.svelte';
  import TrackingChips from '$lib/tracking/TrackingChips.svelte';
  import { goto } from '$app/navigation';
  import { api, errorText } from '$lib/api';
  import Button from '$lib/ds/components/Button.svelte';
  import EmptyState from '$lib/ds/components/EmptyState.svelte';
  import Icon from '$lib/ds/components/Icon.svelte';
  import IconButton from '$lib/ds/components/IconButton.svelte';
  import Skeleton from '$lib/ds/components/Skeleton.svelte';
  import { contextMenu, menuState, type MenuItem } from '$lib/ds/components/contextmenu.svelte';
  import RecommendSheet from '$lib/account/RecommendSheet.svelte';
  import { account } from '$lib/account/store.svelte';
  import { keys } from '$lib/keys/scopes.svelte';
  import Cover from '$lib/manga/Cover.svelte';
  import CoverBackdrop from '$lib/manga/CoverBackdrop.svelte';
  import MangaCard from '$lib/manga/MangaCard.svelte';
  import { openMenu } from '$lib/manga/menu';
  import { ui } from '$lib/stores/ui.svelte';
  import EpisodeList from './EpisodeList.svelte';
  import MediaCategoryPicker from './MediaCategoryPicker.svelte';
  import MediaQuickCategories from './MediaQuickCategories.svelte';
  import { explicitStatus } from './library-view';
  import { saveCategoryChange } from './status';
  import SourcePicker from './SourcePicker.svelte';
  import DownloadChooser from './DownloadChooser.svelte';
  import MovieDownload from './MovieDownload.svelte';
  import AniListMatchSheet from './AniListMatchSheet.svelte';
  import { shortLang } from './languages';
  import { streamMemory } from './stream-memory.svelte';
  import { settings } from '$lib/settings/settings.svelte';
  import {
    accentStyle,
    episodeCode,
    formatLeft,
    formatRuntime,
    kindStyle,
    nextUp,
    plural,
    watchHref,
  } from './format';
  import { mediaApi } from './index';
  import { TitleLoader } from './title-loader.svelte';
  import { libraryOtherTitle, libraryTitle } from '$lib/tracking/titles';
  import type { Episode, MediaCard, MediaCategory, StreamOption, WatchChoice, WatchChoices } from './types';

  /**
   * The anime, TV and movie pages: a tall backdrop (the poster's colours when there is none) fading into the page,
   * the poster and the title's logo (else its name) over it, one compact meta line, an expandable description and
   * one row of actions (Play, Where to watch, Download, Library, Trailer, More). Below: secondary actions and
   * trackers, then seasons and episodes, cast and crew, More like this and the details.
   */
  let { id }: { id: number } = $props();
  /** Images that failed to load: their placeholder shows instead (never a broken-image icon). */
  let failedImg = $state<Record<string, true>>({});

  const loader = new TitleLoader(mediaApi, errorText);
  const d = $derived(loader.details);
  const episodes = $derived(loader.episodes);
  const loadError = $derived(loader.loadError);
  const refreshing = $derived(loader.refreshing);
  let similar = $state<MediaCard[] | null>(null);
  let expanded = $state(false);
  let descEl = $state<HTMLParagraphElement>();
  let descClamped = $state(false);
  // "See more" only when the clamp actually hides text (re-measured on resize).
  $effect(() => {
    const el = descEl;
    if (!el) return;
    const measure = () => (descClamped = el.scrollHeight > el.clientHeight + 1);
    measure();
    const ro = new ResizeObserver(measure);
    ro.observe(el);
    return () => ro.disconnect();
  });
  /** The logo failed to load: the text title shows instead. */
  let logoFailed = $state(false);
  let category = $state<'sub' | 'dub'>('sub');
  let pickerOpen = $state(false);
  let pickerEpisode = $state<Episode | null>(null);
  /** The picker was opened by Play (a single stream plays at once) rather than by Sources. */
  let pickerAuto = $state(false);
  let categoriesOpen = $state(false);
  /** The quick status and categories popover beside "In library", and the categories it names the status from. */
  let quickOpen = $state(false);
  let quickAt = $state({ x: 0, y: 0 });
  let allCats = $state<MediaCategory[]>([]);
  $effect(() => {
    if (d?.favorite)
      void mediaApi
        .categories()
        .then((c) => (allCats = c))
        .catch(() => {});
  });
  const titleStatus = $derived(d ? explicitStatus(d.categoryIds, allCats) : null);
  function openQuick(e: MouseEvent) {
    const r = (e.currentTarget as HTMLElement).getBoundingClientRect();
    quickAt = { x: r.left, y: r.bottom + 6 };
    quickOpen = !quickOpen;
  }
  /** "Watching from" (anime): the choices and the current one; reloaded after a switch. */
  let watch = $state<WatchChoices | null>(null);
  let switching = $state(false);
  let matchOpen = $state(false);
  const watchName = $derived(watch?.choices.find((c) => c.key === watch?.current)?.name ?? 'All sources');

  /** A Stremio title found to be anime while it is in the library as TV or a movie: "Move to Anime". */
  let offerAnime = $state(false);
  let moving = $state(false);
  let checkedFor = -1;
  $effect(() => {
    const current = id;
    if (!d || d.id !== current || d.provider !== 'stremio' || d.kind === 'anime' || checkedFor === current)
      return;
    checkedFor = current;
    offerAnime = false;
    void mediaApi
      .detectAnime(current)
      .then((c) => current === id && (offerAnime = c.offerMove))
      .catch(() => {});
  });

  async function moveToAnime() {
    moving = true;
    try {
      await mediaApi.moveToAnime(id);
      offerAnime = false;
      await load(true);
      ui.toast({ title: 'Moved to Anime', detail: d?.title });
    } catch (e) {
      ui.toast({ title: "Couldn't move it to Anime", detail: errorText(e), tone: 'danger' });
    } finally {
      moving = false;
    }
  }

  $effect(() => {
    const current = id;
    watch = null;
    void mediaApi
      .watchChoices(current)
      .then((w) => current === id && (watch = w))
      .catch(() => {});
  });

  /** Moves the title to the picked source; a source without it says so and leaves it where it was. */
  async function switchTo(c: WatchChoice) {
    if (switching || c.key === watch?.current) return;
    switching = true;
    const before = watchName;
    try {
      await mediaApi.switchSource(id, c.key);
      watch = await mediaApi.watchChoices(id);
      await load(true);
      ui.toast({ title: `Watching from ${c.name}`, detail: d?.title });
    } catch (e) {
      ui.toast({ title: `${errorText(e)}. Still watching from ${before}.`, tone: 'danger' });
    } finally {
      switching = false;
    }
  }
  let trackingOpen = $state(false);
  let trackedOn = $state(0);
  let recommendOpen = $state(false);
  let allCast = $state(false);
  let similarFor = -1;

  const load = (quiet = false) => loader.load(quiet);

  async function refresh() {
    try {
      const n = await loader.refresh();
      if (n !== null) ui.toast({ title: n ? plural(n, 'new episode') : 'Up to date', detail: d?.title });
    } catch (e) {
      ui.toast({ title: 'Could not refresh', detail: errorText(e), tone: 'danger' });
    }
  }

  $effect(() => {
    const current = id;
    similar = null;
    similarFor = -1;
    logoFailed = false;
    allCast = false;
    expanded = false;
    void loader.show(current);
    let off: (() => void) | undefined;
    let gone = false;
    void mediaApi
      .onLibraryChanged(() => current === loader.id && void load(true))
      .then((u) => (gone ? u() : (off = u)));
    return () => {
      gone = true;
      off?.();
    };
  });

  const kind = $derived(d?.kind ?? 'anime');
  const style = $derived(kindStyle[kind]);
  const isMovie = $derived(kind === 'movie');
  // More like this (movies, TV): asked once the title has loaded.
  $effect(() => {
    if (!d || d.id !== id || d.kind === 'anime' || similar !== null || similarFor === id) return;
    const current = id;
    similarFor = current;
    void mediaApi
      .similar(current)
      .then((s) => current === id && (similar = s))
      .catch(() => current === id && (similar = []));
  });
  const showLogo = $derived(!!d?.logoUrl && !logoFailed);
  const directors = $derived(d ? (d.directors.length ? d.directors : d.director ? [d.director] : []) : []);
  const writers = $derived(d?.writers ?? []);

  const up = $derived(nextUp(episodes));
  const movieEp = $derived(isMovie ? (episodes[0] ?? null) : null);
  /** What Play plays: the movie, or the next episode up. The header's actions work on it for every kind. */
  const mainEp = $derived(isMovie ? movieEp : (up?.episode ?? null));
  const playLabel = $derived.by(() => {
    if (isMovie) {
      if (!movieEp) return 'Play';
      if (movieEp.seen) return 'Play · Watched';
      if (movieEp.positionMs > 30_000 && movieEp.durationMs)
        return `Resume · ${formatLeft(movieEp.durationMs - movieEp.positionMs)}`;
      return 'Play';
    }
    if (!up) return 'Play';
    const code = episodeCode(kind, up.episode);
    return up.resume ? `Resume ${code}` : `Play ${code}`;
  });

  /** year · runtime or seasons · certification: the compact line under the title. */
  const metaLine = $derived.by(() => {
    if (!d) return [] as string[];
    const out: (string | null | undefined)[] = [];
    const seasons = new Set(episodes.map((e) => e.season).filter((s) => s > 0)).size;
    if (kind === 'tv') out.push(d.yearRange ?? (d.year ? String(d.year) : null));
    else out.push(d.year ? String(d.year) : null);
    if (kind === 'movie') out.push(formatRuntime(d.runtimeMinutes));
    else if (kind === 'tv') {
      out.push(
        seasons > 1 ? plural(seasons, 'season') : episodes.length ? plural(episodes.length, 'episode') : null,
      );
      out.push(formatRuntime(d.runtimeMinutes));
    } else {
      out.push(episodes.length ? plural(episodes.length, 'episode') : null);
      out.push(d.studio);
    }
    out.push(d.certification);
    return out.filter((x): x is string => !!x);
  });
  const statusBadge = $derived(
    d && !isMovie && (d.status === 'Airing' || d.status === 'Upcoming') ? d.status : null,
  );

  function autoMenu(e: MouseEvent) {
    const own = downloads.prefs.auto.rollingTitles?.[String(id)];
    const auto = downloads.prefs.auto;
    const r = (e.currentTarget as HTMLElement).getBoundingClientRect();
    const set = (v: number | null) =>
      void downloads.setPrefs((p) => {
        const titles = { ...(p.auto.rollingTitles ?? {}) };
        if (v == null) delete titles[String(id)];
        else titles[String(id)] = v;
        p.auto.rollingTitles = titles;
      });
    const def = auto.rollingEpisodes ? `next ${auto.rollingCount ?? 2}` : 'off';
    menuState.show(
      [
        { label: `Default (${def})`, icon: own == null ? 'check' : undefined, run: () => set(null) },
        { label: 'Off for this show', icon: own === 0 ? 'check' : undefined, run: () => set(0) },
        { separator: true },
        ...[1, 2, 3, 5].map((k) => ({
          label: `Keep the next ${k} downloaded`,
          icon: own === k ? 'check' : undefined,
          run: () => set(k),
        })),
      ],
      r.left,
      r.bottom + 4,
    );
  }
  const autoCount = $derived.by(() => {
    const own = downloads.prefs.auto.rollingTitles?.[String(id)];
    const auto = downloads.prefs.auto;
    return own ?? (auto.rollingEpisodes ? (auto.rollingCount ?? 2) : 0);
  });

  /** Straight to the player: on `stream`, or on the one Play picks (language, remembered source, quality). */
  function go(e: Episode | null, stream: StreamOption | null = null) {
    if (!e) {
      ui.toast({ title: 'Nothing to play yet', detail: 'Refresh to load the episodes.' });
      return;
    }
    void goto(watchHref(e.id, { stream: stream?.id, category: d?.hasDub ? category : null }));
  }

  /**
   * Play (Settings › When I press Play): "Always ask" opens Where to watch here; "Continue with last source" goes to
   * the player, which starts the title's last source (or opens Where to watch with a note when it can't); "Play the
   * best stream" goes straight to the player.
   */
  function play(e: Episode | null) {
    // A source picked in "Watching from" is the choice: Play goes straight to it (Sources still lists all).
    const chosenSource = watch?.current?.startsWith('source:') ?? false;
    const behavior = settings.value.player.playPress;
    if (!e || chosenSource || behavior === 'best') return go(e);
    if (behavior === 'continue') {
      void goto(watchHref(e.id, { category: d?.hasDub ? category : null, press: 'play', media: id }));
      return;
    }
    pickerEpisode = e;
    pickerAuto = true;
    pickerOpen = true;
  }

  /** Sources: always the list. */
  function pick(e: Episode | null) {
    if (!e) return;
    pickerEpisode = e;
    pickerAuto = false;
    pickerOpen = true;
  }

  const titleLangs = $derived(streamMemory.title(id));

  async function toggleLibrary() {
    if (!d) return;
    const on = !d.favorite;
    await mediaApi.setFavorite(id, on, on ? d.categoryIds : []);
    await load(true);
    // A Stremio show that is anime goes into the Anime library (the core checks before adding).
    const asAnime = on && d?.kind === 'anime' && kind !== 'anime';
    ui.toast({
      title: on ? (asAnime ? 'Added to Anime' : 'Added to your library') : 'Removed from your library',
      detail: d ? libraryTitle(d.title, d.kind) : undefined,
      tone: on ? 'success' : 'default',
      action: on ? { label: 'Categories', run: () => (categoriesOpen = true) } : undefined,
    });
  }

  async function setSeen(ids: number[], seen: boolean) {
    await mediaApi.setEpisodesSeen(ids, seen);
    await load(true);
  }

  function moreMenu(e: MouseEvent) {
    if (!d) return;
    const m = d;
    const items: MenuItem[] = [
      { label: 'Refresh', icon: 'refresh', run: () => void refresh() },
      isMovie
        ? {
            label: movieEp?.seen ? 'Mark as unwatched' : 'Mark as watched',
            icon: movieEp?.seen ? 'circle-x' : 'check-circle',
            run: () => movieEp && void setSeen([movieEp.id], !movieEp.seen),
          }
        : {
            label: episodes.every((x) => x.seen) ? 'Mark all as unwatched' : 'Mark all as watched',
            icon: 'check-circle',
            run: () =>
              void setSeen(
                episodes.map((x) => x.id),
                !episodes.every((x) => x.seen),
              ),
          },
    ];
    if (m.favorite)
      items.push({ label: 'Edit categories…', icon: 'tag', run: () => (categoriesOpen = true) });
    items.push({ label: 'Tracking', icon: 'refresh', run: () => (trackingOpen = true) });
    if (account.active)
      items.push({ label: 'Recommend to a friend…', icon: 'send', run: () => (recommendOpen = true) });
    if (m.webUrl) {
      items.push({
        label: 'Share',
        icon: 'share',
        run: () =>
          void navigator.clipboard?.writeText(m.webUrl!).then(() => ui.toast({ title: 'Link copied' })),
      });
      items.push({ label: 'Open in browser', icon: 'external', run: () => void api.openExternal(m.webUrl!) });
    }
    openMenu(e, items);
  }

  $effect(() =>
    keys.push('media-title', [
      { combo: 'Mod+R', run: () => void refresh(), label: 'Refresh' },
      { combo: 'P', run: () => play(isMovie ? movieEp : (up?.episode ?? null)), label: 'Play' },
    ]),
  );
</script>

{#if loadError}
  <div class="missing">
    <EmptyState icon="search" title="This title isn't here" message={loadError}>
      {#snippet actions()}<Button variant="primary" onclick={() => history.back()}>Go back</Button>{/snippet}
    </EmptyState>
  </div>
{:else}
  <div class="page" style={accentStyle(kind)}>
    <header class="hero" class:art={!!d?.backgroundUrl}>
      <div class="backdrop" aria-hidden="true">
        {#if d?.backgroundUrl && !failedImg[d.backgroundUrl]}
          <img
            src={d.backgroundUrl}
            alt=""
            onerror={() => d?.backgroundUrl && (failedImg[d.backgroundUrl] = true)}
          />
        {:else}
          <div class="wash"><CoverBackdrop src={d?.thumbnailUrl ?? null} /></div>
        {/if}
      </div>
      <div class="inner">
        <div class="poster">
          {#if d}<Cover
              src={d.thumbnailUrl}
              seed={String(id)}
              title={libraryTitle(d.title, kind)}
              {kind}
            />{:else}<Skeleton ratio="2 / 3" radius="var(--radius-md)" />{/if}
        </div>
        <div class="info">
          {#if d}
            <span class="kind">{style.label}</span>
            {#if showLogo}
              <h1 class="logo-title">
                <img
                  class="logo"
                  src={d.logoUrl}
                  alt={libraryTitle(d.title, kind)}
                  onerror={() => (logoFailed = true)}
                />
              </h1>
            {:else}
              <h1 class="title">{libraryTitle(d.title, kind)}</h1>
            {/if}
            {#if libraryOtherTitle(d.title, kind)}
              <p class="alt-title">{libraryOtherTitle(d.title, kind)}</p>
            {/if}
            <p class="meta">
              {#if d.rating}
                <span class="rating">
                  <Icon name="star" size={14} fill />
                  <b>{d.rating.value.toFixed(1)}</b>
                  <span class="src">{d.rating.source}</span>
                </span>
              {/if}
              {#each metaLine as m (m)}<span>{m}</span>{/each}
              {#if statusBadge}<span class="badge">{statusBadge}</span>{/if}
            </p>
            {#if d.genres.length}
              <p class="genres-line">{d.genres.slice(0, 4).join(' · ')}</p>
            {/if}
            {#if d.description}
              <p class="desc" class:clamp-3={!expanded} bind:this={descEl}>{d.description}</p>
              {#if descClamped || expanded}
                <button type="button" class="more" onclick={() => (expanded = !expanded)}>
                  {expanded ? 'Less' : 'More'}
                </button>
              {/if}
            {/if}

            <div class="actions">
              <button
                type="button"
                class="bigplay"
                onclick={() => play(mainEp)}
                use:contextMenu={[
                  { label: 'Choose source…', icon: 'layers', run: () => pick(mainEp) },
                  ...(mainEp
                    ? [
                        {
                          label: mainEp.seen ? 'Mark as unwatched' : 'Mark as watched',
                          icon: mainEp.seen ? 'circle-x' : 'check-circle',
                          run: () => void setSeen([mainEp.id], !mainEp.seen),
                        },
                      ]
                    : []),
                ]}
              >
                <Icon name="play" size={19} fill />
                <span>{playLabel}</span>
                {#if mainEp && !mainEp.seen && mainEp.positionMs > 0 && mainEp.durationMs > 0}
                  <span class="line" style:width="{(mainEp.positionMs / mainEp.durationMs) * 100}%"></span>
                {/if}
              </button>
              {#if mainEp}
                <button
                  type="button"
                  class="act"
                  onclick={() => pick(mainEp)}
                  title={titleLangs.length
                    ? `Available in ${titleLangs.map(shortLang).join(' · ')}`
                    : undefined}
                >
                  <Icon name="layers" size={17} />
                  <span>Where to watch</span>
                </button>
                <MovieDownload mediaId={id} {kind} episodeId={mainEp.id} title={d.title} />
              {/if}
              <span class="split" class:joined={d.favorite}>
                <button
                  type="button"
                  class="act"
                  class:on={d.favorite}
                  onclick={toggleLibrary}
                  use:contextMenu={d.favorite
                    ? [{ label: 'Edit categories…', icon: 'tag', run: () => (categoriesOpen = true) }]
                    : []}
                >
                  <Icon name="heart" size={17} fill={d.favorite} />
                  <span>{d.favorite ? 'In library' : 'Library'}</span>
                </button>
                {#if d.favorite}
                  <button
                    type="button"
                    class="act quick"
                    class:on={quickOpen}
                    data-quick-anchor
                    aria-haspopup="dialog"
                    aria-expanded={quickOpen}
                    title="Status and categories"
                    onclick={openQuick}
                  >
                    <Icon name="tag" size={16} />
                    <span class="st">{titleStatus ?? 'Status'}</span>
                    <Icon name="chevron-down" size={14} stroke={2.2} />
                  </button>
                {/if}
              </span>
              <button
                type="button"
                class="act"
                class:on={trackedOn > 0}
                title="Sync your progress with AniList, Trakt, Simkl and other trackers"
                onclick={() => (trackingOpen = true)}
              >
                <Icon name="list-checks" size={17} />
                <span>{trackedOn > 0 ? `Tracking · ${trackedOn}` : 'Track'}</span>
              </button>
              {#if d.trailerUrl}
                <button
                  type="button"
                  class="act"
                  onclick={() => d?.trailerUrl && void api.openExternal(d.trailerUrl)}
                >
                  <Icon name="film" size={17} />
                  <span>Trailer</span>
                </button>
              {/if}
              <IconButton icon="more" label="More" variant="filled" onclick={moreMenu} />
            </div>
          {:else}
            <Skeleton width="20%" />
            <Skeleton width="60%" height="44px" />
            <Skeleton width="40%" />
            <Skeleton width="70%" height="54px" />
          {/if}
        </div>
      </div>
    </header>

    <div class="body">
      {#if d}
        {#if watch?.choices.length || offerAnime}
          <div class="notes">
            {#if watch?.choices.length}
              <button
                type="button"
                class="watchfrom"
                disabled={switching}
                title="The source this show plays from"
                onclick={(e) => {
                  const r = e.currentTarget.getBoundingClientRect();
                  menuState.show(
                    (watch?.choices ?? []).map((c) => ({
                      label: c.name,
                      icon: c.key === watch?.current ? 'check' : undefined,
                      run: () => void switchTo(c),
                    })),
                    r.left,
                    r.bottom + 4,
                  );
                }}
              >
                <Icon name="layers" size={17} />
                <span class="wf-label">Watching from</span>
                <span class="wf-name">{switching ? 'Switching…' : watchName}</span>
                <Icon name="chevron-down" size={15} />
              </button>
            {/if}
            {#if offerAnime && d?.kind !== 'anime'}
              <div class="animeline">
                <Icon name="anime" size={17} />
                <span>This is an anime. Move it to Anime to watch it with your anime sources too.</span>
                <button type="button" class="animemove" disabled={moving} onclick={() => void moveToAnime()}>
                  {moving ? 'Moving…' : 'Move to Anime'}
                </button>
              </div>
            {/if}
          </div>
        {/if}

        <ContinueHint
          kind="media"
          {id}
          onopen={(eid) => {
            const e = episodes.find((x) => x.id === eid);
            if (e) go(e);
          }}
        />

        <div class="chips">
          {#if kind === 'anime' && watch && !watch.anilistLinked && d.provider !== 'anilist'}
            <button type="button" class="chip" onclick={() => (matchOpen = true)}>
              <Icon name="link" size={15} /> Match with AniList
            </button>
          {/if}
          {#if !isMovie && d.favorite}
            <button
              type="button"
              class="chip"
              class:on={autoCount > 0}
              title="Keep the next unwatched episodes downloaded"
              onclick={autoMenu}
            >
              <Icon name="downloads" size={15} />
              {autoCount > 0 ? `Auto-download · next ${autoCount}` : 'Auto-download'}
            </button>
          {/if}
          {#if d.webUrl}
            <button type="button" class="chip" onclick={() => d?.webUrl && void api.openExternal(d.webUrl)}>
              <Icon name="globe" size={15} /> Open in browser
            </button>
          {/if}
        </div>
        <div class="tracking-chips">
          <TrackingChips
            owner="media"
            localId={id}
            bind:sheet={trackingOpen}
            bind:linked={trackedOn}
            oncaughtup={() => load(true)}
          />
        </div>

        {#if !isMovie}
          <section class="sec">
            {#if loader.fetchError && !refreshing}
              <div class="fetch-error" role="alert">
                <Icon name="alert" size={16} />
                <span>Couldn't load the episodes from {d.sourceName}: {loader.fetchError}</span>
                <Button size="sm" onclick={() => void refresh()}>Try again</Button>
              </div>
            {/if}
            <EpisodeList
              mediaId={id}
              {kind}
              {episodes}
              fallbackArt={d.backgroundUrl ?? d.thumbnailUrl}
              seasonArt={d.seasons}
              poster={d.thumbnailUrl}
              hasDub={d.hasDub}
              bind:category
              loading={refreshing}
              onplay={(e) => play(e)}
              onpick={pick}
              episodeLangs={(e) => streamMemory.episode(e.id)}
              onseen={(ids, seen) => void setSeen(ids, seen)}
              onprevious={(e) => void mediaApi.markPreviousSeen(e.id).then(() => load(true))}
            />
          </section>
        {/if}

        {#if d.cast.length || directors.length || writers.length}
          <section class="sec">
            <div class="sec-head">
              <h2>Cast &amp; crew</h2>
              {#if d.cast.length > 12}
                <button type="button" class="link" onclick={() => (allCast = !allCast)}>
                  {allCast ? 'Show less' : `Show all ${d.cast.length}`}
                </button>
              {/if}
            </div>
            {#if directors.length || writers.length}
              <dl class="crew">
                {#if directors.length}
                  <div>
                    <dt>{directors.length > 1 ? 'Directors' : 'Director'}</dt>
                    <dd>{directors.join(', ')}</dd>
                  </div>
                {/if}
                {#if writers.length}
                  <div>
                    <dt>{kind === 'anime' ? 'Story' : writers.length > 1 ? 'Writers' : 'Writer'}</dt>
                    <dd>{writers.join(', ')}</dd>
                  </div>
                {/if}
              </dl>
            {/if}
            {#if d.cast.length}
              <div class="cast" class:wrap={allCast}>
                {#each allCast ? d.cast : d.cast.slice(0, 12) as c, i (i)}
                  <div class="person">
                    <span class="avatar" style:--h={(c.name.length * 37) % 360}>
                      {#if c.photoUrl && !failedImg[c.photoUrl]}<img
                          src={c.photoUrl}
                          alt=""
                          loading="lazy"
                          onerror={() => (failedImg[c.photoUrl!] = true)}
                        />{:else}{c.name
                          .split(' ')
                          .map((w) => w[0])
                          .slice(0, 2)
                          .join('')}{/if}
                    </span>
                    <span class="pn">{c.name}</span>
                    {#if c.role}<span class="pr">{c.role}</span>{/if}
                  </div>
                {/each}
              </div>
            {/if}
          </section>
        {/if}

        {#if kind !== 'anime'}
          <section class="sec">
            <div class="sec-head"><h2>More like this</h2></div>
            {#if similar === null}
              <div class="similar-row">
                {#each Array.from({ length: 7 }, (_, k) => k) as k (k)}
                  <Skeleton ratio="2 / 3" radius="var(--radius-md)" />
                {/each}
              </div>
            {:else if similar.length === 0}
              <p class="none">Nothing similar found yet</p>
            {:else}
              <div class="similar-row">
                {#each similar as c (c.url)}
                  <!-- Not stored yet: open stores the row first (open.ts), so every card opens. -->
                  <div onclickcapture={interceptOpen(c)} role="presentation">
                    <MangaCard
                      id={c.url}
                      title={c.title}
                      thumbnailUrl={c.thumbnailUrl}
                      href={cardHref(c)}
                      subtitle={c.caption ?? (c.year ? String(c.year) : undefined)}
                      inLibrary={c.inLibrary}
                    />
                  </div>
                {/each}
              </div>
            {/if}
          </section>
        {/if}

        {#if d.facts.length || d.links.length}
          <section class="sec">
            <div class="sec-head"><h2>Details</h2></div>
            {#if d.facts.length}
              <dl class="card">
                {#each d.facts as f (f.label)}
                  <div>
                    <dt>{f.label}</dt>
                    <dd>{f.value}</dd>
                  </div>
                {/each}
              </dl>
            {/if}
            {#if d.genres.length || d.links.length}
              <div class="genres">
                {#each d.genres as g (g)}<span class="genre">{g}</span>{/each}
                {#each d.links as l (l.url)}
                  <button type="button" class="genre link-chip" onclick={() => void api.openExternal(l.url)}>
                    {l.label}
                    <Icon name="external" size={12} />
                  </button>
                {/each}
              </div>
            {/if}
          </section>
        {/if}
      {/if}
    </div>
  </div>

  {#if d}
    <div style={accentStyle(kind)}>
      <AniListMatchSheet
        bind:open={matchOpen}
        mediaId={id}
        title={d.title}
        onlinked={() => {
          void mediaApi.watchChoices(id).then((w) => (watch = w));
          void load(true);
        }}
      />
      <SourcePicker
        bind:open={pickerOpen}
        mediaId={id}
        episodeId={pickerEpisode?.id ?? null}
        heading={isMovie
          ? `Where to watch ${d.title}`
          : `Where to watch ${pickerEpisode ? episodeCode(kind, pickerEpisode) : ''}`}
        category={d.hasDub ? category : null}
        autoplay={pickerAuto}
        onchoose={(s, picked) => {
          if (picked) streamMemory.markPicked(id);
          go(pickerEpisode, s);
        }}
      />
      <DownloadChooser category={d.hasDub ? category : null} />
      <MediaCategoryPicker
        bind:open={categoriesOpen}
        title={libraryTitle(d.title, kind)}
        current={[d.categoryIds]}
        section={kind === 'anime' ? 'anime' : 'movies'}
        onsave={(change) =>
          void saveCategoryChange([{ id, categoryIds: d!.categoryIds }], change)
            .then(() => load(true))
            .catch((e) =>
              ui.toast({ title: 'Could not change the categories', detail: errorText(e), tone: 'danger' }),
            )}
      />
      <MediaQuickCategories
        bind:open={quickOpen}
        x={quickAt.x}
        y={quickAt.y}
        titles={[{ id, categoryIds: d.categoryIds }]}
        section={kind === 'anime' ? 'anime' : 'movies'}
        onchange={() => void load(true)}
      />
      {#if account.active}
        <RecommendSheet bind:open={recommendOpen} owner="media" {id} title={libraryTitle(d.title, kind)} />
      {/if}
    </div>
  {/if}
{/if}

<style>
  .missing {
    padding: calc(var(--layout-titlebar) + 48px) var(--page-x);
  }
  .page {
    position: relative;
    min-height: 100%;
  }

  /* ── Hero: a tall backdrop fading into the page, poster and title over its lower part ── */
  .hero {
    position: relative;
    isolation: isolate;
    display: flex;
    align-items: flex-end;
    min-height: clamp(440px, 64vh, 680px);
    padding: calc(var(--layout-titlebar) + 32px) var(--page-x) 28px;
    box-sizing: border-box;
    overflow: hidden;
  }
  .backdrop {
    position: absolute;
    inset: 0;
    z-index: -2;
  }
  .backdrop img {
    width: 100%;
    height: 100%;
    object-fit: cover;
    object-position: center 22%;
    display: block;
    animation: yorin-fade-in 0.7s var(--ease-out) both;
  }
  .wash {
    position: absolute;
    inset: 0;
    opacity: 0.55;
  }
  :global([data-theme='light']) .wash {
    opacity: 0.4;
  }
  /* Bottom fade into the page, plus a side scrim so the text reads over any image. */
  .hero::after {
    content: '';
    position: absolute;
    inset: 0;
    z-index: -1;
    background:
      linear-gradient(
        180deg,
        color-mix(in srgb, var(--color-bg) 30%, transparent) 0%,
        transparent 22%,
        color-mix(in srgb, var(--color-bg) 55%, transparent) 58%,
        var(--color-bg) 100%
      ),
      linear-gradient(
        90deg,
        color-mix(in srgb, var(--color-bg) 88%, transparent) 0%,
        color-mix(in srgb, var(--color-bg) 55%, transparent) 38%,
        transparent 72%
      );
  }
  .hero:not(.art)::after {
    background: linear-gradient(
      180deg,
      color-mix(in srgb, var(--color-bg) 15%, transparent),
      color-mix(in srgb, var(--color-bg) 45%, transparent) 55%,
      var(--color-bg)
    );
  }
  .inner {
    position: relative;
    display: grid;
    grid-template-columns: clamp(150px, 14vw, 210px) minmax(0, 1fr);
    gap: clamp(20px, 2.6vw, 36px);
    align-items: end;
    width: 100%;
    max-width: var(--layout-contentMax);
    margin: 0 auto;
    box-sizing: border-box;
  }
  .poster {
    min-width: 0;
    border-radius: 10px;
    --art-radius: 10px;
    overflow: hidden;
    box-shadow:
      0 24px 50px -18px rgb(0 0 0 / 0.6),
      0 0 0 0.5px var(--color-hairline);
    animation: yorin-fade-up 0.6s var(--ease-spring) both;
  }
  .info {
    display: flex;
    flex-direction: column;
    align-items: flex-start;
    gap: 8px;
    min-width: 0;
    max-width: 900px;
    animation: yorin-fade-up 0.6s 60ms var(--ease-out) both;
  }
  .kind {
    font-size: 12px;
    font-weight: 700;
    letter-spacing: 0.1em;
    text-transform: uppercase;
    color: var(--mode-accent);
    line-height: 1;
  }
  :global([data-theme='light']) .page[style*='E5B045'] .kind,
  :global([data-theme='light']) .page[style*='E5B045'] .genre,
  :global([data-theme='light']) .page[style*='E5B045'] .more,
  :global([data-theme='light']) .page[style*='E5B045'] .link {
    color: var(--color-text);
  }
  .title {
    font-size: clamp(30px, 3.2vw, 48px);
    font-weight: 780;
    line-height: 1.06;
    letter-spacing: -0.015em;
    display: -webkit-box;
    -webkit-line-clamp: 3;
    line-clamp: 3;
    -webkit-box-orient: vertical;
    overflow: hidden;
    margin: 2px 0 0;
  }
  .logo-title {
    margin: 4px 0 2px;
    line-height: 0;
  }
  .logo {
    display: block;
    max-width: min(460px, 100%);
    max-height: clamp(70px, 9vw, 130px);
    width: auto;
    height: auto;
    object-fit: contain;
    object-position: left bottom;
    filter: drop-shadow(0 2px 14px rgb(0 0 0 / 0.45));
  }
  /* Logos are mostly drawn for dark backdrops: an outline keeps a white one readable on the light page. */
  :global([data-theme='light']) .logo {
    filter: drop-shadow(0 0 1px rgb(0 0 0 / 0.55)) drop-shadow(0 3px 12px rgb(0 0 0 / 0.35));
  }
  .alt-title {
    margin: 0;
    font-size: 15px;
    color: var(--color-text-2);
  }
  .meta {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    gap: 4px 0;
    margin: 2px 0 0;
    font-size: 14.5px;
    font-weight: 550;
    color: var(--color-text-2);
  }
  .meta > span:not(:first-child)::before {
    content: '·';
    margin: 0 8px;
    opacity: 0.7;
  }
  .meta .badge::before {
    content: none !important;
  }
  .badge {
    margin-left: 10px;
    height: 22px;
    padding: 0 9px;
    border-radius: 11px;
    display: inline-flex;
    align-items: center;
    font-size: 12px;
    font-weight: 700;
    background: color-mix(in srgb, var(--mode-accent) 16%, transparent);
    color: var(--mode-accent);
  }
  .rating {
    display: inline-flex;
    align-items: center;
    gap: 5px;
    color: var(--color-text);
  }
  .rating :global(svg) {
    color: #ffcc00;
  }
  .rating .src {
    color: var(--color-text-2);
    font-weight: 500;
  }
  .genres-line {
    margin: 0;
    font-size: 13.5px;
    color: var(--color-text-2);
  }
  .desc {
    margin: 4px 0 0;
    font-size: 15px;
    line-height: 1.55;
    max-width: 70ch;
  }
  .more {
    margin-top: -6px;
    border: none;
    background: none;
    padding: 0;
    color: var(--mode-accent);
    font-weight: 650;
    font-size: 13px;
  }

  /* ── One row of actions ── */
  .actions {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    gap: 8px;
    margin-top: 10px;
  }
  .bigplay {
    position: relative;
    display: flex;
    align-items: center;
    justify-content: center;
    gap: 10px;
    min-width: 170px;
    height: 52px;
    padding: 0 22px;
    border: none;
    border-radius: 14px;
    background: var(--mode-accent);
    color: var(--mode-on);
    font-size: 16px;
    font-weight: 700;
    overflow: hidden;
    box-shadow: 0 12px 26px -12px var(--mode-accent);
    transition: transform var(--dur-fast) var(--ease-spring);
  }
  .bigplay:hover {
    filter: brightness(1.06);
  }
  .bigplay:active {
    transform: scale(0.985);
  }
  .bigplay .line {
    position: absolute;
    left: 0;
    bottom: 0;
    height: 3px;
    background: var(--mode-on);
    opacity: 0.7;
  }
  .act {
    display: flex;
    align-items: center;
    gap: 8px;
    height: 52px;
    padding: 0 15px;
    border-radius: 14px;
    border: 1px solid var(--color-hairline);
    background: color-mix(in srgb, var(--color-card) 78%, transparent);
    backdrop-filter: blur(12px);
    color: var(--color-text);
    font-size: 14.5px;
    font-weight: 600;
    white-space: nowrap;
    transition: background var(--dur-fast);
  }
  .act:hover {
    background: var(--color-hover);
  }
  .act.on {
    color: var(--mode-accent);
  }
  .split {
    display: flex;
  }
  .split.joined .act:first-child {
    border-top-right-radius: 0;
    border-bottom-right-radius: 0;
  }
  .act.quick {
    gap: 6px;
    padding: 0 12px;
    border-left: none;
    border-top-left-radius: 0;
    border-bottom-left-radius: 0;
    font-weight: 500;
    color: var(--color-text-2);
  }
  .act.quick.on,
  .act.quick:hover {
    color: var(--color-text);
  }
  .actions :global(.pill) {
    height: 52px;
    padding: 0 15px;
    background: color-mix(in srgb, var(--color-card) 78%, transparent);
    backdrop-filter: blur(12px);
  }

  /* ── Body ── */
  .body {
    padding: 4px var(--page-x) 110px;
    max-width: calc(var(--layout-contentMax) + 2 * var(--page-x));
    box-sizing: border-box;
    margin: 0 auto;
    display: flex;
    flex-direction: column;
    gap: 18px;
  }
  .notes {
    display: flex;
    flex-wrap: wrap;
    gap: 10px;
  }
  .chips {
    display: flex;
    flex-wrap: wrap;
    gap: 8px;
  }
  .chip {
    display: inline-flex;
    align-items: center;
    gap: 7px;
    height: 34px;
    padding: 0 14px;
    border: none;
    border-radius: 17px;
    background: var(--color-fill);
    color: var(--color-text);
    font-size: 13px;
    font-weight: 600;
  }
  .chip:hover {
    background: var(--color-fill-2, var(--color-hover));
  }
  .chip.on {
    background: color-mix(in srgb, var(--mode-accent) 16%, transparent);
    color: var(--mode-accent);
  }
  .tracking-chips:empty {
    display: none;
  }
  .sec {
    display: flex;
    flex-direction: column;
    gap: 14px;
    margin-top: 18px;
  }
  .sec-head {
    display: flex;
    align-items: baseline;
    justify-content: space-between;
    gap: 12px;
  }
  .sec-head h2 {
    font-size: 20px;
    font-weight: 700;
    letter-spacing: -0.01em;
  }
  .link {
    border: none;
    background: none;
    padding: 0;
    color: var(--mode-accent);
    font-weight: 650;
    font-size: 13px;
  }
  .fetch-error {
    display: flex;
    align-items: center;
    gap: 10px;
    padding: 10px 12px;
    border-radius: 10px;
    background: var(--color-fill);
    color: var(--color-text-2);
  }
  .fetch-error span {
    flex: 1;
  }
  .none {
    padding: 8px 0 20px;
    color: var(--color-text-2);
  }

  /* Cast: a row of round photos with names and roles; "Show all" wraps it into a grid. */
  .crew {
    display: flex;
    flex-wrap: wrap;
    gap: 6px 36px;
    margin: 0;
  }
  .crew div {
    display: flex;
    flex-direction: column;
    gap: 2px;
  }
  .crew dt {
    font-size: 12px;
    font-weight: 650;
    text-transform: uppercase;
    letter-spacing: 0.06em;
    color: var(--color-text-3, var(--color-text-2));
  }
  .crew dd {
    margin: 0;
    font-size: 14.5px;
    font-weight: 600;
  }
  .cast {
    display: grid;
    grid-auto-flow: column;
    grid-auto-columns: 112px;
    gap: 18px;
    overflow-x: auto;
    padding: 4px 2px 10px;
    scrollbar-width: thin;
  }
  .cast.wrap {
    grid-auto-flow: row;
    grid-template-columns: repeat(auto-fill, minmax(112px, 1fr));
    overflow: visible;
  }
  .person {
    display: flex;
    flex-direction: column;
    align-items: center;
    text-align: center;
    gap: 3px;
    min-width: 0;
  }
  .avatar {
    display: grid;
    place-items: center;
    width: 96px;
    height: 96px;
    margin-bottom: 6px;
    border-radius: 50%;
    overflow: hidden;
    background: linear-gradient(140deg, hsl(var(--h) 45% 60%), hsl(calc(var(--h) + 40) 50% 36%));
    color: #fff;
    font-weight: 700;
    font-size: 24px;
    box-shadow: 0 0 0 0.5px var(--color-hairline);
  }
  .avatar img {
    width: 100%;
    height: 100%;
    object-fit: cover;
  }
  .pn {
    max-width: 100%;
    font-weight: 650;
    font-size: 13.5px;
    line-height: 1.25;
    display: -webkit-box;
    -webkit-line-clamp: 2;
    line-clamp: 2;
    -webkit-box-orient: vertical;
    overflow: hidden;
  }
  .pr {
    max-width: 100%;
    font-size: 12.5px;
    color: var(--color-text-2);
    white-space: nowrap;
    overflow: hidden;
    text-overflow: ellipsis;
  }

  .similar-row {
    display: grid;
    grid-auto-flow: column;
    grid-auto-columns: 150px;
    gap: 20px;
    overflow-x: auto;
    padding: 4px 2px 12px;
    scrollbar-width: thin;
  }

  .card {
    margin: 0;
    max-width: 640px;
    border-radius: 14px;
    background: var(--color-card);
    box-shadow: 0 0 0 0.5px var(--color-hairline);
    overflow: hidden;
  }
  .card div {
    display: flex;
    justify-content: space-between;
    gap: 16px;
    padding: 11px 16px;
    border-bottom: 0.5px solid var(--color-separator);
    font-size: 14px;
  }
  .card div:last-child {
    border-bottom: none;
  }
  .card dt {
    color: var(--color-text-2);
  }
  .card dd {
    margin: 0;
    text-align: right;
    font-weight: 550;
  }
  .genres {
    display: flex;
    gap: 6px;
    flex-wrap: wrap;
  }
  .genre {
    height: 28px;
    padding: 0 12px;
    border: none;
    border-radius: 14px;
    background: color-mix(in srgb, var(--mode-accent) 12%, transparent);
    color: var(--mode-accent);
    font-size: 12.5px;
    font-weight: 600;
    display: inline-flex;
    align-items: center;
    gap: 5px;
  }
  .link-chip {
    background: var(--color-fill);
    color: var(--color-text);
  }

  .watchfrom {
    display: flex;
    align-items: center;
    gap: 10px;
    padding: 10px 14px;
    border-radius: 12px;
    border: 1px solid var(--color-hairline);
    background: var(--color-card);
    color: var(--color-text);
    transition: background var(--dur-fast);
  }
  .watchfrom:hover:not(:disabled) {
    background: var(--color-fill);
  }
  .watchfrom .wf-label {
    color: var(--color-text-2);
    font-weight: 500;
  }
  .watchfrom .wf-name {
    max-width: 280px;
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
    font-weight: 700;
  }
  .animeline {
    display: flex;
    align-items: center;
    gap: 10px;
    max-width: 760px;
    padding: 8px 10px 8px 14px;
    border-radius: 12px;
    border: 1px solid var(--color-hairline);
    background: var(--color-fill);
    color: var(--color-text-2);
    font-size: 13.5px;
  }
  .animeline > span {
    flex: 1;
    min-width: 0;
  }
  .animeline :global(svg) {
    flex: none;
    color: #ff2d55;
  }
  .animemove {
    flex: none;
    height: 30px;
    padding: 0 12px;
    border: none;
    border-radius: 9px;
    background: #ff2d55;
    color: #fff;
    font: inherit;
    font-weight: 600;
  }
  .animemove:disabled {
    opacity: 0.6;
  }

  @media (max-width: 760px) {
    .inner {
      grid-template-columns: 1fr;
    }
    .poster {
      width: 140px;
    }
  }
</style>
