<script lang="ts">
  import Icon, { type IconName } from '$lib/components/Icon.svelte';
  import Seo from '$lib/components/Seo.svelte';
  import { countByPlatform, formatDate, versionLabel } from '$lib/releases.ts';
  import { links, platformLabels, type Platform } from '$lib/site.ts';

  let { data } = $props();

  type Filter = 'all' | Platform;
  const filters: { id: Filter; label: string }[] = [
    { id: 'all', label: 'All' },
    { id: 'ios', label: platformLabels.ios },
    { id: 'android', label: platformLabels.android },
    { id: 'desktop', label: platformLabels.desktop },
  ];
  const platformIcon: Record<Platform, IconName> = { ios: 'phone', android: 'phone', desktop: 'monitor' };
  const counts = $derived(countByPlatform(data.entries.map((e) => e.release)));

  // Every entry is in the prerendered HTML. The filter buttons appear once JavaScript runs and only hide entries.
  let enhanced = $state(false);
  let filter = $state<Filter>('all');
  $effect(() => {
    enhanced = true;
    const wanted = new URLSearchParams(location.search).get('platform');
    if (filters.some((f) => f.id === wanted)) filter = wanted as Filter;
  });

  function choose(id: Filter) {
    filter = id;
    const url = new URL(location.href);
    if (id === 'all') url.searchParams.delete('platform');
    else url.searchParams.set('platform', id);
    history.replaceState(history.state, '', url);
  }

  const status = $derived(
    filter === 'all'
      ? `Showing all ${counts.all} releases`
      : `Showing ${counts[filter]} ${platformLabels[filter]} release${counts[filter] === 1 ? '' : 's'}`,
  );
</script>

<Seo
  title="Changelog"
  path="/changelog"
  description="What changed in each Yorin release for iPhone (iOS), Android phones and TVs, and the desktop app for Mac, Windows and Linux."
/>

