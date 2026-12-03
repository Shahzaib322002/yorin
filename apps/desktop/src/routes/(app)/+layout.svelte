<script lang="ts">
  import { afterNavigate, goto } from '$app/navigation';
  import { page } from '$app/state';
  import { setMode } from '$lib/commands';
  import { keys } from '$lib/keys/scopes.svelte';
  import { modes, sections } from '$lib/nav';
  import { settings } from '$lib/settings/settings.svelte';
  import ApproveSheet from '$lib/account/ApproveSheet.svelte';
  import CommandPalette from '$lib/shell/CommandPalette.svelte';
  import Sidebar from '$lib/shell/Sidebar.svelte';
  import TitleBar from '$lib/shell/TitleBar.svelte';
  import ShortcutsSheet from '$lib/sheets/ShortcutsSheet.svelte';
  import UpdateSheet from '$lib/sheets/UpdateSheet.svelte';
  import WhatsNewSheet from '$lib/sheets/WhatsNewSheet.svelte';
  import { ui } from '$lib/stores/ui.svelte';
  import CreateBackupSheet from '$lib/manga/CreateBackupSheet.svelte';
  import DropOverlay from '$lib/manga/DropOverlay.svelte';
  import RestoreSheet from '$lib/manga/RestoreSheet.svelte';
  import { handleDrop } from '$lib/manga/drop';
  import { library, updateJob } from '$lib/manga/stores.svelte';
  import { mediaLibrary } from '$lib/media/library.svelte';
  import { isTauri } from '$lib/platform';
  import { downloads } from '$lib/downloads/store.svelte';
  import { continueLatest } from '$lib/downloads/tray';
  import { updater } from '$lib/updater/updater.svelte';

  let { children } = $props();
  let dragging = $state(false);

  library.init();
  mediaLibrary.init();
  updateJob.init();
  downloads.start();

  // The tray / menu bar menu (Continue, Downloads, Check for updates); the core shows the window first.
  $effect(() => {
    if (!isTauri) return;
    let off: (() => void) | undefined;
    let gone = false;
    void import('@tauri-apps/api/event').then(async ({ listen }) => {
      const un = await listen<string>('tray', (e) => {
        if (e.payload === 'downloads') void goto('/downloads');
        else if (e.payload === 'continue') void continueLatest();
        else if (e.payload === 'updates') {
          ui.updateOpen = true;
          void updater.check();
        }
      });
      if (gone) un();
      else off = un;
    });
    return () => {
      gone = true;
      off?.();
    };
  });

  // Files dropped on the window: a backup opens the restore sheet, comics go to Local. Tauri gives real
  // paths through the webview drag-drop event; the browser build gets names only, so it makes up a path.
  $effect(() => {
    if (isTauri) {
      let off: (() => void) | undefined;
      let gone = false;
      void import('@tauri-apps/api/webview').then(async ({ getCurrentWebview }) => {
        const un = await getCurrentWebview().onDragDropEvent((e) => {
          const p = e.payload;
          if (p.type === 'enter' || p.type === 'over') dragging = true;
          else if (p.type === 'leave') dragging = false;
          else if (p.type === 'drop') {
            dragging = false;
            if (p.paths.length) void handleDrop(p.paths);
          }
        });
        if (gone) un();
        else off = un;
      });
      return () => {
        gone = true;
        off?.();
      };
    }
    let depth = 0;
    const hasFiles = (e: DragEvent) => !!e.dataTransfer?.types.includes('Files');
    const enter = (e: DragEvent) => {
      if (!hasFiles(e)) return;
      depth++;
      dragging = true;
    };
    const over = (e: DragEvent) => {
      if (hasFiles(e)) e.preventDefault();
    };
    const leave = (e: DragEvent) => {
      if (!hasFiles(e)) return;
      depth = Math.max(0, depth - 1);
      if (!depth) dragging = false;
    };
    const drop = (e: DragEvent) => {
      if (!hasFiles(e)) return;
      e.preventDefault();
      depth = 0;
      dragging = false;
      const names = [...(e.dataTransfer?.files ?? [])].map((f) => `/Users/you/Downloads/${f.name}`);
      if (names.length) void handleDrop(names);
    };
    window.addEventListener('dragenter', enter);
    window.addEventListener('dragover', over);
    window.addEventListener('dragleave', leave);
    window.addEventListener('drop', drop);
    return () => {
      window.removeEventListener('dragenter', enter);
      window.removeEventListener('dragover', over);
      window.removeEventListener('dragleave', leave);
      window.removeEventListener('drop', drop);
    };
  });
  let scroller = $state<HTMLElement>();
  let scrolled = $state(false);

  // Pages that start with a full-bleed hero get a light toolbar until scrolled.
  const heroRoute = $derived(
    page.url.pathname === '/' ||
      page.url.pathname.startsWith('/discover') ||
      page.url.pathname.startsWith('/title') ||
      page.url.pathname.startsWith('/manga/'),
  );

  // Narrow windows fold the sidebar to icons automatically.
  const collapsed = $derived(settings.value.sidebarCollapsed || ui.width < 1040);

  afterNavigate(() => {
    scroller?.scrollTo({ top: 0 });
    scrolled = false;
  });

  $effect(() =>
    keys.push('global', [
      {
        combo: 'Mod+K',
        run: () => (ui.paletteOpen ? (ui.paletteOpen = false) : ui.openPalette()),
        inInputs: true,
        label: 'Search or jump to',
      },
      ...sections.map((s, i) => ({
        combo: `Mod+${i + 1}`,
        run: () => goto(s.href),
        inInputs: true,
        label: s.label,
      })),
      ...modes.map((m, i) => ({ combo: `Alt+${i + 1}`, run: () => setMode(m.id), label: m.label })),
      { combo: 'Mod+,', run: () => goto('/settings'), inInputs: true, label: 'Settings' },
      { combo: 'Mod+[', run: () => history.back(), label: 'Back' },
      { combo: 'Mod+]', run: () => history.forward(), label: 'Forward' },
      {
        combo: 'Mod+\\',
        run: () => settings.set('sidebarCollapsed', !settings.value.sidebarCollapsed),
        label: 'Toggle sidebar',
      },
      {
        combo: 'Shift+Mod+L',
        run: () => settings.set('themeMode', settings.scheme === 'dark' ? 'light' : 'dark'),
        label: 'Light / dark',
      },
      { combo: 'Shift+Mod+/', run: () => (ui.shortcutsOpen = true), label: 'Keyboard shortcuts' },
      { combo: 'Mod+F', run: () => goto('/search'), label: 'Search' },
      { combo: 'Mod+Y', run: () => goto('/history'), inInputs: true, label: 'History' },
      {
        combo: 'Mod+R',
        run: () => {
          ui.toast({ title: 'Checking your library for new chapters…' });
          void updateJob.start();
        },
        label: 'Update library',
      },
    ]),
  );
