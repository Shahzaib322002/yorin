<script lang="ts">
  import { page } from '$app/state';
  import MangaView from '$lib/manga/MangaView.svelte';

  const id = $derived(Number(page.params.id));
</script>

<div
  style:--mode-accent="var(--mode-manga)"
  style:--mode-glow="var(--mode-manga-glow)"
  style:--mode-on="var(--mode-manga-on)"
>
  {#key id}<MangaView {id} />{/key}
</div>
