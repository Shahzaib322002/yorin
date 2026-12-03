<script lang="ts">
  import Icon from '$lib/ds/components/Icon.svelte';
  import IconButton from '$lib/ds/components/IconButton.svelte';
  import Kbd from '$lib/ds/components/Kbd.svelte';
  import ProgressRing from '$lib/ds/components/ProgressRing.svelte';
  import { tooltip } from '$lib/ds/components/tooltip.svelte';
  import { downloads } from '$lib/downloads/store.svelte';
  import { isMac, platform } from '$lib/platform';
  import { settings } from '$lib/settings/settings.svelte';
  import { ui } from '$lib/stores/ui.svelte';
  import WindowControls from './WindowControls.svelte';

  /** The content column's toolbar: history, the ⌘K field, quiet status on the right. Draggable. */
  let {
    scrolled = false,
    sidebarHidden = false,
    overHero = false,
  }: { scrolled?: boolean; sidebarHidden?: boolean; overHero?: boolean } = $props();
  // The real queue (it used to read the design mock, which always showed "2 downloading" at 46 %): only items
  // transferring right now, with their mean progress.
  const active = $derived(downloads.transfers);
  const dlProgress = $derived(downloads.transferProgress);
</script>

<header
  class="bar"
  class:scrolled
  class:hero={overHero && !scrolled}
  class:inset={isMac && sidebarHidden}
  data-tauri-drag-region
>
  <div class="left">
    <IconButton icon="back" label="Back" shortcut="Mod+[" onclick={() => history.back()} />
    <IconButton icon="forward" label="Forward" shortcut="Mod+]" onclick={() => history.forward()} />
  </div>

  <button type="button" class="jump" onclick={() => ui.openPalette()} aria-label="Search or jump to">
    <Icon name="search" size={15} stroke={2} />
    <span>Search or jump to…</span>
    <Kbd combo="Mod+K" />
  </button>

  <div class="right" data-tauri-drag-region>
    {#if active.length}
      <a
        href="/downloads"
        class="dl"
        aria-label="{active.length} downloading"
        use:tooltip={`${active.length} downloading`}
      >
        <ProgressRing
          value={dlProgress}
          size={22}
          stroke={2.5}
          color="var(--mode-accent, var(--color-primary))"
        >
          <Icon name="downloads" size={11} stroke={2.4} />
        </ProgressRing>
      </a>
    {/if}
    <IconButton
      icon={settings.scheme === 'dark' ? 'sun' : 'moon'}
      label={settings.scheme === 'dark' ? 'Light appearance' : 'Dark appearance'}
      shortcut="Shift+Mod+L"
      onclick={() => settings.set('themeMode', settings.scheme === 'dark' ? 'light' : 'dark')}
    />
    {#if platform !== 'macos'}<WindowControls />{/if}
  </div>
</header>

<style>
  .bar {
    --page-x-bar: 12px;
    position: sticky;
    top: 0;
    z-index: 50;
    height: var(--layout-titlebar);
    display: grid;
    grid-template-columns: 1fr minmax(240px, 460px) 1fr;
    align-items: center;
    gap: 16px;
    padding: 0 var(--page-x-bar);
    background: transparent;
    transition:
      background var(--dur-base),
      box-shadow var(--dur-base);
  }
  /* macOS with the sidebar folded: keep clear of the traffic lights that overhang it. */
  .bar.inset {
    padding-left: 24px;
  }
  .bar.scrolled {
    background: color-mix(in srgb, var(--color-bg) 78%, transparent);
    backdrop-filter: blur(24px) saturate(1.8);
    -webkit-backdrop-filter: blur(24px) saturate(1.8);
    box-shadow: 0 0.5px 0 var(--color-separator);
  }
  /* Over a hero image: light glyphs and a glass field. */
  .hero {
    color: #fff;
    --color-text: #fff;
    --color-text-2: rgb(255 255 255 / 0.85);
    --color-text-3: rgb(255 255 255 / 0.7);
    --color-hover: rgb(255 255 255 / 0.14);
    --color-fill: rgb(255 255 255 / 0.14);
    --color-fill-2: rgb(255 255 255 / 0.22);
    --color-separator: rgb(255 255 255 / 0.2);
  }
  .hero .jump {
    backdrop-filter: blur(20px) saturate(1.6);
    -webkit-backdrop-filter: blur(20px) saturate(1.6);
    box-shadow: inset 0 0 0 0.5px rgb(255 255 255 / 0.22);
  }
  .left,
  .right {
    display: flex;
    align-items: center;
    gap: 2px;
  }
  .right {
    justify-content: flex-end;
    gap: 6px;
    height: 100%;
  }
  .jump {
    display: flex;
    align-items: center;
    gap: 8px;
    height: 32px;
    padding: 0 6px 0 11px;
    border: none;
    border-radius: 10px;
    background: var(--color-fill);
    color: var(--color-text-3);
    font-size: 13px;
    transition:
      background var(--dur-fast),
      box-shadow var(--dur-fast);
  }
  .jump:hover {
    background: var(--color-fill-2);
  }
  .jump span {
    flex: 1;
    text-align: left;
  }
  .dl {
    display: grid;
    place-items: center;
    width: 32px;
    height: 32px;
    border-radius: var(--radius-sm);
    color: var(--color-text-2);
  }
  .dl:hover {
    background: var(--color-hover);
  }
</style>
