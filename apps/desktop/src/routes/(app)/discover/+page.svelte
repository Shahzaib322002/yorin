<script lang="ts">
  import Button from '$lib/ds/components/Button.svelte';
  import IconButton from '$lib/ds/components/IconButton.svelte';
  import Poster from '$lib/ds/components/Poster.svelte';
  import Skeleton from '$lib/ds/components/Skeleton.svelte';
  import { reducedMotion } from '$lib/ds/components/motion';
  import Shelf from '$lib/components/Shelf.svelte';
  import { mediaApi } from '$lib/media';
  import type { MediaCard } from '$lib/media/types';
  import { modeInfo } from '$lib/nav';
  import { settings } from '$lib/settings/settings.svelte';
  import PageDots from '$lib/sheets/PageDots.svelte';
  import DiscoverPoster from '$lib/tracking/DiscoverPoster.svelte';
  import { openDiscover, startOfToday } from '$lib/tracking/open';
  import { displayTitle } from '$lib/tracking/titles';
  import { trackingApi, type AiringSlot, type DiscoverCard, type DiscoverRow } from '$lib/tracking';
  import { commands } from '$lib/ipc/bindings';
  import { isTauri } from '$lib/platform';
  import { ui } from '$lib/stores/ui.svelte';

  /**
   * Discover per mode: a hero carousel, then rows. Anime and manga come from AniList (trending, the season, coming
   * soon, favourites) with the week's airing schedule for anime; Movies & TV from Trakt (and TMDB with your key) plus
   * your Stremio catalogs. "Because you…" follows what you track. Rows are cached for 6 h in the core.
   */
  const mode = $derived(settings.value.mode);
  const info = $derived(modeInfo(mode));

  let rows = $state<DiscoverRow[]>([]);
  let because = $state<DiscoverCard[]>([]);
  let schedule = $state<AiringSlot[]>([]);
  /** "Remind me" (M4): AniList ids with a reminder. */
  let reminders = $state<number[]>([]);
  $effect(() => {
    if (isTauri)
      void commands
        .remindersList()
        .then((r) => (reminders = r.map((x) => x.anilistId)))
        .catch(() => {});
  });
  const anilistId = (it: AiringSlot) => Number(/anilist\.co\/anime\/(\d+)/.exec(it.item.url)?.[1] ?? 0);
  async function toggleReminder(it: AiringSlot) {
    const id = anilistId(it);
    if (!id || !isTauri) return;
    if (reminders.includes(id)) {
      await commands.reminderRemove(id);
      reminders = reminders.filter((x) => x !== id);
      ui.toast({ title: 'Reminder removed', detail: displayTitle(it.item) });
    } else {
      await commands.reminderSet({
        anilistId: id,
        title: displayTitle(it.item),
        episode: it.episode,
        airingAt: it.at,
      });
      reminders = [...reminders, id];
      ui.toast({
        title: `We'll remind you at ${time(it.at)}`,
        detail: `${displayTitle(it.item)} · Episode ${it.episode}`,
      });
    }
  }
  let loading = $state(true);
  let slide = $state(0);
  let paused = $state(false);
  let day = $state(0);

  const DAY = 86_400_000;
  const today = startOfToday();
  const days = Array.from({ length: 7 }, (_, i) => today + i * DAY);

  const asCard = (c: MediaCard): DiscoverCard => ({
    title: c.title,
    englishTitle: null,
    cover: c.thumbnailUrl,
    year: c.year,
    caption: c.caption,
    summary: null,
    kind: c.kind,
    card: c,
    query: c.title,
    url: '',
    because: null,
  });

  $effect(() => {
    const m = mode;
    let alive = true;
    loading = true;
    rows = [];
    because = [];
    slide = 0;
    void (async () => {
      const [r, b] = await Promise.all([
        trackingApi.discoverRows(m).catch(() => [] as DiscoverRow[]),
        trackingApi.because(m).catch(() => [] as DiscoverCard[]),
      ]);
      if (!alive) return;
      rows = r;
      because = b;
      loading = false;
      if (m === 'movies') {
        const extra = await mediaApi.sourceHome('stremio').catch(() => []);
        if (alive)
          rows = [
            ...rows,
            ...extra.slice(0, 4).map((x) => ({
              id: x.id,
              title: x.title,
              caption: x.caption,
              items: x.items.map(asCard),
            })),
          ];
      }
      if (m === 'anime') {
        schedule = await trackingApi.schedule(today, 7).catch(() => []);
      }
    })();
    return () => {
      alive = false;
    };
  });

  const featured = $derived((rows[0]?.items ?? []).filter((i) => i.cover).slice(0, 5));
  const current = $derived(featured.length ? featured[slide % featured.length] : null);
  const dayItems = $derived(schedule.filter((s) => s.at >= days[day]! && s.at < days[day]! + DAY));
  const countFor = (d: number) => schedule.filter((s) => s.at >= d && s.at < d + DAY).length;
  const time = (ms: number) => new Date(ms).toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' });

  $effect(() => {
    if (paused || reducedMotion() || featured.length < 2) return;
    const id = setInterval(() => (slide = (slide + 1) % featured.length), 6500);
    return () => clearInterval(id);
  });
