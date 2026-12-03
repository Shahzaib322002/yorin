<script lang="ts">
  import { site } from '$lib/site.ts';

  /** Per-page title, description, canonical URL and Open Graph / Twitter card tags. */
  let {
    title,
    description = site.description,
    path,
    image = '/og.png',
    noindex = false,
  }: { title?: string; description?: string; path: string; image?: string; noindex?: boolean } = $props();

  const fullTitle = $derived(title ? `${title} · ${site.name}` : `${site.name} · ${site.tagline}`);
  const url = $derived(site.origin + path);
  const img = $derived(site.origin + image);
</script>

<svelte:head>
  <title>{fullTitle}</title>
  <meta name="description" content={description} />
  {#if noindex}
    <meta name="robots" content="noindex" />
  {:else}
    <link rel="canonical" href={url} />
  {/if}
  <meta property="og:type" content="website" />
  <meta property="og:site_name" content={site.name} />
  <meta property="og:title" content={fullTitle} />
  <meta property="og:description" content={description} />
  <meta property="og:url" content={url} />
  <meta property="og:image" content={img} />
  <meta property="og:image:width" content="1200" />
  <meta property="og:image:height" content="630" />
  <meta property="og:image:alt" content="Yorin: {site.tagline}" />
  <meta name="twitter:card" content="summary_large_image" />
  <meta name="twitter:title" content={fullTitle} />
  <meta name="twitter:description" content={description} />
  <meta name="twitter:image" content={img} />
</svelte:head>
