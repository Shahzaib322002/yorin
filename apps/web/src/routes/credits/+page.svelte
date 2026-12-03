<script lang="ts">
  import Seo from '$lib/components/Seo.svelte';
  import { credits } from '$lib/credits.ts';
</script>

<Seo
  title="Credits"
  path="/credits"
  description="The public-domain and Creative Commons works shown in Yorin's screenshots, with their authors and licences."
/>

<div class="container page">
  <header class="head">
    <p class="eyebrow">Credits</p>
    <h1>The works in our screenshots</h1>
    <p class="lede">
      Every screenshot on this site was taken in the real apps with works that are free to share: comics in
      the public domain, Pepper&amp;Carrot and the Blender open movies. Thank you to the artists who made them
      free.
    </p>
  </header>

  {#each credits as g, i (g.group)}
    <section class="group" aria-labelledby="credits-{i}">
      <h2 id="credits-{i}">{g.group}</h2>
      <ul class="list">
        {#each g.items as c (c.title)}
          <li class="card item">
            <div class="top">
              <a class="title" href={c.url} rel="noopener">{c.title}</a>
              <span class="year">{c.year}</span>
            </div>
            <p class="by">{c.author}</p>
            <p class="lic">
              {#if c.licenceUrl}
                <a href={c.licenceUrl} rel="noopener license">{c.licence}</a>
              {:else}
                {c.licence}
              {/if}
            </p>
            {#if c.note}<p class="note">{c.note}</p>{/if}
          </li>
        {/each}
      </ul>
    </section>
  {/each}

  <p class="fine">
    Posters and stills are the films’ own artwork, released with them under the same licences. Screenshots are
    cropped and resized; the works themselves are unchanged. Covers on Android come from the app’s Local
    source; film details and ratings are what the Cinemeta add-on returns. The Yorin apps ship none of these
    works.
  </p>
</div>

<style>
  .page {
    padding-top: clamp(32px, 6vw, 64px);
  }
  .head {
    max-width: 720px;
    margin-bottom: var(--space-9);
  }
  .head h1 {
    margin: var(--space-3) 0 var(--space-4);
    font-size: clamp(36px, 5vw, 52px);
    letter-spacing: -0.03em;
    line-height: 1.05;
  }
  .group + .group {
    margin-top: var(--space-9);
  }
  .group h2 {
    font-size: var(--text-title3);
    margin-bottom: var(--space-5);
  }
  .list {
    list-style: none;
    display: grid;
    grid-template-columns: repeat(auto-fill, minmax(260px, 1fr));
    gap: var(--space-4);
  }
  .item {
    padding: var(--space-5) var(--space-6);
    display: grid;
    gap: var(--space-1);
    align-content: start;
  }
  .top {
    display: flex;
    align-items: baseline;
    justify-content: space-between;
    gap: var(--space-3);
  }
  .title {
    font-weight: 600;
    font-size: 17px;
  }
  .title:hover {
    text-decoration: underline;
  }
  .year,
  .by,
  .note {
    color: var(--color-text-2);
    font-size: 14px;
  }
  .year {
    flex: none;
    color: var(--color-text-3);
  }
  .lic {
    font-size: 14px;
    font-weight: 600;
    color: var(--color-accent-text);
  }
  .lic a:hover {
    text-decoration: underline;
  }
  .note {
    margin-top: var(--space-2);
    color: var(--color-text-3);
  }
  .fine {
    margin-top: var(--space-9);
    max-width: 720px;
    font-size: 14px;
    color: var(--color-text-3);
  }
</style>
