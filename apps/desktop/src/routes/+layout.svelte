<script lang="ts">
  import '../app.css';
  import { goto } from '$app/navigation';
  import { page } from '$app/state';
  import ContextMenuHost from '$lib/ds/components/ContextMenuHost.svelte';
  import Toasts from '$lib/ds/components/Toasts.svelte';
  import TooltipHost from '$lib/ds/components/TooltipHost.svelte';
  import LaunchIntro from '$lib/shell/LaunchIntro.svelte';
  import PlaybackHost from '$lib/player/PlaybackHost.svelte';
  import { isPopout } from '$lib/player/playback.svelte';
  import { openRoute, type NotificationRoute } from '$lib/shell/routes';
  import { keys } from '$lib/keys/scopes.svelte';
  import { isTauri, platform } from '$lib/platform';
  import { settings } from '$lib/settings/settings.svelte';
  import { ui } from '$lib/stores/ui.svelte';
  import { updater } from '$lib/updater/updater.svelte';
  import { latestRelease } from '$lib/whatsnew/releases';

  let { children } = $props();
  const root = document.documentElement;
  root.dataset.platform = platform;
  settings.apply(root);
  void settings.init();

  $effect(() => settings.apply(root));
  $effect(() => {
    // Translucent sidebar only where the window really is translucent (Mica on Windows; off on macOS, see lib.rs).
    root.dataset.vibrancy = isTauri && settings.value.translucency && platform === 'windows' ? 'on' : 'off';
  });

  // First run → welcome screens; after an update → What's new (once onboarding has settled).
  $effect(() => {
    if (!settings.loaded) return;
    const path = page.url.pathname;
    if (
      !settings.value.onboarded &&
      !path.startsWith('/welcome') &&
      !path.startsWith('/dev') &&
      !path.startsWith('/reader') &&
      !path.startsWith('/watch')
    ) {
      void goto('/welcome', { replaceState: true });
    } else if (
      settings.value.onboarded &&
      settings.value.seenRelease !== latestRelease.id &&
      !path.startsWith('/welcome')
    ) {
      const t = setTimeout(() => (ui.whatsNewOpen = true), 700);
      return () => clearTimeout(t);
    }
  });

  // Quiet background update check at launch (mocked in the browser so the flow can be seen). Not in the pop-out.
  $effect(() => {
    if (!settings.loaded || !settings.value.checkUpdates || isPopout) return;
    const t = setTimeout(() => {
      void updater
        .check()
        .then(() => updater.state.kind === 'error' && console.info('updater:', updater.state));
    }, 2500);
    return () => clearTimeout(t);
  });
  import { trackingApi } from '$lib/tracking';
  import { startTitleAliases } from '$lib/tracking/aliases.svelte';
  import { api } from '$lib/api';
  import { mediaApi } from '$lib/media';

  // Tracker updates from the reader and player: one calm toast (the list icon, no alarm colours), with Undo when
  // something was sent; it stays a little longer then, so Undo can be reached.
  $effect(() => {
    const off = trackingApi.onToast((t) =>
      ui.toast(
        {
          title: t.title,
          detail: t.detail,
          tone: t.tone === 'danger' ? 'danger' : 'default',
          icon: t.tone === 'danger' ? 'alert' : 'list-checks',
          action: t.undo
            ? {
                label: 'Undo',
                run: () => void trackingApi.undo(t.owner === 'manga' ? 'manga' : 'media', t.localId),
              }
            : undefined,
        },
        t.undo ? 6500 : 4200,
      ),
    );
    return () => void off.then((f) => f());
  });

  // English titles (docs/english-titles.md): the cache every title label reads, refreshed while the switch is on.
  $effect(() =>
    startTitleAliases(
      trackingApi,
      isPopout
        ? []
        : [
            (f) => api.onLibraryChanged(f),
            (f) => mediaApi.onLibraryChanged(f),
            (f) => trackingApi.onChanged(f),
          ],
    ),
  );

  // Notification clicks (plan §1.7): the core sends where to go (`open-route`); where a click can't be reported, a
  // notification shown just before the window came forward offers the same place as a toast.
  $effect(() => {
    if (!isTauri || isPopout) return;
    let gone = false;
    const offs: (() => void)[] = [];
    void import('@tauri-apps/api/event').then(async ({ listen }) => {
      const a = await listen<NotificationRoute>('open-route', (e) => openRoute(e.payload));
      const b = await listen<{ title: string; body: string; route: NotificationRoute }>(
        'notification-open',
        (e) =>
          ui.toast(
            {
              title: e.payload.title,
              detail: e.payload.body,
              icon: 'updates',
              action: { label: 'Open', run: () => openRoute(e.payload.route) },
            },
            9000,
          ),
      );
      if (gone) [a, b].forEach((f) => f());
      else offs.push(a, b);
    });
    return () => {
      gone = true;
      offs.forEach((f) => f());
    };
  });

  // Logins that finish outside the login sheet (a tachiyomi:// link from the browser) say so here.
  $effect(() => {
    const off = trackingApi.onLogin((e) => {
      if (ui.loginSheet === e.tracker) return;
      const name =
        e.tracker === 'myanimelist' ? 'MyAnimeList' : e.tracker === 'anilist' ? 'AniList' : 'Trakt';
      ui.toast(
        e.ok
          ? { title: `Logged in to ${name}`, detail: e.username ?? undefined, icon: 'user' }
          : {
              title: `${name} login didn't finish`,
              detail: e.error ?? undefined,
              tone: 'danger',
              icon: 'alert',
            },
        e.ok ? 4200 : 8000,
      );
    });
    return () => void off.then((f) => f());
  });
</script>

<svelte:window onkeydown={keys.handle} bind:innerWidth={ui.width} />

<!-- Before the page: the full player's video sits under /watch's controls; the corner player floats over the app. -->
<PlaybackHost />
{@render children()}

<TooltipHost />
<ContextMenuHost />
<Toasts />
<!-- Cold-launch logo intro; leaves as soon as settings are loaded (never before 640 ms). -->
{#if !isPopout}<LaunchIntro ready={settings.loaded} />{/if}
