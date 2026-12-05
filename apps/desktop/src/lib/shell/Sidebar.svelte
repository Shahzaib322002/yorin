<script lang="ts">
  import { page } from '$app/state';
  import Icon from '$lib/ds/components/Icon.svelte';
  import IconButton from '$lib/ds/components/IconButton.svelte';
  import { tooltip } from '$lib/ds/components/tooltip.svelte';
  import { account } from '$lib/account/store.svelte';
  import { downloads } from '$lib/downloads/store.svelte';
  import { filterEntries, inCategory, visibleCategories } from '$lib/manga/library';
  import { defaultCovered, smartTabs } from '$lib/manga/smart';
  import { library, libraryPrefs, smartContext, updateJob } from '$lib/manga/stores.svelte';
  import type { MediaMode } from '$lib/media';
  import { mediaLibrary } from '$lib/media/library.svelte';
  import { hiddenCategories, videoPrefs, videoSmartContext } from '$lib/media/library-prefs.svelte';
  import { matchesVideoSmart, sectionCategories } from '$lib/media/library-view';
  import { smartKey, visibleCategories as shownCategories } from '$lib/library/layout';
  import { smartName } from '$lib/manga/smart';
  import { sectionFor, sections, subsections } from '$lib/nav';
  import { isMac } from '$lib/platform';
  import { settings } from '$lib/settings/settings.svelte';
  import { ui } from '$lib/stores/ui.svelte';
  import { updater } from '$lib/updater/updater.svelte';
  import CrescentO from '$lib/ds/brand/CrescentO.svelte';
  import Wordmark from '$lib/ds/brand/Wordmark.svelte';
  import ModeSwitcher from './ModeSwitcher.svelte';

  let { collapsed }: { collapsed: boolean } = $props();
  $effect(() => {
    account.start();
  });
  const friendsBadge = $derived(account.active ? account.unseen + account.incomingRequests : 0);
  const current = $derived(sectionFor(page.url.pathname));
  const manga = $derived(settings.value.mode === 'manga');
  const mediaMode = $derived(settings.value.mode as MediaMode);
  const badges: Record<string, number> = $derived({
    updates: manga ? (updateJob.progress?.newChapters ?? 0) : mediaLibrary.newEpisodes(mediaMode),
    // Only what is transferring right now: queued, waiting (on battery) and paused items are not "downloading".
    downloads: downloads.running,
  });
  /** The manga library's tabs as the library shows them: your categories, then smart ones (✨). */
  function mangaCats() {
    const prefs = libraryPrefs();
    const ctx = smartContext();
    const hideDefault = defaultCovered(
      prefs.hideCoveredDefault,
      filterEntries(library.entries, prefs.filters),
      prefs.smartCategories,
      ctx,
    );
    return [
      ...visibleCategories(library.categories, library.entries)
        .filter((c) => !(hideDefault && c.id === 0))
        .map((c) => ({
          key: String(c.id),
          name: c.name,
          href: `/library?category=${c.id}`,
          count: inCategory(library.entries, c.id).length,
        })),
      ...smartTabs(library.entries, prefs.smartCategories, ctx).map((t) => ({
        key: String(t.id),
        name: t.name,
        href: `/library?category=${t.id}`,
        count: t.entries.length,
      })),
    ];
  }
  /** The Anime or Movies & TV library's own categories, then its smart ones (✨), as its tabs show them. */
  function mediaCats() {
    const entries = mediaLibrary.entries(mediaMode);
    const ctx = videoSmartContext(mediaLibrary.categories);
    return [
      ...sectionCategories(mediaLibrary.categories, mediaMode).map((c) => ({
        key: String(c.id),
        name: c.name,
        href: `/library?category=${c.id}`,
        count: entries.filter((e) => e.categoryIds.includes(c.id)).length,
      })),
      ...videoPrefs(mediaMode)
        .smartCategories.filter((c) => !c.hidden)
        .map((c) => ({
          key: smartKey(c.id),
          name: smartName(c),
          href: `/library?category=${smartKey(c.id)}`,
          count: entries.filter((e) => matchesVideoSmart(e, c, ctx)).length,
        })),
    ];
  }
  // "Show in library" off leaves a category out here too.
  const cats = $derived.by(() => {
    const list = manga ? mangaCats() : mediaCats();
    const hidden = hiddenCategories(manga ? 'manga' : mediaMode);
    return hidden.length ? shownCategories(list, hidden) : list;
  });
</script>

