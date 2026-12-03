<script lang="ts">
  import { goto } from '$app/navigation';
  import { errorText } from '$lib/api';
  import Button from '$lib/ds/components/Button.svelte';
  import Icon from '$lib/ds/components/Icon.svelte';
  import Poster from '$lib/ds/components/Poster.svelte';
  import Segmented from '$lib/ds/components/Segmented.svelte';
  import Page from '$lib/components/Page.svelte';
  import { mangaHref } from '$lib/manga/stores.svelte';
  import { mediaHref } from '$lib/media/format';
  import { ui } from '$lib/stores/ui.svelte';
  import TrackerMark from '$lib/tracking/TrackerMark.svelte';
  import { trackingApi, type Dashboard, type DashboardItem } from '$lib/tracking';
  import { libraryTitle } from '$lib/tracking/titles';

  /**
   * The unified tracking dashboard (plan §5): every tracked title across trackers and modes, what's behind, the sync
   * queue with Retry / Log in again, and two quiet charts of the last 8 weeks.
   */
  let data = $state<Dashboard | null>(null);
  let view = $state<'all' | 'behind' | 'issues'>('all');
  let kind = $state<'all' | 'manga' | 'anime' | 'video'>('all');

  const load = async () => {
    data = await trackingApi.dashboard().catch(() => null);
  };
  $effect(() => {
    void load();
    const off = trackingApi.onChanged(() => void load());
    return () => void off.then((f) => f());
  });

  const issues = (i: DashboardItem) => i.links.some((l) => l.state !== 'synced');
  const items = $derived(
    (data?.items ?? [])
      .filter(
        (i) => kind === 'all' || (kind === 'video' ? i.kind === 'tv' || i.kind === 'movie' : i.kind === kind),
      )
      .filter((i) => (view === 'behind' ? i.behindBy > 0 : view === 'issues' ? issues(i) : true)),
  );
  const behind = $derived((data?.items ?? []).filter((i) => i.behindBy > 0).length);
  const pending = $derived((data?.queued ?? 0) + (data?.failed ?? 0));
  const loggedIn = $derived((data?.trackers ?? []).filter((t) => t.loggedIn));
  const tracker = (id: string) => data?.trackers.find((t) => t.tracker === id);

  // Weekly totals for the two small charts (8 weeks, oldest first).
  const weeks = $derived(
    Array.from({ length: 8 }, (_, w) => {
      const days = (data?.activity ?? []).slice(w * 7, w * 7 + 7);
      return {
        start: days[0]?.[0] ?? w,
        chapters: days.reduce((a, d) => a + d[1], 0),
        episodes: days.reduce((a, d) => a + d[2], 0),
      };
    }),
  );
  const charts = $derived([
    {
      key: 'chapters',
      label: 'Chapters read',
      total: weeks.reduce((a, w) => a + w.chapters, 0),
      max: Math.max(1, ...weeks.map((w) => w.chapters)),
      color: 'var(--mode-manga)',
    },
    {
      key: 'episodes',
      label: 'Episodes watched',
      total: weeks.reduce((a, w) => a + w.episodes, 0),
      max: Math.max(1, ...weeks.map((w) => w.episodes)),
      color: 'var(--mode-anime)',
    },
  ]);
  const week = (ms: number) => new Date(ms).toLocaleDateString([], { month: 'short', day: 'numeric' });

  const href = (i: DashboardItem) =>
    i.owner === 'manga' ? mangaHref(i.localId) : mediaHref(i.kind as 'anime' | 'tv' | 'movie', i.localId);
  const posterKind = (i: DashboardItem) => (i.kind === 'tv' ? 'tv' : i.kind === 'movie' ? 'movie' : i.kind);

  async function catchUp(i: DashboardItem) {
    const p = Math.max(...i.links.map((l) => l.entry.progress));
    try {
      const n = await trackingApi.catchUp(i.owner === 'manga' ? 'manga' : 'media', i.localId, p);
      ui.toast({
        title: `Marked ${n} as ${i.owner === 'manga' ? 'read' : 'watched'}`,
        detail: libraryTitle(i.title, i.kind),
        icon: 'list-checks',
      });
      await load();
    } catch (e) {
      ui.toast({ title: "Couldn't catch up", detail: errorText(e), tone: 'danger', icon: 'alert' });
    }
  }