</script>

<!-- svelte-ignore a11y_no_static_element_interactions -->
<div class="carousel {mode}" onmouseenter={() => (paused = true)} onmouseleave={() => (paused = false)}>
  {#if current}
    {#key current.title}
      <section class="hero">
        <div class="bg" aria-hidden="true">
          <Poster src={current.cover} ratio={null} rounded={false} bare />
        </div>
        <div class="scrim" aria-hidden="true"></div>
        <div class="content">
          <div class="cover">
            <Poster src={current.cover} title={displayTitle(current)} kind={current.kind} rounded={false} />
          </div>
          <div class="text">
            <span class="eyebrow">Trending in {info.label}</span>
            <h1 class="t-display title">{displayTitle(current)}</h1>
            {#if current.caption}<p class="meta">{current.caption}</p>{/if}
            {#if current.summary}<p class="syn clamp-3">{current.summary}</p>{/if}
            <div class="row">
              <Button
                variant="mode"
                size="lg"
                icon={current.card ? 'info' : 'search'}
                onclick={() => openDiscover(current)}
              >
                {current.card ? 'View' : 'Find a source'}
              </Button>
            </div>
          </div>
        </div>
      </section>
    {/key}
    {#if featured.length > 1}
      <div class="controls">
        <IconButton
          icon="back"
          label="Previous"
          variant="glass"
          onclick={() => (slide = (slide - 1 + featured.length) % featured.length)}
        />
        <div class="dots" style:--dots-on="#fff">
          <PageDots count={featured.length} index={slide % featured.length} onselect={(i) => (slide = i)} />
        </div>
        <IconButton
          icon="forward"
          label="Next"
          variant="glass"
          onclick={() => (slide = (slide + 1) % featured.length)}
        />
      </div>
    {/if}
  {:else}
    <section class="hero empty">
      <div class="content">
        {#if loading}
          <div class="text">
            <Skeleton width="40%" /><Skeleton width="60%" height="44px" /><Skeleton width="50%" />
          </div>
        {:else}
          <div class="text">
            <span class="eyebrow">Discover</span>
            <h1 class="t-display title">Nothing to show yet</h1>
            <p class="syn">
              Discover needs a connection the first time. Rows are kept for offline visits after that.
            </p>
          </div>
        {/if}
      </div>
    </section>
  {/if}
</div>

<div class="sections">
  {#if because.length}
    <Shelf title="Because you liked {because[0]?.because}" subtitle="From what you track">
      {#each because as item (item.title)}<DiscoverPoster {item} width={150} />{/each}
    </Shelf>
  {/if}

  {#each rows.slice(0, 1) as r (r.id)}
    <Shelf title={r.title} subtitle={r.caption ?? undefined}>
      {#each r.items as item, i (item.title + i)}<DiscoverPoster {item} width={168} rank={i + 1} />{/each}
    </Shelf>
  {/each}

  {#if mode === 'anime' && schedule.length}
    <section class="sched">
      <header>
        <h2 class="t-title3">Schedule</h2>
        <span class="t-footnote t-2">Times in your time zone · AniList</span>
      </header>
      <div class="week" role="tablist" aria-label="Day">
        {#each days as d, i (d)}
          <button
            type="button"
            role="tab"
            aria-selected={day === i}
            class:on={day === i}
            class:today={i === 0}
            onclick={() => (day = i)}
          >
            <span class="dn">
              {i === 0 ? 'Today' : new Date(d).toLocaleDateString([], { weekday: 'short' })}
            </span>
            <span class="dd tabular">{new Date(d).getDate()}</span>
            <span class="pips">
              {#each Array(Math.min(countFor(d), 8)) as _, k (k)}<i></i>{/each}
            </span>
          </button>
        {/each}
      </div>
      <div class="timeline">
        {#each dayItems as it (it.at + it.item.title)}
          <div class="slotwrap">
            <button type="button" class="slot" onclick={() => openDiscover(it.item)}>
              <span class="tm tabular">{time(it.at)}</span>
              <span class="line"></span>
              <span class="sn">{displayTitle(it.item)}</span>
              <span class="se">Episode {it.episode}</span>
            </button>
            {#if anilistId(it) && it.at > Date.now()}
              <IconButton
                icon="updates"
                size="sm"
                active={reminders.includes(anilistId(it))}
                label={reminders.includes(anilistId(it)) ? 'Reminder on' : 'Remind me'}
                onclick={() => void toggleReminder(it)}
              />
            {/if}
          </div>
        {:else}
          <p class="t-2 none">Nothing airs on this day.</p>
        {/each}
      </div>
    </section>
  {/if}

  {#each rows.slice(1) as r (r.id)}
    <Shelf title={r.title} subtitle={r.caption ?? undefined}>
      {#each r.items as item, i (item.title + i)}<DiscoverPoster {item} width={150} />{/each}
    </Shelf>
  {/each}

  {#if loading}
    {#each [0, 1] as k (k)}
      <div class="skel"><Skeleton width="180px" /><Skeleton height="220px" /></div>
    {/each}
  {/if}
</div>

<style>
  .carousel {
    position: relative;
  }
  .hero {
    position: relative;
    height: 480px;
    overflow: hidden;
    color: #fff;
    isolation: isolate;
  }
  .hero.empty {
    color: var(--color-text);
    height: 320px;
  }
  .bg {
    position: absolute;
    inset: -40px;
    opacity: 0.55;
    transform: scale(1.1);
  }
  .scrim {
    position: absolute;
    inset: 0;
    background:
      radial-gradient(
        120% 90% at 20% 100%,
        color-mix(in srgb, var(--mode-accent) 38%, transparent),
        transparent 60%
      ),
      linear-gradient(to right, rgb(8 8 12 / 0.92) 0%, rgb(8 8 12 / 0.6) 55%, rgb(8 8 12 / 0.3) 100%),
      linear-gradient(to top, var(--color-bg) 0%, transparent 35%);
  }
  .content {
    position: relative;
    height: 100%;
    display: flex;
    align-items: flex-end;
    gap: 32px;
    padding: calc(var(--layout-titlebar) + 24px) var(--page-x) 56px;
    max-width: var(--layout-contentMax);
    margin: 0 auto;
  }
  .cover {
    width: 200px;
    border-radius: 14px;
    overflow: hidden;
    box-shadow: 0 24px 60px rgb(0 0 0 / 0.5);
    flex: none;
  }
  .text {
    display: flex;
    flex-direction: column;
    gap: 10px;
    min-width: 0;
    flex: 1;
  }
  .eyebrow {
    font-size: 12.5px;
    font-weight: 700;
    letter-spacing: 0.1em;
    text-transform: uppercase;
    opacity: 0.85;
  }
  .title {
    font-size: clamp(30px, 3.6vw, 52px);
    text-wrap: balance;
    margin: 0;
  }
  .meta {
    margin: 0;
    font-size: 14px;
    opacity: 0.85;
  }
  .syn {
    margin: 0;
    font-size: 15px;
    opacity: 0.88;
    max-width: 600px;
  }
  .row {
    display: flex;
    gap: 10px;
    margin-top: 6px;
  }
  .controls {
    position: absolute;
    right: var(--page-x);
    bottom: 60px;
    display: flex;
    align-items: center;
    gap: 12px;
  }
  .dots :global(button:not(.on)) {
    background: rgb(255 255 255 / 0.35);
  }
  .sections {
    padding: 8px var(--page-x) 72px;
    max-width: var(--layout-contentMax);
    margin: 0 auto;
    display: flex;
    flex-direction: column;
    gap: 44px;
  }
  .skel {
    display: flex;
    flex-direction: column;
    gap: 12px;
  }
  .sched header {
    display: flex;
    align-items: baseline;
    gap: 10px;
    margin-bottom: 14px;
  }
  .week {
    display: grid;
    grid-template-columns: repeat(7, 1fr);
    gap: 8px;
  }
  .week button {
    display: flex;
    flex-direction: column;
    align-items: center;
    gap: 2px;
    padding: 10px 0;
    border: none;
    border-radius: 14px;
    background: var(--color-fill);
    color: var(--color-text);
    cursor: pointer;
  }
  .week button:hover {
    background: var(--color-fill-2);
  }
  .week button.on {
    background: var(--mode-accent);
    color: #fff;
  }
  .dn {
    font-size: 12px;
    font-weight: 600;
    opacity: 0.8;
  }
  .dd {
    font-size: 20px;
    font-weight: 700;
  }
  .pips {
    display: flex;
    gap: 3px;
    height: 5px;
  }
  .pips i {
    width: 5px;
    height: 5px;
    border-radius: 50%;
    background: var(--mode-accent);
  }
  .on .pips i {
    background: #fff;
  }
  .timeline {
    margin-top: 14px;
    display: flex;
    flex-direction: column;
  }
  .slot {
    display: grid;
    grid-template-columns: 64px 24px 1fr auto;
    align-items: center;
    padding: 10px 8px;
    border: none;
    border-radius: 10px;
    background: none;
    color: inherit;
    font: inherit;
    text-align: left;
    cursor: pointer;
  }
  .slot:hover {
    background: var(--color-hover);
  }
  .tm {
    font-weight: 700;
  }
  .line {
    width: 8px;
    height: 8px;
    border-radius: 50%;
    background: var(--mode-accent);
  }
  .sn {
    font-weight: 600;
  }
  .se {
    color: var(--color-text-2);
    font-size: 13px;
  }
  .none {
    padding: 12px 8px;
  }
  .slotwrap {
    display: flex;
    align-items: center;
    gap: 4px;
  }
  .slotwrap .slot {
    flex: 1;
    min-width: 0;
  }
</style>