<nav class="sidebar" class:collapsed aria-label="Sidebar">
  <div class="top" data-tauri-drag-region>
    {#if !isMac}
      <a class="brand" href="/" aria-label="Yorin home">
        <CrescentO size={22} />
        {#if !collapsed}<span class="wm"><Wordmark height={15} /></span>{/if}
      </a>
    {/if}
    {#if !collapsed}
      <span class="spacer" data-tauri-drag-region></span>
      <IconButton
        icon="sidebar"
        label="Hide sidebar"
        shortcut="Mod+\"
        size="sm"
        onclick={() => settings.set('sidebarCollapsed', true)}
      />
    {/if}
  </div>

  <div class="scroll">
    <div class="block"><ModeSwitcher {collapsed} /></div>

    <ul class="nav">
      {#each sections as s, i (s.id)}
        <li>
          <a
            href={s.href}
            class:active={current === s.id}
            aria-current={current === s.id ? 'page' : undefined}
            use:tooltip={collapsed ? { text: s.label, shortcut: `Mod+${i + 1}`, side: 'right' } : undefined}
          >
            <Icon name={s.icon} size={18} stroke={current === s.id ? 2.1 : 1.8} />
            {#if !collapsed}<span class="label">{s.label}</span>{/if}
            {#if badges[s.id]}
              <span class="count" aria-label="{badges[s.id]} new">{badges[s.id]}</span>
            {/if}
          </a>
        </li>
        <!-- Sources and Tracking in every mode; History is manga-only for now. -->
        {#each subsections.filter((x) => x.parent === s.id && (manga || x.id !== 'history')) as sub (sub.id)}
          <li>
            <a
              href={sub.href}
              class="sub"
              class:active={current === sub.id}
              aria-current={current === sub.id ? 'page' : undefined}
              use:tooltip={collapsed
                ? { text: sub.label, shortcut: sub.shortcut || undefined, side: 'right' }
                : undefined}
            >
              <Icon name={sub.icon} size={collapsed ? 17 : 16} stroke={current === sub.id ? 2.1 : 1.8} />
              {#if !collapsed}<span class="label">{sub.label}</span>{/if}
            </a>
          </li>
        {/each}
      {/each}
    </ul>

    {#if !collapsed && cats.length}
      <div class="cats">
        <span class="t-overline">Categories</span>
        <ul>
          {#each cats as c (c.key)}
            <li>
              <a href={c.href}>
                <span class="dot"></span>
                <span class="label">{c.name}</span>
                <span class="n tabular">{c.count}</span>
              </a>
            </li>
          {/each}
        </ul>
      </div>
    {/if}
  </div>

  <div class="bottom">
    {#if updater.hasUpdate}
      <button
        type="button"
        class="update"
        onclick={() => (ui.updateOpen = true)}
        use:tooltip={collapsed ? { text: 'Update available', side: 'right' } : undefined}
      >
        <span class="pulse"><Icon name="download" size={14} stroke={2.4} /></span>
        {#if !collapsed}
          <span class="u-text">
            <strong>{updater.state.kind === 'ready' ? 'Restart to update' : 'Update available'}</strong>
            <span>Yorin {'version' in updater.state ? updater.state.version : ''}</span>
          </span>
        {/if}
      </button>
    {/if}
    {#if account.active}
      <a
        href="/friends"
        class="settings"
        class:active={current === 'friends'}
        aria-current={current === 'friends' ? 'page' : undefined}
        use:tooltip={collapsed ? { text: 'Friends', side: 'right' } : undefined}
      >
        <Icon name="users" size={18} stroke={current === 'friends' ? 2.1 : 1.8} />
        {#if !collapsed}<span class="label">Friends</span>{/if}
        {#if friendsBadge}<span class="count" aria-label="{friendsBadge} new">{friendsBadge}</span>{/if}
      </a>
    {/if}
    <a
      href="/settings"
      class="settings"
      class:active={current === 'settings'}
      use:tooltip={collapsed ? { text: 'Settings', shortcut: 'Mod+,', side: 'right' } : undefined}
    >
      <Icon name="settings" size={18} stroke={1.8} />
      {#if !collapsed}<span class="label">Settings</span>{/if}
    </a>
    {#if collapsed}
      <IconButton
        icon="sidebar"
        label="Show sidebar"
        shortcut="Mod+\"
        onclick={() => settings.set('sidebarCollapsed', false)}
      />
    {/if}
  </div>
</nav>

<style>
  .sidebar {
    height: 100%;
    display: flex;
    flex-direction: column;
    background: var(--color-sidebar);
    border-right: 0.5px solid var(--color-separator);
    width: var(--layout-sidebar);
    transition: width var(--dur-slow) var(--ease-out);
    overflow: hidden;
  }
  :global(:root[data-vibrancy='on']) .sidebar {
    background: var(--color-sidebar-glass);
  }
  .collapsed {
    width: var(--layout-sidebarCollapsed);
  }
  .top {
    height: var(--layout-titlebar);
    flex: none;
    display: flex;
    align-items: center;
    padding: 0 10px 0 14px;
    gap: 8px;
  }
  :global(:root[data-platform='macos']) .top {
    padding-left: 80px;
  }
  :global(:root[data-platform='macos']) .collapsed .top {
    padding-left: 14px;
  }
  .spacer {
    flex: 1;
    align-self: stretch;
  }
  .brand {
    display: flex;
    align-items: center;
    gap: 9px;
    color: var(--color-text);
  }
  .wm {
    margin-top: 2px;
  }
  .scroll {
    flex: 1;
    overflow-y: auto;
    padding: 4px 12px 12px;
    display: flex;
    flex-direction: column;
    gap: 16px;
  }
  .collapsed .scroll {
    padding: 4px 10px;
  }
  :global(:root[data-platform='macos']) .collapsed .scroll {
    padding-top: 0;
  }
  ul {
    list-style: none;
    margin: 0;
    padding: 0;
    display: flex;
    flex-direction: column;
    gap: 1px;
  }
  .nav a,
  .settings,
  .cats a {
    display: flex;
    align-items: center;
    gap: 11px;
    height: 34px;
    padding: 0 10px;
    border-radius: 9px;
    color: var(--color-text);
    font-size: 14px;
    font-weight: 500;
    transition:
      background var(--dur-fast),
      color var(--dur-fast);
  }
  .nav a :global(.yorin-icon),
  .settings :global(.yorin-icon) {
    color: var(--color-text-2);
    flex: none;
  }
  .nav a:hover,
  .settings:hover,
  .cats a:hover {
    background: var(--color-hover);
  }
  .nav a.active,
  .settings.active {
    background: var(--color-fill-2);
    font-weight: 600;
  }
  .nav a.active :global(.yorin-icon),
  .settings.active :global(.yorin-icon) {
    color: var(--mode-accent, var(--color-primary));
  }
  .nav a.sub {
    height: 30px;
    padding-left: 22px;
    font-size: 13px;
    color: var(--color-text-2);
  }
  .nav a.sub.active {
    color: var(--color-text);
  }
  .collapsed .nav a,
  .collapsed .settings {
    justify-content: center;
    padding: 0;
    height: 40px;
    position: relative;
  }
  .label {
    flex: 1;
    white-space: nowrap;
    overflow: hidden;
    text-overflow: ellipsis;
  }
  .count {
    min-width: 20px;
    height: 18px;
    padding: 0 6px;
    border-radius: 9px;
    background: var(--color-fill-2);
    color: var(--color-text-2);
    font-size: 11px;
    font-weight: 700;
    line-height: 18px;
    text-align: center;
  }
  .collapsed .count {
    position: absolute;
    top: 3px;
    right: 3px;
    min-width: 16px;
    height: 16px;
    padding: 0 4px;
    line-height: 16px;
    font-size: 10px;
    background: var(--mode-accent, var(--color-primary));
    color: #fff;
  }
  .cats {
    display: flex;
    flex-direction: column;
    gap: 4px;
  }
  .cats .t-overline {
    padding: 0 10px;
  }
  .cats a {
    height: 30px;
    font-size: 13px;
    color: var(--color-text-2);
  }
  .dot {
    width: 7px;
    height: 7px;
    border-radius: 50%;
    margin: 0 4px 0 5px;
    background: var(--mode-accent, var(--color-primary));
    opacity: 0.55;
  }
  .n {
    font-size: 12px;
    color: var(--color-text-3);
  }
  .bottom {
    flex: none;
    display: flex;
    flex-direction: column;
    gap: 6px;
    padding: 10px 12px 12px;
    border-top: 0.5px solid var(--color-separator);
  }
  .collapsed .bottom {
    align-items: center;
    padding: 10px;
  }
  .collapsed .settings {
    width: 100%;
  }
  .update {
    display: flex;
    align-items: center;
    gap: 10px;
    padding: 8px 10px;
    border: none;
    border-radius: 12px;
    background: var(--color-primary-soft);
    color: var(--color-text);
    text-align: left;
    animation: yorin-fade-up var(--dur-page) var(--ease-spring);
  }
  .update:hover {
    background: color-mix(in srgb, var(--color-primary) 26%, transparent);
  }
  .pulse {
    position: relative;
    display: grid;
    place-items: center;
    width: 26px;
    height: 26px;
    border-radius: 50%;
    background: var(--color-primary);
    color: var(--color-on-primary);
    flex: none;
  }
  .pulse::after {
    content: '';
    position: absolute;
    inset: 0;
    border-radius: 50%;
    box-shadow: 0 0 0 0 var(--color-primary);
    animation: ping 2.4s var(--ease-out) infinite;
  }
  @keyframes ping {
    0% {
      box-shadow: 0 0 0 0 color-mix(in srgb, var(--color-primary) 60%, transparent);
    }
    70%,
    100% {
      box-shadow: 0 0 0 10px transparent;
    }
  }
  .u-text {
    display: flex;
    flex-direction: column;
    font-size: 12px;
    line-height: 1.3;
  }
  .u-text span {
    color: var(--color-text-2);
  }
</style>