</script>

<Page title="Tracking" subtitle="Everything you track, across trackers">
  {#snippet actions()}
    <Button variant="secondary" icon="settings" onclick={() => goto('/settings/tracking')}>Trackers</Button>
  {/snippet}

  {#if data && !loggedIn.length && !data.items.length}
    <section class="connect">
      <div class="stack" aria-hidden="true">
        {#each data.trackers as t (t.tracker)}<TrackerMark
            tracker={t.tracker}
            short={t.short}
            color={t.color}
            size={44}
          />{/each}
      </div>
      <h2 class="t-title2">Connect a tracker</h2>
      <p class="t-2">
        AniList, MyAnimeList, Kitsu and MangaUpdates for manga and anime; Trakt and Simkl for movies and TV.
        Log in once and what you read and watch here moves your lists forward.
      </p>
      <Button variant="mode" size="lg" icon="user" onclick={() => goto('/settings/tracking')}>Log in</Button>
    </section>
  {:else if data && !data.items.length}
    <section class="connect">
      <span class="glyph"><Icon name="list-checks" size={28} /></span>
      <h2 class="t-title2">Nothing tracked yet</h2>
      <p class="t-2">
        Open a title and press Track, or link your whole library to {loggedIn.map((t) => t.name).join(', ')} in
        one go.
      </p>
      <Button variant="mode" onclick={() => goto('/settings/tracking')}>Track your library</Button>
    </section>
  {:else if data}
    <div class="tiles">
      <div class="tile">
        <span class="tl"><Icon name="list-checks" size={15} /> Tracked</span>
        <strong class="tabular">{data.items.length}</strong>
        <span class="marks">
          {#each loggedIn as t (t.tracker)}<TrackerMark
              tracker={t.tracker}
              short={t.short}
              color={t.color}
              size={18}
            />{/each}
        </span>
      </div>
      <button type="button" class="tile link" class:hot={behind > 0} onclick={() => (view = 'behind')}>
        <span class="tl"><Icon name="sparkles" size={15} /> Tracker ahead</span>
        <strong class="tabular">{behind}</strong>
        <span class="t-footnote t-2">{behind ? 'Catch up in one click' : 'All caught up'}</span>
      </button>
      <button type="button" class="tile link" class:warn={pending > 0} onclick={() => (view = 'issues')}>
        <span class="tl"><Icon name="cloud" size={15} /> Waiting to sync</span>
        <strong class="tabular">{pending}</strong>
        <span class="t-footnote t-2">
          {pending ? `${data.failed} need attention` : 'Everything is synced'}
        </span>
      </button>
      {#each charts as c (c.key)}
        <figure class="tile chart" style:--bar={c.color}>
          <figcaption class="tl">{c.label} <span class="t-2">· 8 weeks</span></figcaption>
          <strong class="tabular">{c.total}</strong>
          <div class="bars">
            {#each weeks as w (w.start)}
              {@const v = c.key === 'chapters' ? w.chapters : w.episodes}
              <span class="bar" style:height="{Math.max(6, (v / c.max) * 100)}%" title="{week(w.start)}: {v}"
              ></span>
            {/each}
          </div>
        </figure>
      {/each}
    </div>

    <div class="filters">
      <Segmented
        label="Show"
        bind:value={view}
        options={[
          { value: 'all', label: 'All' },
          { value: 'behind', label: 'Behind' },
          { value: 'issues', label: 'Sync issues' },
        ]}
      />
      <Segmented
        label="Kind"
        bind:value={kind}
        options={[
          { value: 'all', label: 'Everything' },
          { value: 'manga', label: 'Manga' },
          { value: 'anime', label: 'Anime' },
          { value: 'video', label: 'Movies & TV' },
        ]}
      />
      {#if pending > 0}
        <span class="grow"></span>
        <Button size="sm" icon="retry" onclick={() => void trackingApi.retryAll().then(load)}>
          Retry all
        </Button>
      {/if}
    </div>

    <ul class="list">
      {#each items as i (i.owner + i.localId)}
        <li>
          <a class="item" href={href(i)}>
            <span class="cv">
              <Poster
                src={i.cover}
                title={libraryTitle(i.title, i.kind)}
                kind={posterKind(i)}
                rounded={false}
              />
            </span>
            <span class="main">
              <strong class="clamp-1">{libraryTitle(i.title, i.kind)}</strong>
              <span class="links">
                {#each i.links as l (l.tracker)}
                  {@const t = tracker(l.tracker)}
                  <span class="lk" class:bad={l.state === 'failed'} title={l.error ?? undefined}>
                    {#if t}<TrackerMark tracker={t.tracker} short={t.short} color={t.color} size={16} />{/if}
                    <span>{l.statusTitle}</span>
                    <span class="sep"></span>
                    <span class="tabular">{l.progressLabel}</span>
                    {#if l.scoreLabel}<span class="sep"></span><span class="tabular">
                        {l.scoreLabel}
                      </span>{/if}
                    {#if l.state === 'queued'}<span class="w">
                        <Icon name="clock" size={12} />
                      </span>{:else if l.state === 'failed'}<Icon name="alert" size={12} />{/if}
                  </span>
                {/each}
              </span>
            </span>
            <span class="here t-footnote">
              <span class="t-3">Here</span>
              <span class="tabular">{i.localLabel}</span>
            </span>
          </a>
          <span class="act">
            {#if i.behindBy > 0}
              <Button size="sm" variant="mode" onclick={() => catchUp(i)}>Catch up {i.behindBy}</Button>
            {:else if issues(i)}
              {@const l = i.links.find((x) => x.state !== 'synced')!}
              {#if l.failure === 'login'}
                <Button
                  size="sm"
                  variant="secondary"
                  onclick={() => goto(`/settings/tracking?login=${l.tracker}`)}
                >
                  Log in again
                </Button>
              {:else}
                <Button
                  size="sm"
                  variant="secondary"
                  icon="retry"
                  onclick={() =>
                    void trackingApi
                      .retry(i.owner === 'manga' ? 'manga' : 'media', i.localId, l.tracker)
                      .then(load)}
                >
                  Retry
                </Button>
              {/if}
            {/if}
          </span>
        </li>
      {:else}
        <li class="none t-2">
          {view === 'behind'
            ? 'No tracker is ahead of you.'
            : view === 'issues'
              ? 'No sync issues.'
              : 'Nothing here.'}
        </li>
      {/each}
    </ul>
  {/if}
</Page>

<style>
  .connect {
    display: flex;
    flex-direction: column;
    align-items: center;
    gap: 12px;
    max-width: 520px;
    margin: 40px auto;
    padding: 36px 32px;
    border-radius: 24px;
    background: var(--color-card);
    box-shadow: 0 0 0 0.5px var(--color-hairline);
    text-align: center;
  }
  .connect h2,
  .connect p {
    margin: 0;
  }
  .connect p {
    margin-bottom: 8px;
  }
  .glyph {
    display: grid;
    place-items: center;
    width: 56px;
    height: 56px;
    border-radius: 16px;
    color: var(--mode-accent);
    background: color-mix(in srgb, var(--mode-accent) 14%, transparent);
  }
  .stack {
    display: flex;
    margin-bottom: 6px;
  }
  .stack :global(.mark) {
    margin-left: -10px;
    box-shadow: 0 0 0 3px var(--color-card);
  }
  .stack :global(.mark:first-child) {
    margin-left: 0;
  }
  .tiles {
    display: grid;
    grid-template-columns: repeat(12, minmax(0, 1fr));
    gap: 12px;
    margin-bottom: 22px;
  }
  .tile {
    display: flex;
    flex-direction: column;
    gap: 4px;
    min-width: 0;
    margin: 0;
    padding: 14px 16px;
    border: none;
    border-radius: 18px;
    background: var(--color-card);
    box-shadow: 0 0 0 0.5px var(--color-hairline);
    color: inherit;
    font: inherit;
    text-align: left;
  }
  .tile {
    grid-column: span 2;
  }
  .tile.chart {
    grid-column: span 3;
  }
  .tile.link {
    cursor: pointer;
    transition: transform 160ms var(--ease-spring);
  }
  .tile.link:hover {
    transform: translateY(-2px);
  }
  .tl {
    display: inline-flex;
    align-items: center;
    gap: 6px;
    font-size: 12.5px;
    font-weight: 600;
    color: var(--color-text-2);
  }
  .tile strong {
    font-size: 30px;
    font-weight: 800;
    letter-spacing: -0.02em;
    line-height: 1.1;
  }
  .tile.hot strong {
    color: var(--mode-accent);
  }
  .tile.warn strong {
    color: var(--color-warning);
  }
  .marks {
    display: flex;
    gap: 4px;
    min-height: 18px;
  }
  .chart {
    gap: 2px;
  }
  .bars {
    display: flex;
    align-items: flex-end;
    gap: 5px;
    height: 36px;
    margin-top: 4px;
  }
  .bar {
    flex: 1;
    border-radius: 4px 4px 2px 2px;
    background: var(--bar);
    opacity: 0.85;
  }
  .bar:last-child {
    opacity: 1;
  }
  .filters {
    display: flex;
    align-items: center;
    gap: 12px;
    flex-wrap: wrap;
    margin-bottom: 12px;
  }
  .grow {
    flex: 1;
  }
  .list {
    list-style: none;
    margin: 0;
    padding: 4px;
    display: flex;
    flex-direction: column;
    border-radius: 18px;
    background: var(--color-card);
    box-shadow: 0 0 0 0.5px var(--color-hairline);
  }
  li {
    display: flex;
    align-items: center;
    gap: 8px;
    padding-right: 10px;
    border-radius: 14px;
  }
  li + li {
    box-shadow: 0 -0.5px 0 var(--color-separator);
  }
  .item {
    flex: 1;
    min-width: 0;
    display: flex;
    align-items: center;
    gap: 14px;
    padding: 8px 10px;
    border-radius: 14px;
    color: inherit;
    text-decoration: none;
  }
  .item:hover {
    background: var(--color-hover);
  }
  .cv {
    width: 42px;
    flex: none;
    border-radius: 7px;
    overflow: hidden;
    box-shadow: 0 0 0 0.5px var(--color-hairline);
  }
  .main {
    flex: 1;
    min-width: 0;
    display: flex;
    flex-direction: column;
    gap: 6px;
  }
  .links {
    display: flex;
    flex-wrap: wrap;
    gap: 6px;
  }
  .lk {
    display: inline-flex;
    align-items: center;
    gap: 6px;
    height: 24px;
    padding: 0 9px 0 4px;
    border-radius: 12px;
    background: var(--color-fill);
    font-size: 12px;
    font-weight: 600;
    color: var(--color-text-2);
  }
  .lk :global(.mark) {
    border-radius: 50%;
  }
  .lk.bad {
    color: var(--color-danger);
    background: color-mix(in srgb, var(--color-danger) 10%, transparent);
  }
  .sep {
    width: 3px;
    height: 3px;
    border-radius: 50%;
    background: var(--color-text-3);
  }
  .w {
    color: var(--color-warning);
    display: inline-flex;
  }
  .here {
    display: flex;
    flex-direction: column;
    align-items: flex-end;
    flex: none;
    font-weight: 600;
  }
  .t-3 {
    color: var(--color-text-3);
    font-weight: 500;
  }
  .act {
    flex: none;
    min-width: 0;
  }
  .none {
    padding: 18px 14px;
  }
  @media (max-width: 1180px) {
    .tile {
      grid-column: span 4;
    }
    .tile.chart {
      grid-column: span 6;
    }
  }
</style>