</script>

<div
  class="shell hole-host"
  class:collapsed
  style:--mode-accent="var(--mode-{settings.value.mode})"
  style:--mode-glow="var(--mode-{settings.value.mode}-glow)"
  style:--mode-on="var(--mode-{settings.value.mode}-on)"
>
  <Sidebar {collapsed} />
  <main bind:this={scroller} onscroll={() => (scrolled = (scroller?.scrollTop ?? 0) > 4)}>
    <TitleBar {scrolled} sidebarHidden={collapsed} overHero={heroRoute} />
    {#key page.url.pathname}
      <div class="content">
        {@render children()}
      </div>
    {/key}
  </main>
</div>

<CommandPalette />
<ApproveSheet />
<WhatsNewSheet />
<UpdateSheet />
<ShortcutsSheet />
<RestoreSheet />
<CreateBackupSheet />
<DropOverlay active={dragging} />

<style>
  .shell {
    height: 100vh;
    display: grid;
    grid-template-columns: auto 1fr;
  }
  main {
    position: relative;
    height: 100vh;
    overflow-y: auto;
    overflow-x: hidden;
    background: var(--color-bg);
    --page-x: clamp(24px, 3.2vw, 48px);
    scroll-padding-top: var(--layout-titlebar);
  }
  .content {
    margin-top: calc(var(--layout-titlebar) * -1);
    min-height: calc(100% - 0px);
    animation: page-in var(--dur-page) var(--ease-out);
  }
  @keyframes page-in {
    from {
      opacity: 0;
      transform: translateY(6px);
    }
  }
</style>
