<script lang="ts">
  import { page } from '$app/state';
  import CrescentO from '$lib/brand/CrescentO.svelte';
  import Wordmark from '$lib/brand/Wordmark.svelte';
  import { links, nav } from '$lib/site.ts';
  import Icon from './Icon.svelte';
  import ThemeToggle from './ThemeToggle.svelte';

  let scrolled = $state(false);
  $effect(() => {
    const onScroll = () => (scrolled = window.scrollY > 8);
    onScroll();
    window.addEventListener('scroll', onScroll, { passive: true });
    return () => window.removeEventListener('scroll', onScroll);
  });

  const isCurrent = (href: string) => !href.includes('#') && page.url.pathname === href;
</script>

<a class="skip" href="#main">Skip to content</a>
<header class:scrolled>
  <div class="container bar">
    <a class="brand" href="/" aria-label="Yorin home">
      <CrescentO size={30} label="" />
      <span class="wm"><Wordmark height={19} label="Yorin" /></span>
    </a>
    <nav aria-label="Main">
      <ul>
        {#each nav as item (item.href)}
          <li>
            <a href={item.href} aria-current={isCurrent(item.href) ? 'page' : undefined}>{item.label}</a>
          </li>
        {/each}
      </ul>
    </nav>
    <div class="actions">
      <a
        class="icon-btn community"
        href={links.discord}
        rel="noopener"
        aria-label="Yorin on Discord"
        title="Discord"
      >
        <Icon name="discord" size={18} />
      </a>
      <a
        class="icon-btn community"
        href={links.github}
        rel="noopener"
        aria-label="Yorin on GitHub"
        title="GitHub"
      >
        <Icon name="github" size={18} />
      </a>
      <ThemeToggle />
      <a class="btn btn-primary btn-sm" href="/download">Download</a>
    </div>
  </div>
</header>

<style>
  .skip {
    position: absolute;
    left: 12px;
    top: -60px;
    z-index: 100;
    padding: 10px 14px;
    border-radius: var(--radius-md);
    background: var(--color-primary);
    color: var(--color-on-primary);
    font-weight: 600;
  }
  .skip:focus {
    top: 12px;
  }
  header {
    position: sticky;
    top: 0;
    z-index: 50;
    height: var(--header-h);
    border-bottom: 1px solid transparent;
    transition:
      background-color var(--dur-slow) var(--ease-out),
      border-color var(--dur-slow) var(--ease-out);
  }
  header.scrolled {
    background: var(--color-glass);
    border-bottom-color: var(--color-hairline);
    -webkit-backdrop-filter: saturate(160%) blur(18px);
    backdrop-filter: saturate(160%) blur(18px);
  }
  .bar {
    height: 100%;
    display: flex;
    align-items: center;
    gap: var(--space-6);
  }
  .brand {
    display: flex;
    align-items: center;
    gap: 10px;
    color: var(--color-text);
    border-radius: var(--radius-sm);
  }
  .wm {
    padding-top: 3px;
  }
  nav {
    margin-left: auto;
  }
  nav ul {
    display: flex;
    gap: var(--space-1);
    list-style: none;
  }
  nav a {
    display: block;
    padding: 8px 12px;
    border-radius: var(--radius-pill);
    font-size: 15px;
    font-weight: 500;
    color: var(--color-text-2);
    transition:
      color var(--dur-base),
      background-color var(--dur-base);
  }
  nav a:hover,
  nav a[aria-current='page'] {
    color: var(--color-text);
    background: var(--color-fill);
  }
  .actions {
    display: flex;
    align-items: center;
    gap: var(--space-2);
  }
  .icon-btn {
    display: grid;
    place-items: center;
    width: 38px;
    height: 38px;
    border-radius: var(--radius-pill);
    color: var(--color-text-2);
    transition:
      color var(--dur-base),
      background-color var(--dur-base);
  }
  .icon-btn:hover {
    color: var(--color-text);
    background: var(--color-fill);
  }
  @media (max-width: 960px) {
    .bar {
      gap: var(--space-4);
    }
    nav a {
      padding: 8px 10px;
    }
  }
  @media (max-width: 760px) {
    nav {
      display: none;
    }
    .actions {
      margin-left: auto;
    }
  }
  @media (max-width: 420px) {
    .community {
      display: none;
    }
  }
</style>
