<script lang="ts">
  import Artwork from '$lib/ds/components/Artwork.svelte';
  import Badge from '$lib/ds/components/Badge.svelte';
  import Icon from '$lib/ds/components/Icon.svelte';
  import { formatLeft, sampleCast, titles, type Title } from '$lib/mock/data';
  import { ui } from '$lib/stores/ui.svelte';
  import PosterCard from '$lib/components/PosterCard.svelte';
  import Shelf from '$lib/components/Shelf.svelte';
  import MetaLine from '$lib/components/title/MetaLine.svelte';
  import TitleActions from '$lib/components/title/TitleActions.svelte';

  /** The movie page: a letterboxed cinematic frame, one Play button, then where to watch and who is in it. */
  let { item }: { item: Title } = $props();
  const runtime = $derived(item.runtime ? `${Math.floor(item.runtime / 60)} h ${item.runtime % 60} min` : '');
  const streams = [
    {
      name: '1080p · WEB-DL',
      detail: 'Example Streams · 2.1 GB · English, Japanese subtitles',
      badge: 'Best match',
    },
    { name: '2160p · HDR', detail: 'Example Streams · 14.8 GB · English', badge: '4K' },
    { name: '720p', detail: 'Example Streams · 1.1 GB · English', badge: '' },
  ];
  const more = $derived(titles.filter((t) => (t.kind === 'movie' || t.kind === 'tv') && t.id !== item.id));
</script>

<section class="cinema">
  <div class="frame" aria-hidden="true">
    <Artwork seed={item.id + '-still'} ratio="21 / 9" rounded={false} />
  </div>
  <div class="shade" aria-hidden="true"></div>
  <div class="body">
    <span class="eyebrow"><Icon name="film" size={14} stroke={2.2} /> Movie · {item.by}</span>
    <h1 class="title">{item.title}</h1>
    <MetaLine score={item.score} parts={[String(item.year), runtime, item.genres.join(', ')]} />
    <p class="synopsis">{item.synopsis}</p>
    <TitleActions {item} glass primary={item.left ? `Resume · ${formatLeft(item.left)}` : 'Play'} />
  </div>
</section>

