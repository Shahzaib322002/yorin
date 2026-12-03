<script lang="ts">
  import Seo from '$lib/components/Seo.svelte';
</script>

<Seo
  title="Legal & disclaimer"
  path="/legal"
  description="Yorin hosts and distributes no content. Sources and add-ons are third-party. Yorin is not affiliated with any tracker or service it works with."
/>

<div class="container page">
  <header class="head">
    <p class="eyebrow">Legal</p>
    <h1>Disclaimer</h1>
    <p class="lede">What Yorin is, and what it isn’t.</p>
    <p class="updated">Last updated 30 November 2026</p>
  </header>

  <div class="prose">
    <h2>Yorin hosts no content</h2>
    <p>
      Yorin is an app for organising, reading and watching. It does not host, upload, store or distribute any
      manga, anime, films or TV shows, and it ships with none. The apps’ downloads contain no such works, and
      the screenshots on this website show only public-domain comics and works under Creative Commons
      licences, listed on the <a href="/credits">credits page</a>.
    </p>

    <h2>Sources and add-ons are third-party</h2>
    <p>
      Sources, extensions and Stremio add-ons are made and run by third parties, and you choose which ones to
      add. Yorin does not control, endorse or take responsibility for them or for what they provide. You are
      responsible for using them in line with the laws where you live and the terms of the services involved.
    </p>
    <p>
      If you believe content made available through a third-party source infringes your rights, please contact
      the operator of that source: Yorin cannot remove content it never had.
    </p>

    <h2>No affiliation</h2>
    <p>
      Yorin is an independent project. It is not affiliated with, endorsed by or sponsored by AniList,
      MyAnimeList, Kitsu, Trakt, Simkl, Stremio, OpenSubtitles, SideStore, Apple or Google. Their names are
      used only to describe what Yorin works with, and all trademarks belong to their owners.
    </p>

    <h2>Open source</h2>
    <ul>
      <li>
        Yorin for Android is based on <a href="https://github.com/mihonapp/mihon" rel="noopener">Mihon</a>,
        licensed under the Apache License 2.0.
      </li>
      <li>
        The fonts on this website, Outfit and Zen Kaku Gothic New, are licensed under the SIL Open Font
        License 1.1. Icons follow the Lucide set (ISC licence).
      </li>
    </ul>

    <h2>No warranty</h2>
    <p>
      Yorin is provided free of charge and “as is”, without warranty of any kind. Keep backups of anything you
      care about.
    </p>

    <h2>Contact</h2>
    <p>
      Yorin is made by the Yorin contributors. Reach us on
      <a href="https://discord.gg/T8rUAeHfu2" rel="noopener">Discord</a> or through
      <a href="https://github.com/yorinapp" rel="noopener">GitHub</a>, or email
      <a href="mailto:contact@yorin.app">contact@yorin.app</a>.
    </p>
  </div>
</div>

<style>
  .page {
    padding-top: clamp(32px, 6vw, 72px);
  }
  .head {
    display: grid;
    gap: var(--space-4);
    max-width: 720px;
    margin-bottom: var(--space-6);
  }
  h1 {
    font-size: clamp(38px, 5.6vw, 60px);
    letter-spacing: -0.035em;
  }
  .updated {
    font-size: 14px;
    color: var(--color-text-3);
  }
</style>
