<script lang="ts">
  import CrescentO from '$lib/brand/CrescentO.svelte';
  import { links, site } from '$lib/site.ts';

  const year = 2026;
  const cols = [
    {
      title: 'Yorin',
      items: [
        { href: '/#modes', label: 'Features' },
        { href: '/download', label: 'Download' },
        { href: '/changelog', label: 'Changelog' },
        { href: '/guides/suwayomi', label: 'Suwayomi guide' },
        { href: '/#faq', label: 'FAQ' },
      ],
    },
    {
      title: 'Releases',
      items: [
        { href: links.iosReleases, label: 'iPhone on GitHub' },
        { href: links.androidReleases, label: 'Android on GitHub' },
        { href: links.desktopReleases, label: 'Desktop on GitHub' },
      ],
    },
    {
      title: 'Community',
      items: [
        { href: links.discord, label: 'Discord' },
        { href: links.github, label: 'GitHub' },
      ],
    },
    {
      title: 'About',
      items: [
        { href: '/privacy', label: 'Privacy' },
        { href: '/legal', label: 'Legal & disclaimer' },
        { href: '/credits', label: 'Credits' },
      ],
    },
  ];
</script>

<footer>
  <div class="container">
    <div class="top">
      <div class="about">
        <a class="brand" href="/" aria-label="Yorin home">
          <CrescentO size={36} label="" />
          <span>
            <strong>{site.name}</strong>
            <span class="jp" lang="ja">{site.kana}</span>
          </span>
        </a>
        <p>{site.tagline}</p>
        <p class="small">Yorin hosts no content. Sources and add-ons are third-party and added by you.</p>
      </div>
      {#each cols as col (col.title)}
        <nav aria-label={col.title}>
          <h2>{col.title}</h2>
          <ul>
            {#each col.items as item (item.href)}
              <li><a href={item.href}>{item.label}</a></li>
            {/each}
          </ul>
        </nav>
      {/each}
    </div>
    <div class="bottom">
      <span>© {year} {site.handle}</span>
      <span>No cookies, no analytics.</span>
    </div>
  </div>
</footer>

<style>
  footer {
    margin-top: var(--space-11);
    border-top: 1px solid var(--color-hairline);
    padding: var(--space-10) 0 calc(var(--space-7) + env(safe-area-inset-bottom));
    font-size: 15px;
  }
  .top {
    display: grid;
    grid-template-columns: 1.6fr repeat(4, 1fr);
    gap: var(--space-8);
  }
  .brand {
    display: inline-flex;
    align-items: center;
    gap: 12px;
    margin-bottom: var(--space-4);
  }
  .brand strong {
    font-size: 19px;
    font-weight: 650;
    letter-spacing: -0.01em;
  }
  .jp {
    margin-left: 6px;
    font-family: var(--font-jp);
    color: var(--color-text-3);
  }
  .about p {
    color: var(--color-text-2);
    max-width: 320px;
  }
  .about .small {
    margin-top: var(--space-3);
    font-size: 13px;
    color: var(--color-text-3);
  }
  h2 {
    font-size: 13px;
    font-weight: 600;
    letter-spacing: 0.1em;
    text-transform: uppercase;
    color: var(--color-text-3);
    margin-bottom: var(--space-4);
  }
  ul {
    list-style: none;
    display: grid;
    gap: var(--space-3);
  }
  nav a {
    color: var(--color-text-2);
    transition: color var(--dur-base);
  }
  nav a:hover {
    color: var(--color-text);
  }
  .bottom {
    display: flex;
    justify-content: space-between;
    gap: var(--space-4);
    flex-wrap: wrap;
    margin-top: var(--space-10);
    padding-top: var(--space-6);
    border-top: 1px solid var(--color-hairline);
    font-size: 13px;
    color: var(--color-text-3);
  }
  @media (max-width: 860px) {
    .top {
      grid-template-columns: 1fr 1fr;
    }
    .about {
      grid-column: 1 / -1;
    }
  }
</style>
