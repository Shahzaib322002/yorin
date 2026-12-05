<script lang="ts">
  import MangaCard from '$lib/manga/MangaCard.svelte';
  import { mangaHref } from '$lib/manga/stores.svelte';
  import { cardHref, interceptOpen } from '$lib/media/open';
  import type { SearchHit } from './grouping';

  /** One search result poster: opens a library title, a source manga, or a provider's card. */
  let { hit, onopen }: { hit: SearchHit; onopen?: () => void } = $props();
</script>

{#if hit.type === 'media'}
  <div
    onclickcapture={(e) => {
      onopen?.();
      interceptOpen(hit.card)(e);
    }}
    role="presentation"
  >
    <MangaCard
      id={hit.key}
      title={hit.title}
      thumbnailUrl={hit.thumb}
      href={cardHref(hit.card)}
      subtitle={hit.caption ?? undefined}
      inLibrary={hit.card.inLibrary}
    />
  </div>
{:else if hit.type === 'manga'}
  <div onclickcapture={() => onopen?.()} role="presentation">
    <MangaCard
      id={hit.manga.id}
      title={hit.title}
      thumbnailUrl={hit.thumb}
      href={mangaHref(hit.manga.id)}
      inLibrary={hit.manga.inLibrary}
    />
  </div>
{:else}
  <div onclickcapture={() => onopen?.()} role="presentation">
    <MangaCard
      id={hit.key}
      title={hit.title}
      thumbnailUrl={hit.thumb}
      href={hit.href}
      subtitle={hit.caption ?? undefined}
    />
  </div>
{/if}
