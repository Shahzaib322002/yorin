<script lang="ts">
  import MangaSources from '$lib/manga/MangaSources.svelte';
  import MediaSources from '$lib/media/MediaSources.svelte';
  import { settings } from '$lib/settings/settings.svelte';

  /** Sources for the current mode: manga extensions, or media sources + Stremio add-ons. */
</script>

{#if settings.value.mode === 'manga'}
  <MangaSources />
{:else}
  <MediaSources />
{/if}