<div class="content">
  <section class="where">
    <h2 class="t-title3">Where to watch</h2>
    <div class="streams">
      {#each streams as s, i (s.name)}
        <button
          type="button"
          class="stream"
          onclick={() => ui.toast({ title: 'The player arrives in M2', detail: s.name })}
        >
          <span class="si"><Icon name={i === 0 ? 'play' : 'film'} size={16} fill={i === 0} /></span>
          <span class="st"><strong>{s.name}</strong><span>{s.detail}</span></span>
          {#if s.badge}<Badge tone={i === 0 ? 'mode' : 'neutral'}>{s.badge}</Badge>{/if}
        </button>
      {/each}
    </div>
    <p class="t-footnote t-3">Streams come from the Stremio add-ons you install. Yorin hosts nothing.</p>
  </section>

  <section>
    <h2 class="t-title3">Cast & crew</h2>
    <div class="cast">
      {#each [{ name: item.by, role: 'Director' }, ...sampleCast.slice(0, 5)] as c (c.name)}
        <div class="person">
          <span class="avatar" style:--h={(c.name.length * 53) % 360}>
            {c.name
              .split(' ')
              .map((w) => w[0])
              .join('')
              .slice(0, 2)}
          </span>
          <span class="pn">{c.name}</span>
          <span class="pr">{c.role}</span>
        </div>
      {/each}
    </div>
  </section>

  <Shelf title="More like this">
    {#each more as m (m.id)}<PosterCard
        item={m}
        width={150}
        subtitle={`${m.year} · ${m.kind === 'tv' ? 'Series' : 'Movie'}`}
      />{/each}
  </Shelf>
</div>

<style>
  .cinema {
    position: relative;
    height: max(520px, 72vh);
    overflow: hidden;
    color: #fff;
    isolation: isolate;
    background: #000;
  }
  .frame {
    position: absolute;
    inset: 0;
    z-index: -2;
    filter: contrast(1.06) saturate(0.92) sepia(0.1);
    animation: kenburns 24s ease-in-out infinite alternate;
  }
  .frame :global(.art) {
    height: 100%;
    aspect-ratio: auto !important;
  }
  @keyframes kenburns {
    to {
      transform: scale(1.06) translateX(-1.5%);
    }
  }
  .shade {
    position: absolute;
    inset: 0;
    z-index: -1;
    background:
      linear-gradient(180deg, rgb(0 0 0 / 0.45) 0%, transparent 18%, transparent 62%, var(--color-bg) 100%),
      linear-gradient(90deg, rgb(0 0 0 / 0.75) 0%, rgb(0 0 0 / 0.3) 45%, transparent 70%),
      radial-gradient(120% 90% at 70% 40%, transparent 40%, rgb(0 0 0 / 0.5) 100%);
  }
  .body {
    position: absolute;
    left: max(var(--page-x), calc((100% - var(--layout-contentMax)) / 2 + var(--page-x)));
    bottom: 72px;
    text-shadow: 0 1px 12px rgb(0 0 0 / 0.25);
    max-width: 620px;
    display: flex;
    flex-direction: column;
    gap: 12px;
    animation: yorin-fade-up 0.7s var(--ease-out) both;
  }
  .eyebrow {
    display: flex;
    align-items: center;
    gap: 6px;
    font-size: 12.5px;
    font-weight: 700;
    letter-spacing: 0.14em;
    text-transform: uppercase;
    color: var(--mode-glow);
  }
  .title {
    font-size: clamp(44px, 5.4vw, 80px);
    font-weight: 800;
    line-height: 0.98;
    letter-spacing: -0.035em;
    text-wrap: balance;
  }
  .synopsis {
    font-size: 16px;
    line-height: 1.5;
    opacity: 0.88;
    margin-bottom: 8px;
  }
  .content {
    padding: 8px var(--page-x) 72px;
    max-width: var(--layout-contentMax);
    margin: 0 auto;
    display: flex;
    flex-direction: column;
    gap: 44px;
  }
  .where {
    display: flex;
    flex-direction: column;
    gap: 14px;
    max-width: 760px;
  }
  .streams {
    display: flex;
    flex-direction: column;
    border-radius: var(--radius-lg);
    background: var(--color-card);
    overflow: hidden;
    box-shadow: 0 0 0 0.5px var(--color-hairline);
  }
  .stream {
    display: flex;
    align-items: center;
    gap: 14px;
    padding: 12px 16px;
    border: none;
    background: none;
    text-align: left;
    border-bottom: 0.5px solid var(--color-separator);
    transition: background var(--dur-fast);
  }
  .stream:last-child {
    border-bottom: none;
  }
  .stream:hover {
    background: var(--color-hover);
  }
  .si {
    display: grid;
    place-items: center;
    width: 36px;
    height: 36px;
    border-radius: 50%;
    background: color-mix(in srgb, var(--mode-accent) 16%, transparent);
    color: var(--mode-accent);
  }
  .st {
    flex: 1;
    display: flex;
    flex-direction: column;
  }
  .st span {
    font-size: 12.5px;
    color: var(--color-text-2);
  }
  .cast {
    display: flex;
    gap: 28px;
    margin-top: 16px;
    overflow-x: auto;
    padding-bottom: 4px;
  }
  .person {
    display: flex;
    flex-direction: column;
    align-items: center;
    gap: 4px;
    width: 110px;
    flex: none;
    text-align: center;
  }
  .avatar {
    display: grid;
    place-items: center;
    width: 84px;
    height: 84px;
    margin-bottom: 6px;
    border-radius: 50%;
    background: linear-gradient(140deg, hsl(var(--h) 45% 58%), hsl(calc(var(--h) + 40) 50% 32%));
    color: #fff;
    font-size: 22px;
    font-weight: 700;
    box-shadow: var(--shadow-2);
  }
  .pn {
    font-weight: 600;
    font-size: 13.5px;
  }
  .pr {
    font-size: 12px;
    color: var(--color-text-2);
  }
</style>