<div class="container page">
  <header class="head">
    <p class="eyebrow">Changelog</p>
    <h1>What’s new in Yorin</h1>
    <p class="lede">Release notes for iOS, Android and desktop, newest first.</p>
  </header>

  {#if data.entries.length}
    <div class="filter-bar">
      {#if enhanced}
        <div class="filters" role="group" aria-label="Show releases for">
          {#each filters as f (f.id)}
            <button
              type="button"
              class="chip"
              aria-pressed={filter === f.id}
              disabled={f.id !== 'all' && counts[f.id] === 0}
              onclick={() => choose(f.id)}
            >
              {f.label}<span class="count" aria-hidden="true">{counts[f.id]}</span>
            </button>
          {/each}
        </div>
        <p class="visually-hidden" role="status">{status}</p>
      {/if}
    </div>

    <ol class="timeline">
      {#each data.entries as e (e.release.platform + e.release.version + e.release.build)}
        {@const p = e.release.platform}
        <li class="entry" hidden={filter !== 'all' && filter !== p}>
          <div class="when">
            <time datetime={e.release.date ?? undefined}>{formatDate(e.release.date)}</time>
            <span class="pill {p}">
              <Icon name={platformIcon[p]} size={13} stroke={2} />
              {platformLabels[p]}
            </span>
          </div>
          <article class="card body">
            <header>
              <h2>
                <span class="visually-hidden">{platformLabels[p]}</span>
                {versionLabel(e.release)}{#if e.release.title}<span class="title">
                    {e.release.title}
                  </span>{/if}
              </h2>
              <a
                href={e.release.url}
                rel="noopener"
                aria-label="{platformLabels[p]} release {versionLabel(e.release)} on GitHub"
              >
                GitHub <Icon name="external" size={14} />
              </a>
            </header>
            {#if e.html}
              <div class="notes">
                <!-- eslint-disable-next-line svelte/no-at-html-tags -- escaped by renderMarkdown -->
                {@html e.html}
              </div>
            {:else}
              <p class="notes quiet">Fixes and improvements. Details are on GitHub.</p>
            {/if}
          </article>
        </li>
      {/each}
    </ol>
  {:else}
    <div class="card empty">
      <p>The release notes could not be loaded when this page was built. They are always on GitHub:</p>
      <p>
        <a class="btn btn-ghost btn-sm" href={links.iosReleases} rel="noopener">iOS releases</a>
        <a class="btn btn-ghost btn-sm" href={links.androidReleases} rel="noopener">Android releases</a>
        <a class="btn btn-ghost btn-sm" href={links.desktopReleases} rel="noopener">Desktop releases</a>
      </p>
    </div>
  {/if}
</div>

<style>
  .page {
    padding-top: clamp(32px, 6vw, 72px);
  }
  .head {
    display: grid;
    gap: var(--space-4);
    margin-bottom: var(--space-8);
  }
  h1 {
    font-size: clamp(40px, 6vw, 64px);
    letter-spacing: -0.035em;
  }
  /* Reserves the row so the timeline doesn't move when the buttons appear. */
  .filter-bar {
    min-height: 36px;
    margin-bottom: var(--space-7);
  }
  .filters {
    display: flex;
    flex-wrap: wrap;
    gap: var(--space-2);
  }
  .filters .chip {
    height: 36px;
    padding: 0 14px 0 16px;
    gap: 8px;
    cursor: pointer;
  }
  .filters .chip:hover:not(:disabled) {
    background: var(--color-fill-2);
  }
  .filters .chip:disabled {
    opacity: 0.45;
    cursor: default;
  }
  .filters .chip[aria-pressed='true'] {
    background: var(--color-text);
    color: var(--color-bg);
    border-color: transparent;
  }
  .count {
    font-size: 12px;
    font-weight: 600;
    opacity: 0.6;
    font-variant-numeric: tabular-nums;
  }
  .entry[hidden] {
    display: none;
  }
  .timeline {
    list-style: none;
    display: grid;
    gap: var(--space-6);
  }
  .entry {
    display: grid;
    grid-template-columns: 160px 1fr;
    gap: var(--space-6);
  }
  .when {
    display: grid;
    align-content: start;
    justify-items: start;
    gap: var(--space-2);
    padding-top: var(--space-6);
    font-size: 14px;
    color: var(--color-text-3);
    position: sticky;
    top: calc(var(--header-h) + 8px);
    align-self: start;
  }
  .pill {
    display: inline-flex;
    align-items: center;
    gap: 5px;
    font-size: 12px;
    font-weight: 600;
    padding: 3px 9px;
    border-radius: var(--radius-pill);
    background: var(--color-fill);
    color: var(--color-text-2);
  }
  .pill.ios {
    background: var(--color-primary-soft);
    color: var(--color-accent-text);
  }
  .pill.android {
    background: color-mix(in srgb, #30d158 16%, transparent);
    color: color-mix(in srgb, #30d158 70%, var(--color-text));
  }
  .pill.desktop {
    background: color-mix(in srgb, var(--mode-anime) 14%, transparent);
    color: color-mix(in srgb, var(--mode-anime) 75%, var(--color-text));
  }
  .quiet {
    color: var(--color-text-3);
  }
  .body {
    padding: var(--space-7);
    min-width: 0;
  }
  .body header {
    display: flex;
    justify-content: space-between;
    align-items: baseline;
    gap: var(--space-4);
    margin-bottom: var(--space-4);
  }
  .body h2 {
    font-size: var(--text-title3);
  }
  .title {
    margin-left: 10px;
    font-weight: 500;
    color: var(--color-text-2);
  }
  .body header a {
    display: inline-flex;
    align-items: center;
    gap: 4px;
    flex: none;
    font-size: 14px;
    color: var(--color-text-3);
  }
  .body header a:hover {
    color: var(--color-text);
  }
  .notes {
    color: var(--color-text-2);
  }
  .notes :global(h3),
  .notes :global(h4),
  .notes :global(h5) {
    color: var(--color-text);
    font-size: var(--text-headline);
    margin: var(--space-4) 0 var(--space-2);
  }
  .notes :global(h3:first-child),
  .notes :global(h4:first-child) {
    margin-top: 0;
  }
  .notes :global(ul) {
    padding-left: 1.2em;
    display: grid;
    gap: var(--space-2);
    margin-bottom: var(--space-3);
  }
  .notes :global(p) {
    margin-bottom: var(--space-3);
  }
  .notes :global(strong) {
    color: var(--color-text);
    font-weight: 600;
  }
  .notes :global(a) {
    color: var(--color-accent-text);
  }
  .empty {
    padding: var(--space-7);
    display: grid;
    gap: var(--space-4);
    color: var(--color-text-2);
  }
  .empty p:last-child {
    display: flex;
    flex-wrap: wrap;
    gap: var(--space-2);
  }
  @media (max-width: 760px) {
    .entry {
      grid-template-columns: 1fr;
      gap: var(--space-2);
    }
    .when {
      position: static;
      grid-auto-flow: column;
      align-items: center;
      padding-top: 0;
    }
    .body {
      padding: var(--space-6);
    }
    .body header {
      flex-direction: column;
      gap: var(--space-1);
    }
    .title {
      display: block;
      margin: 2px 0 0;
    }
  }
</style>
