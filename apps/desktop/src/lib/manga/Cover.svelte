<script lang="ts">
  import Poster from '$lib/ds/components/Poster.svelte';
  import type { PosterKind } from '$lib/ds/components/poster';

  /**
   * A cover image from the core (`yorin://…`) or a mock data URL. Missing or broken images show the shared tinted
   * placeholder (`Poster`); `seed` is kept for callers and is the placeholder's text when no title is given.
   */
  let {
    src,
    seed: _seed = '',
    title,
    kind = 'manga',
    alt = '',
    ratio = '2 / 3',
    icon,
  }: {
    src: string | null | undefined;
    seed?: string;
    title?: string | null;
    kind?: PosterKind;
    alt?: string;
    ratio?: string;
    icon?: boolean;
  } = $props();
</script>

<Poster {src} title={title ?? alt} {kind} {ratio} icon={icon ?? (!title && !alt)} />
