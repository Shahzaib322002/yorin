<script lang="ts">
  import CrescentO from '$lib/brand/CrescentO.svelte';
  import Seo from './Seo.svelte';

  /** The not-found / error screen, used by +error.svelte and the prerendered /404 page (404.html). */
  let { status = 404, path = '/404' }: { status?: number; path?: string } = $props();
  const notFound = $derived(status === 404);
</script>

<Seo title={notFound ? 'Page not found' : 'Something went wrong'} {path} noindex />

<div class="container wrap">
  <div class="mark"><CrescentO size={96} label="" /></div>
  <p class="eyebrow">{status}</p>
  <h1>{notFound ? 'Lost in the night.' : 'Something went wrong.'}</h1>
  <p class="lede">
    {notFound ? 'This page doesn’t exist, or it moved.' : 'Please try again in a moment.'}
  </p>
  <div class="ctas">
    <a class="btn btn-primary" href="/">Back to Yorin</a>
    <a class="btn btn-ghost" href="/download">Download</a>
  </div>
</div>

<style>
  .wrap {
    min-height: 62vh;
    display: grid;
    justify-items: center;
    align-content: center;
    text-align: center;
    gap: var(--space-4);
    padding-block: var(--space-11);
  }
  .mark {
    margin-bottom: var(--space-4);
    opacity: 0.9;
  }
  h1 {
    font-size: clamp(36px, 5vw, 56px);
    letter-spacing: -0.03em;
  }
  .ctas {
    display: flex;
    gap: var(--space-3);
    margin-top: var(--space-4);
    flex-wrap: wrap;
    justify-content: center;
  }
</style>
