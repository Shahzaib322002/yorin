<script lang="ts">
  import { cardHref, interceptOpen } from './open';
  import { downloads, formatBytes } from '$lib/downloads/store.svelte';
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
  import SourcePicker from './SourcePicker.svelte';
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
  import type { Episode, MediaCard, StreamOption, WatchChoice, WatchChoices } from './types';

  /**
   * The anime, TV and movie pages (apps/android/docs/media-detail-v2.md): the manga page's skeleton with a blurred
   * hero, the poster and a title top-aligned beside it, one fact per line, action tiles, then the kind's tabs.
   * Movies get a big Play button and no episode list.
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
  let tab = $state<string>('');
  let category = $state<'sub' | 'dub'>('sub');
  let pickerOpen = $state(false);
  let pickerEpisode = $state<Episode | null>(null);
  /** The picker was opened by Play (a single stream plays at once) rather than by Sources. */
  let pickerAuto = $state(false);
  let categoriesOpen = $state(false);
  /** "Watching from" (anime): the choices and the current one; reloaded after a switch. */
  let watch = $state<WatchChoices | null>(null);
  let switching = $state(false);
  let matchOpen = $state(false);
  const watchName = $derived(watch?.choices.find((c) => c.key === watch?.current)?.name ?? 'All sources');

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
    tab = '';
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
  const tabs = $derived.by(() => {
    if (!d) return [];
    const out: { value: string; label: string }[] = [];
    if (!isMovie) out.push({ value: 'episodes', label: 'Episodes' });
    if (kind !== 'anime') out.push({ value: 'similar', label: 'More like this' });
    if (d.cast.length) out.push({ value: 'cast', label: 'Cast' });
    out.push({ value: 'details', label: 'Details' });
    return out;
  });
  $effect(() => {
    if (tabs.length && !tabs.some((t) => t.value === tab)) tab = tabs[0]!.value;
  });
  $effect(() => {
    if (tab === 'similar' && similar === null && similarFor !== id) {
      similarFor = id;
      void mediaApi
        .similar(id)
        .then((s) => (similar = s))
        .catch(() => (similar = []));
    }
  });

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

  const facts = $derived.by(() => {
    if (!d) return [] as { icon: string; text: string }[];
    const out: { icon: string; text: string }[] = [];
    const add = (icon: string, ...parts: (string | null | undefined | false)[]) => {
      const text = parts.filter(Boolean).join(' · ');
      if (text) out.push({ icon, text });
    };
    const seasons = new Set(episodes.map((e) => e.season).filter((s) => s > 0)).size;
    if (kind === 'anime') {
      add(
        'calendar',
        d.year ? String(d.year) : null,
        'TV',
        episodes.length ? plural(episodes.length, 'episode') : null,
      );
      add(d.status === 'Airing' ? 'sparkles' : d.status === 'Upcoming' ? 'clock' : 'check-circle', d.status);
      add('palette', d.studio);
    } else if (kind === 'tv') {
      add('calendar', d.yearRange ?? (d.year ? String(d.year) : null), d.certification);
      add(
        'library',
        seasons > 1 ? plural(seasons, 'season') : null,
        episodes.length ? plural(episodes.length, 'episode') : null,
      );
      add(d.status === 'Airing' ? 'sparkles' : d.status === 'Upcoming' ? 'clock' : 'check-circle', d.status);
      add('globe', d.studio);
      add('clock', formatRuntime(d.runtimeMinutes));
    } else {
      add('calendar', d.year ? String(d.year) : null, d.certification);
      add('clock', formatRuntime(d.runtimeMinutes));
      add('user', d.director ?? d.studio);
    }
    return out;
  });

  /** Straight to the player: on `stream`, or on the one Play picks (language, remembered source, quality). */
  function go(e: Episode | null, stream: StreamOption | null = null) {
    if (!e) {
      ui.toast({ title: 'Nothing to play yet', detail: 'Refresh to load the episodes.' });
      return;
    }
    void goto(watchHref(e.id, { stream: stream?.id, category: d?.hasDub ? category : null }));
  }

  /** Play: the stream list when there's a choice (Settings › Show the stream list), else straight to the player. */
  function play(e: Episode | null) {
    const mode = settings.value.player.pickStream;
    // A source picked in "Watching from" is the choice: Play goes straight to it (Sources still lists all).
    const chosenSource = watch?.current?.startsWith('source:') ?? false;
    if (!e || chosenSource || mode === 'never' || (mode === 'first' && streamMemory.picked(id))) return go(e);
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
    ui.toast({
      title: on ? 'Added to your library' : 'Removed from your library',
      detail: libraryTitle(d.title, kind),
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
    <header class="head">
      <div class="backdrop" aria-hidden="true">
        <CoverBackdrop src={d?.backgroundUrl ?? d?.thumbnailUrl ?? null} />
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
            <h1 class="title">{libraryTitle(d.title, kind)}</h1>
            {#if libraryOtherTitle(d.title, kind)}
              <p class="alt-title">{libraryOtherTitle(d.title, kind)}</p>
            {/if}
            <ul class="facts">
              {#each facts as f (f.text)}
                <li><Icon name={f.icon} size={16} /> <span>{f.text}</span></li>
              {/each}
            </ul>
            {#if d.rating && !isMovie}
              <span class="rating">
                <Icon name="star" size={16} fill /> <b>{d.rating.value.toFixed(1)}</b>
                <span>{d.rating.source}</span>
              </span>
            {/if}
            {#if d.description}
              <p class="desc head-desc" class:clamp-3={!expanded} bind:this={descEl}>{d.description}</p>
              {#if descClamped || expanded}
                <button type="button" class="more" onclick={() => (expanded = !expanded)}>
                  {expanded ? 'See less' : 'See more'}
                </button>
              {/if}
            {/if}
          {:else}
            <Skeleton width="20%" />
            <Skeleton width="60%" height="34px" />
            <Skeleton width="40%" />
            <Skeleton width="30%" />
          {/if}
        </div>
        <div class="corner">
          <IconButton icon="more" label="More" variant="filled" onclick={moreMenu} />
        </div>
      </div>
    </header>

    <div class="body">
      {#if d}
        {#if isMovie && d.rating}
          <div class="pills">
            <span class="pill">
              <Icon name="star" size={14} fill />
              {d.rating.value.toFixed(1)}
              {d.rating.source}
            </span>
          </div>
        {/if}
        <div class="movieactions">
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
            <Icon name="play" size={20} fill />
            <span>{playLabel}</span>
            {#if mainEp && !mainEp.seen && mainEp.positionMs > 0 && mainEp.durationMs > 0}
              <span class="line" style:width="{(mainEp.positionMs / mainEp.durationMs) * 100}%"></span>
            {/if}
          </button>
          {#if mainEp}
            {@const dl = downloads.of('episode', mainEp.id)}
            <button type="button" class="moviedl" onclick={() => pick(mainEp)}>
              <Icon name="layers" size={16} />
              <span>Sources</span>
              {#if titleLangs.length}<span class="avail-in">
                  · Available in {titleLangs.map(shortLang).join(' · ')}
                </span>{/if}
            </button>
            <button
              type="button"
              class="moviedl"
              class:failed={dl?.state === 'failed'}
              onclick={(e) => {
                if (!dl) void downloads.enqueue('episode', [mainEp.id]);
                else {
                  const r = e.currentTarget.getBoundingClientRect();
                  menuState.show(
                    dl.state === 'done'
                      ? [
                          { label: 'Show in folder', icon: 'folder', run: () => downloads.reveal(dl.id) },
                          {
                            label: 'Delete download',
                            icon: 'trash',
                            danger: true,
                            run: () => downloads.remove([dl.id]),
                          },
                        ]
                      : [
                          dl.state === 'paused' || dl.state === 'failed'
                            ? {
                                label: dl.state === 'failed' ? 'Retry' : 'Resume',
                                icon: 'play',
                                run: () => downloads.resume([dl.id]),
                              }
                            : { label: 'Pause', icon: 'pause', run: () => downloads.pause([dl.id]) },
                          {
                            label: 'Cancel download',
                            icon: 'close',
                            danger: true,
                            run: () => downloads.remove([dl.id]),
                          },
                        ],
                    r.left,
                    r.bottom + 4,
                  );
                }
              }}
            >
              <Icon
                name={dl?.state === 'done' ? 'check-circle' : dl?.state === 'failed' ? 'alert' : 'download'}
                size={16}
              />
              <span>
                {#if !dl}Download
                {:else if dl.state === 'done'}Downloaded · {formatBytes(dl.bytes)}
                {:else if dl.state === 'failed'}Download failed
                {:else if dl.state === 'downloading'}Downloading · {Math.round((dl.progress ?? 0) * 100)}%
                {:else if dl.state === 'paused'}Paused
                {:else}Preparing{/if}
              </span>
              {#if dl && dl.state !== 'done'}
                <span class="line" style:width="{(dl.progress ?? 0) * 100}%"></span>
              {/if}
            </button>
          {/if}
        </div>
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
            <Icon name="layers" size={18} />
            <span class="wf-label">Watching from</span>
            <span class="wf-name">{switching ? 'Switching…' : watchName}</span>
            <Icon name="chevron-down" size={16} />
          </button>
        {/if}

        <ContinueHint
          kind="media"
          {id}
          onopen={(eid) => {
            const e = episodes.find((x) => x.id === eid);
            if (e) go(e);
          }}
        />
        <div class="tiles">
          <button
            type="button"
            class="tile"
            class:on={d.favorite}
            onclick={toggleLibrary}
            use:contextMenu={d.favorite
              ? [{ label: 'Edit categories…', icon: 'tag', run: () => (categoriesOpen = true) }]
              : []}
          >
            <Icon name="heart" size={22} fill={d.favorite} />
            <span>{d.favorite ? 'In library' : 'Add to library'}</span>
          </button>
          <button type="button" class="tile" onclick={() => (trackingOpen = true)}>
            <Icon name="refresh" size={22} />
            <span>Tracking</span>
          </button>
          {#if kind === 'anime' && watch && !watch.anilistLinked && d.provider !== 'anilist'}
            <button type="button" class="tile" onclick={() => (matchOpen = true)}>
              <Icon name="link" size={22} />
              <span>Match with AniList</span>
            </button>
          {/if}
          {#if !isMovie && d.favorite}
            {@const own = downloads.prefs.auto.rollingTitles?.[String(id)]}
            {@const auto = downloads.prefs.auto}
            {@const n = own ?? (auto.rollingEpisodes ? (auto.rollingCount ?? 2) : 0)}
            <button
              type="button"
              class="tile"
              class:on={n > 0}
              title="Keep the next unwatched episodes downloaded"
              onclick={(e) => {
                const r = e.currentTarget.getBoundingClientRect();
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
                    {
                      label: `Default (${def})`,
                      icon: own == null ? 'check' : undefined,
                      run: () => set(null),
                    },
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
              }}
            >
              <Icon name="downloads" size={22} />
              <span>{n > 0 ? `Auto · next ${n}` : 'Auto-download'}</span>
            </button>
          {/if}
          {#if d.trailerUrl}
            <button
              type="button"
              class="tile"
              onclick={() => d?.trailerUrl && void api.openExternal(d.trailerUrl)}
            >
              <Icon name="film" size={22} />
              <span>Trailer</span>
            </button>
          {/if}
          {#if d.webUrl}
            <button type="button" class="tile" onclick={() => d?.webUrl && void api.openExternal(d.webUrl)}>
              <Icon name="globe" size={22} />
              <span>WebView</span>
            </button>
          {/if}
        </div>
        <div class="tracking-chips">
          <TrackingChips owner="media" localId={id} bind:sheet={trackingOpen} oncaughtup={() => load(true)} />
        </div>

        {#if d.genres.length}
          <div class="genres">
            {#each d.genres as g (g)}<span class="genre">{g}</span>{/each}
          </div>
        {/if}

        {#if tabs.length > 1}
          <div class="tabbar" role="tablist" aria-label="Sections">
            {#each tabs as t (t.value)}
              <button
                type="button"
                role="tab"
                aria-selected={tab === t.value}
                class:on={tab === t.value}
                onclick={() => (tab = t.value)}
              >
                {t.label}
              </button>
            {/each}
          </div>
        {/if}

        {#if tab === 'episodes'}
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
            hasDub={d.hasDub}
            bind:category
            loading={refreshing}
            onplay={(e) => play(e)}
            onpick={pick}
            episodeLangs={(e) => streamMemory.episode(e.id)}
            onseen={(ids, seen) => void setSeen(ids, seen)}
            onprevious={(e) => void mediaApi.markPreviousSeen(e.id).then(() => load(true))}
          />
        {:else if tab === 'similar'}
          {#if similar === null}
            <Skeleton height="200px" />
          {:else if similar.length === 0}
            <p class="none">Nothing similar found yet</p>
          {:else}
            <div class="similar">
              {#each similar as c (c.url)}
                <!-- Not stored yet: open stores the row first (open.ts), so every card opens. -->
                <div onclickcapture={interceptOpen(c)}>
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
        {:else if tab === 'cast'}
          <div class="cast">
            {#each allCast ? d.cast : d.cast.slice(0, 10) as c (c.name + c.role)}
              <div class="person">
                <span class="avatar" style:--h={(c.name.length * 37) % 360}>
                  {#if c.photoUrl && !failedImg[c.photoUrl]}<img
                      src={c.photoUrl}
                      alt=""
                      onerror={() => (failedImg[c.photoUrl!] = true)}
                    />{:else}{c.name
                      .split(' ')
                      .map((w) => w[0])
                      .slice(0, 2)
                      .join('')}{/if}
                </span>
                <span class="pmain">
                  <span class="pn">{c.name}</span>
                  {#if c.role}<span class="pr">{c.role}</span>{/if}
                </span>
              </div>
            {/each}
          </div>
          {#if d.cast.length > 10 && !allCast}
            <button type="button" class="showall" onclick={() => (allCast = true)}>
              Show all {d.cast.length}
            </button>
          {/if}
        {:else if tab === 'details'}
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
          {#if d.genres.length}
            <h3 class="sec">Genres</h3>
            <div class="genres">
              {#each d.genres as g (g)}<span class="genre">{g}</span>{/each}
            </div>
          {/if}
          {#if d.links.length}
            <h3 class="sec">Links</h3>
            <div class="genres">
              {#each d.links as l (l.url)}
                <button type="button" class="genre link" onclick={() => void api.openExternal(l.url)}>
                  {l.label}
                </button>
              {/each}
            </div>
          {/if}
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
      <MediaCategoryPicker
        bind:open={categoriesOpen}
        title={libraryTitle(d.title, kind)}
        current={[d.categoryIds]}
        onsave={(fn) => void mediaApi.setFavorite(id, true, fn(d!.categoryIds)).then(() => load(true))}
      />
      {#if account.active}
        <RecommendSheet bind:open={recommendOpen} owner="media" {id} title={libraryTitle(d.title, kind)} />
      {/if}
    </div>
  {/if}
{/if}

<style>
  .tracking-chips {
    margin-top: 12px;
  }
  .missing {
    padding: calc(var(--layout-titlebar) + 48px) var(--page-x);
  }
  .page {
    position: relative;
    min-height: 100%;
  }
  .head {
    position: relative;
    padding: calc(var(--layout-titlebar) + 20px) var(--page-x) 24px;
    overflow: hidden;
    isolation: isolate;
  }
  .backdrop {
    position: absolute;
    inset: 0;
    z-index: -2;
    opacity: 0.5;
  }
  :global([data-theme='light']) .backdrop {
    opacity: 0.45;
  }
  .head::after {
    content: '';
    position: absolute;
    inset: 0;
    z-index: -1;
    background: linear-gradient(
      180deg,
      color-mix(in srgb, var(--color-bg) 15%, transparent),
      color-mix(in srgb, var(--color-bg) 35%, transparent) 55%,
      var(--color-bg)
    );
  }
  .inner {
    position: relative;
    display: grid;
    grid-template-columns: clamp(150px, 14vw, 200px) 1fr auto;
    gap: clamp(18px, 2.4vw, 32px);
    align-items: start;
    max-width: var(--layout-contentMax);
    margin: 0 auto;
  }
  .poster {
    border-radius: 8px;
    --art-radius: 8px;
    overflow: hidden;
    box-shadow:
      0 18px 40px -16px rgb(0 0 0 / 0.55),
      0 0 0 0.5px var(--color-hairline);
    animation: yorin-fade-up 0.6s var(--ease-spring) both;
  }
  .info {
    display: flex;
    flex-direction: column;
    gap: 6px;
    min-width: 0;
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
  :global([data-theme='light']) .page[style*='E5B045'] .more {
    color: var(--color-text);
  }
  .title {
    font-size: clamp(26px, 2.6vw, 38px);
    font-weight: 750;
    line-height: 1.12;
    letter-spacing: -0.01em;
    display: -webkit-box;
    -webkit-line-clamp: 4;
    line-clamp: 4;
    -webkit-box-orient: vertical;
    overflow: hidden;
    margin-bottom: 4px;
  }
  /* The other name (the original while English titles are on). */
  .alt-title {
    margin: 0 0 6px;
    font-size: 15px;
    color: var(--color-text-2);
  }
  .facts {
    list-style: none;
    margin: 0;
    padding: 0;
    display: flex;
    flex-direction: column;
    gap: 5px;
    color: var(--color-text-2);
    font-size: 14px;
  }
  .facts li {
    display: flex;
    align-items: center;
    gap: 8px;
  }
  .rating {
    display: inline-flex;
    align-items: center;
    gap: 6px;
    margin-top: 6px;
    font-size: 14px;
  }
  .rating :global(svg),
  .pill :global(svg) {
    color: #ffcc00;
  }
  .rating span {
    color: var(--color-text-2);
  }
  .corner {
    align-self: start;
  }
  .body {
    padding: 0 var(--page-x) 110px;
    /* Same content width as the header's .inner (which sits inside .head's padding), so both left edges line up. */
    max-width: calc(var(--layout-contentMax) + 2 * var(--page-x));
    box-sizing: border-box;
    margin: 0 auto;
    display: flex;
    flex-direction: column;
    gap: 16px;
  }
  .pills {
    display: flex;
    gap: 8px;
  }
  .pill {
    display: inline-flex;
    align-items: center;
    gap: 6px;
    height: 30px;
    padding: 0 12px;
    border-radius: 15px;
    background: var(--color-card);
    box-shadow: 0 0 0 0.5px var(--color-hairline);
    font-weight: 650;
    font-size: 13px;
  }
  .bigplay {
    position: relative;
    display: flex;
    align-items: center;
    justify-content: center;
    gap: 10px;
    width: 100%;
    max-width: 640px;
    height: 54px;
    border: none;
    border-radius: 14px;
    background: var(--mode-accent);
    color: var(--mode-on);
    font-size: 16px;
    font-weight: 700;
    overflow: hidden;
    box-shadow: 0 10px 24px -12px var(--mode-accent);
    transition: transform var(--dur-fast) var(--ease-spring);
  }
  .bigplay:hover {
    filter: brightness(1.05);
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
  .tiles {
    display: grid;
    grid-template-columns: repeat(auto-fit, minmax(110px, 1fr));
    gap: 8px;
    max-width: 640px;
  }
  .tile {
    display: flex;
    flex-direction: column;
    align-items: center;
    justify-content: center;
    gap: 4px;
    min-height: 62px;
    padding: 4px 8px;
    border: none;
    border-radius: 12px;
    background: var(--color-card);
    box-shadow: 0 0 0 0.5px var(--color-hairline);
    color: var(--mode-accent);
    font-size: 12px;
    font-weight: 600;
  }
  .tile span {
    max-width: 100%;
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
  }
  .tile:hover {
    background: var(--color-hover);
  }
  .tile.on {
    background: var(--mode-accent);
    color: var(--mode-on);
    box-shadow: none;
  }
  .desc {
    font-size: 15px;
    line-height: 1.55;
    max-width: 760px;
  }
  .more {
    align-self: flex-start;
    margin-top: -10px;
    border: none;
    background: none;
    padding: 0;
    color: var(--mode-accent);
    font-weight: 650;
    font-size: 13px;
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
  }
  .tabbar {
    display: flex;
    border-bottom: 0.5px solid var(--color-separator);
    margin-top: 6px;
    position: sticky;
    top: var(--layout-titlebar);
    z-index: 3;
    background: var(--color-bg);
  }
  .tabbar button {
    flex: 1;
    max-width: 200px;
    height: 44px;
    border: none;
    background: none;
    color: var(--color-text-2);
    font-size: 14px;
    font-weight: 500;
    position: relative;
  }
  .tabbar button.on {
    color: var(--color-text);
    font-weight: 650;
  }
  .tabbar button.on::after {
    content: '';
    position: absolute;
    left: 50%;
    bottom: 0;
    width: 22px;
    height: 2.5px;
    margin-left: -11px;
    border-radius: 2px;
    background: var(--mode-accent);
  }
  .fetch-error {
    display: flex;
    align-items: center;
    gap: 10px;
    margin: 12px 0;
    padding: 10px 12px;
    border-radius: 10px;
    background: var(--color-fill);
    color: var(--color-text-2);
  }
  .fetch-error span {
    flex: 1;
  }
  .none {
    padding: 28px 0;
    color: var(--color-text-2);
  }
  .similar {
    display: grid;
    grid-template-columns: repeat(auto-fill, minmax(140px, 1fr));
    gap: 24px 18px;
  }
  .cast {
    display: grid;
    grid-template-columns: repeat(auto-fill, minmax(260px, 1fr));
    gap: 8px 24px;
  }
  .person {
    display: flex;
    align-items: center;
    gap: 12px;
    padding: 8px 0;
  }
  .avatar {
    display: grid;
    place-items: center;
    width: 48px;
    height: 48px;
    flex: none;
    border-radius: 50%;
    overflow: hidden;
    background: linear-gradient(140deg, hsl(var(--h) 45% 60%), hsl(calc(var(--h) + 40) 50% 36%));
    color: #fff;
    font-weight: 700;
    font-size: 15px;
  }
  .avatar img {
    width: 100%;
    height: 100%;
    object-fit: cover;
  }
  .pmain {
    display: flex;
    flex-direction: column;
  }
  .pn {
    font-weight: 600;
    font-size: 14px;
  }
  .pr {
    font-size: 12.5px;
    color: var(--color-text-2);
  }
  .showall {
    align-self: stretch;
    height: 40px;
    border: none;
    border-radius: 20px;
    background: var(--color-fill);
    font-weight: 600;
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
  dt {
    color: var(--color-text-2);
  }
  dd {
    margin: 0;
    text-align: right;
    font-weight: 550;
  }
  .sec {
    font-size: 14px;
    font-weight: 650;
    margin-top: 6px;
  }
  .avail-in {
    font-weight: 500;
    color: var(--color-text-2);
  }
  .moviedl {
    position: relative;
    overflow: hidden;
    display: flex;
    align-items: center;
    justify-content: center;
    gap: 8px;
    width: 100%;
    margin-top: 10px;
    padding: 11px 16px;
    border-radius: 14px;
    border: 1px solid var(--color-hairline);
    color: var(--color-text);
    font-weight: 600;
    transition: background var(--dur-fast);
  }
  .moviedl:hover {
    background: var(--color-hover);
  }
  .moviedl.failed {
    color: var(--color-danger, #e5484d);
  }
  .moviedl .line {
    position: absolute;
    left: 0;
    bottom: 0;
    height: 3px;
    background: var(--mode-accent);
  }
  .movieactions {
    display: flex;
    align-items: stretch;
    gap: 10px;
    max-width: 760px;
  }
  .watchfrom {
    display: flex;
    align-items: center;
    gap: 10px;
    width: 100%;
    max-width: 760px;
    margin-top: 10px;
    padding: 12px 16px;
    border-radius: 14px;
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
    flex: 1;
    min-width: 0;
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
    text-align: left;
    font-weight: 700;
  }
  .movieactions .bigplay {
    flex: 1 1 auto;
    width: auto;
    max-width: none;
  }
  .movieactions .moviedl {
    flex: 0 0 auto;
    width: auto;
    margin-top: 0;
    padding: 0 18px;
    height: 54px;
  }
  .movieactions .moviedl .avail-in {
    display: none;
  }
  .head-desc {
    margin-top: 8px;
    max-width: 70ch;
  }
  .inner {
    width: 100%;
    box-sizing: border-box;
  }
  .poster {
    min-width: 0;
  }
</style>
