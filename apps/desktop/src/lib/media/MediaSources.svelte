<script lang="ts">
  import { untrack } from 'svelte';
  import { goto } from '$app/navigation';
  import { page } from '$app/state';
  import { errorText } from '$lib/api';
  import Button from '$lib/ds/components/Button.svelte';
  import EmptyState from '$lib/ds/components/EmptyState.svelte';
  import Icon from '$lib/ds/components/Icon.svelte';
  import IconSquare from '$lib/ds/components/IconSquare.svelte';
  import IconButton from '$lib/ds/components/IconButton.svelte';
  import Sheet from '$lib/ds/components/Sheet.svelte';
  import Skeleton from '$lib/ds/components/Skeleton.svelte';
  import Toggle from '$lib/ds/components/Toggle.svelte';
  import FindRepositories from '$lib/components/FindRepositories.svelte';
  import { explainRepoFailure, repoLinkKind, repoLinkMessage, type RepoLinkKind } from '$lib/repoLink';
  import Page from '$lib/components/Page.svelte';
  import ConfirmSheet from '$lib/manga/ConfirmSheet.svelte';
  import SourceIcon from '$lib/manga/SourceIcon.svelte';
  import { langName } from '$lib/manga/format';
  import { modeInfo } from '$lib/nav';
  import { settings } from '$lib/settings/settings.svelte';
  import { ui } from '$lib/stores/ui.svelte';
  import { trackingApi } from '$lib/tracking';
  import AddServerSheet from './AddServerSheet.svelte';
  import { downloads } from '$lib/downloads/store.svelte';
  import { mediaApi } from './index';
  import { torboxApi } from './torbox';
  import { serverHref, serverLine, serversApi, type MediaServer } from './servers';
  import { shareHref, shareLine, sharesApi, type MediaShare } from './shares';
  import {
    openLink,
    SUWAYOMI_GUIDE,
    SUWAYOMI_WHY,
    suwayomiApi,
    suwayomiHref,
    suwayomiLine,
    type SuwayomiServer,
  } from './suwayomi';
  import type {
    MediaExtension,
    MediaRepo,
    MediaSourceSettings,
    PluginProvider,
    PluginRepo,
    PluginRepoPreview,
    StremioAddon,
    StremioPreview,
  } from './types';

  /**
   * Sources for Anime and Movies & TV, as a hub: one card per kind of source (what it is for, its live status, Add),
   * each opening its section: media sources (JS, mediaApi 1) with install / update / settings and their
   * repositories ("Manage repositories"), Stremio add-ons (order = stream order, add by link with a preview, Built
   * in, "Needs setting up again"), Nuvio- and SkyStream-format plugin repositories (docs/NUVIO_PLUGINS.md,
   * docs/CLOUDSTREAM_SKYSTREAM.md), your own media servers (Jellyfin, Emby), shared folders (WebDAV) and Suwayomi
   * servers (Android manga extensions, docs/SUWAYOMI.md), and the streaming setup (torrents, TorBox) in Settings.
   */
  type Tab = 'hub' | 'sources' | 'addons' | 'servers' | 'plugins' | 'repos';
  const tabOf = (t: string | null): Tab =>
    t === 'addons' || t === 'repos' || t === 'sources' || t === 'servers' || t === 'plugins' ? t : 'hub';
  let tab = $state<Tab>(tabOf(page.url.searchParams.get('tab')));
  // Each section is a step in history (`?tab=`): Back returns to the one before, not out of Sources.
  $effect(() => {
    const t = tabOf(page.url.searchParams.get('tab'));
    if (t !== untrack(() => tab)) tab = t;
  });
  $effect(() => {
    const t = tab;
    untrack(() => {
      if (tabOf(page.url.searchParams.get('tab')) === t) return;
      const url = new URL(page.url.href);
      if (t === 'hub') url.searchParams.delete('tab');
      else url.searchParams.set('tab', t);
      void goto(url);
    });
  });
  const titles: Record<Tab, string> = {
    hub: 'Sources',
    sources: 'Sources',
    addons: 'Stremio add-ons',
    servers: 'Your servers & folders',
    plugins: 'Plugins',
    repos: 'Repositories',
  };
  const info = $derived(modeInfo(settings.value.mode));

  let exts = $state<MediaExtension[] | null>(null);
  let addons = $state<StremioAddon[] | null>(null);
  let repos = $state<MediaRepo[] | null>(null);
  let busy = $state<Record<string, boolean>>({});
  let refreshing = $state(false);
  let error = $state<string | null>(null);

  // Settings sheet
  let settingsFor = $state<MediaExtension | null>(null);
  let settingsData = $state<MediaSourceSettings | null>(null);
  let settingsOpen = $state(false);

  // Add-on sheet
  let addOpen = $state(false);
  let link = $state('');
  let preview = $state<StremioPreview | null>(null);
  let previewError = $state<string | null>(null);
  let previewing = $state(false);
  let installing = $state(false);
  let removeTarget = $state<StremioAddon | null>(null);
  let removeOpen = $state(false);

  // Servers
  let servers = $state<MediaServer[] | null>(null);
  let serverOpen = $state(false);
  let serverPrefill = $state<MediaServer | MediaShare | SuwayomiServer | null>(null);
  let removeServer = $state<MediaServer | null>(null);
  let removeServerOpen = $state(false);
  // Shared folders (WebDAV; SMB is only explained: desktop has no SMB client)
  let shares = $state<MediaShare[] | null>(null);
  let removeShare = $state<MediaShare | null>(null);
  let removeShareOpen = $state(false);
  // Suwayomi servers (Android manga extensions run there)
  let suwayomi = $state<SuwayomiServer[] | null>(null);
  let removeSuwayomi = $state<SuwayomiServer | null>(null);
  let removeSuwayomiOpen = $state(false);

  // Repos
  let repoUrl = $state('');
  let repoError = $state<string | null>(null);
  let repoErrorKind = $state<RepoLinkKind | null>(null);

  // Plugins (Nuvio- and SkyStream-format repositories)
  let plugins = $state<PluginRepo[] | null>(null);
  let pluginOpen = $state(false);
  let pluginLink = $state('');
  let pluginPreview = $state<PluginRepoPreview | null>(null);
  let pluginError = $state<string | null>(null);
  let pluginBusy = $state(false);
  let pluginRemove = $state<PluginRepo | null>(null);
  let pluginRemoveOpen = $state(false);
  let tmdbSet = $state(false);
  let tmdbKey = $state('');
  let torboxOn = $state(false);

  async function loadExts(refresh = false) {
    try {
      exts = await mediaApi.extensions(refresh);
      error = null;
    } catch (e) {
      error = errorText(e);
    }
  }
  const loadAddons = async () => (addons = await mediaApi.addons());
  const loadRepos = async () => (repos = await mediaApi.repos());
  const loadServers = async () => (servers = await serversApi.list().catch(() => []));
  const loadShares = async () => (shares = await sharesApi.list().catch(() => []));
  const loadSuwayomi = async () => (suwayomi = await suwayomiApi.list().catch(() => []));

  const loadPlugins = async () => (plugins = await mediaApi.pluginRepos());
  const loadTmdb = async () => (tmdbSet = await trackingApi.tmdbKeySet().catch(() => false));

  $effect(() => {
    void loadExts();
    void loadAddons();
    void loadRepos();
    void loadServers();
    void loadShares();
    void loadSuwayomi();
    void loadPlugins();
    void loadTmdb();
    void torboxApi.connected().then(
      (on) => (torboxOn = on),
      () => {},
    );
  });

  async function previewPlugins() {
    if (!pluginLink.trim()) return;
    pluginPreview = null;
    const known = repoLinkKind(pluginLink);
    pluginError = known && repoLinkMessage(known, 'plugins');
    if (known) return;
    pluginBusy = true;
    try {
      pluginPreview = await mediaApi.previewPluginRepo(pluginLink);
    } catch (e) {
      pluginError = errorText(e);
    } finally {
      pluginBusy = false;
    }
  }

  async function addPlugins() {
    pluginBusy = true;
    try {
      const added = await mediaApi.addPluginRepo(pluginLink);
      pluginOpen = false;
      await loadPlugins();
      const failed = added.flatMap((r) => r.providers).filter((p) => p.error).length;
      const bundle = (pluginPreview?.bundle.length ?? 0) > 0;
      const missed = bundle ? (pluginPreview?.bundle.length ?? 0) - added.length : 0;
      ui.toast({
        title: bundle
          ? `${added.length} repositor${added.length === 1 ? 'y' : 'ies'} added`
          : pluginPreview?.added
            ? `${added[0]?.name} updated`
            : `${added[0]?.name} added`,
        detail:
          [
            missed ? `${missed} could not be read` : null,
            failed ? `${failed} provider${failed === 1 ? '' : 's'} could not be downloaded` : null,
          ]
            .filter(Boolean)
            .join(' · ') || undefined,
        tone: failed || missed ? 'danger' : 'success',
      });
    } catch (e) {
      pluginError = errorText(e);
    } finally {
      pluginBusy = false;
    }
  }

  async function pastePlugins() {
    try {
      pluginLink = (await navigator.clipboard.readText()).trim();
      void previewPlugins();
    } catch {
      /* clipboard not available */
    }
  }

  const updatePlugins = (r: PluginRepo) =>
    run(
      `plugin:${r.url}`,
      async () => {
        await mediaApi.updatePluginRepo(r.url);
        await loadPlugins();
      },
      `${r.name} updated`,
    );

  async function togglePlugin(p: PluginProvider, enabled: boolean) {
    plugins =
      plugins?.map((r) =>
        r.url !== p.repoUrl
          ? r
          : { ...r, providers: r.providers.map((x) => (x.id === p.id ? { ...x, enabled } : x)) },
      ) ?? null;
    await mediaApi.setPluginEnabled(p.repoUrl, p.id, enabled);
  }

  const pluginNote = (p: PluginProvider) =>
    p.offByRepository
      ? 'Turned off by the repository'
      : p.unsupported
        ? 'Not available on desktop'
        : !p.ready
          ? (p.error ?? 'Not downloaded')
          : [
              p.types.map((t) => (t === 'tv' ? 'TV' : 'Movies')).join(' & '),
              p.languages.map((l) => langName(l) || l).join(', '),
              p.version ? `v${p.version}` : null,
            ]
              .filter(Boolean)
              .join(' · ');

  async function saveTmdb(key: string | null) {
    await trackingApi.setTmdbKey(key);
    tmdbKey = '';
    await loadTmdb();
  }

  function openAddServer(s?: MediaServer | MediaShare | SuwayomiServer) {
    serverPrefill = s ?? null;
    serverOpen = true;
  }

  const updates = $derived(exts?.filter((e) => e.installed && e.hasUpdate).length ?? 0);
  const installed = $derived(exts?.filter((e) => e.installed) ?? []);
  const available = $derived(exts?.filter((e) => !e.installed) ?? []);

  async function run(key: string, fn: () => Promise<unknown>, ok?: string) {
    busy = { ...busy, [key]: true };
    try {
      await fn();
      if (ok) ui.toast({ title: ok, tone: 'success' });
    } catch (e) {
      ui.toast({ title: 'That did not work', detail: errorText(e), tone: 'danger' });
    } finally {
      busy = { ...busy, [key]: false };
    }
  }

  const install = (e: MediaExtension) =>
    run(
      e.sourceId,
      async () => {
        await mediaApi.installExtension(e.repoUrl, e.id);
        await loadExts();
      },
      e.installed ? `${e.name} updated` : `${e.name} installed`,
    );
  const uninstall = (e: MediaExtension) =>
    run(
      e.sourceId,
      async () => {
        await mediaApi.uninstallExtension(e.sourceId);
        await loadExts();
      },
      `${e.name} removed`,
    );

  async function openSettings(e: MediaExtension) {
    settingsFor = e;
    settingsData = null;
    settingsOpen = true;
    try {
      settingsData = await mediaApi.sourceSettings(e.sourceId);
    } catch (err) {
      ui.toast({ title: 'Could not load the settings', detail: errorText(err), tone: 'danger' });
      settingsOpen = false;
    }
  }

  async function setSetting(key: string, value: unknown) {
    if (!settingsFor || !settingsData) return;
    settingsData = { ...settingsData, values: { ...settingsData.values, [key]: value } };
    await mediaApi
      .setSourceSetting(settingsFor.sourceId, key, value)
      .catch((e) => ui.toast({ title: 'Could not save', detail: errorText(e), tone: 'danger' }));
  }

  async function doPreview() {
    if (!link.trim()) return;
    previewing = true;
    previewError = null;
    preview = null;
    try {
      preview = await mediaApi.previewAddon(link);
    } catch (e) {
      previewError = errorText(e);
    } finally {
      previewing = false;
    }
  }

  async function doInstall() {
    installing = true;
    try {
      const a = await mediaApi.installAddon(link);
      addOpen = false;
      await loadAddons();
      ui.toast({ title: preview?.replaces ? `${a.name} updated` : `${a.name} added`, tone: 'success' });
    } catch (e) {
      previewError = errorText(e);
    } finally {
      installing = false;
    }
  }

  async function paste() {
    try {
      link = (await navigator.clipboard.readText()).trim();
      void doPreview();
    } catch {
      /* clipboard not available */
    }
  }

  async function move(a: StremioAddon, dir: -1 | 1) {
    if (!addons) return;
    const keys = addons.map((x) => x.key);
    const i = keys.indexOf(a.key);
    const j = i + dir;
    if (j < 0 || j >= keys.length) return;
    [keys[i], keys[j]] = [keys[j]!, keys[i]!];
    addons = keys.map((k) => addons!.find((x) => x.key === k)!);
    await mediaApi.reorderAddons(keys);
  }

  async function toggleAddon(a: StremioAddon, enabled: boolean) {
    addons = addons?.map((x) => (x.key === a.key ? { ...x, enabled } : x)) ?? null;
    await mediaApi.setAddonEnabled(a.key, enabled);
  }

  const serves = (a: StremioAddon) =>
    a.resources
      .map(
        (r) =>
          ({ catalog: 'Catalogs', meta: 'Show info', stream: 'Streams', subtitles: 'Subtitles' })[r] ?? r,
      )
      .join(' · ');

  const providerCount = $derived((plugins ?? []).reduce((n, r) => n + r.providers.length, 0));
  const plural = (n: number, one: string, many = `${one}s`) => `${n} ${n === 1 ? one : many}`;
  /** The hub's cards: what each kind of source is for, its live status, and Add. */
  const cards = $derived([
    {
      tab: 'sources' as const,
      icon: 'anime',
      name: 'Sources',
      purpose: 'Anime and manga websites, installed from repositories',
      status: exts
        ? installed.length
          ? [`${installed.length} installed`, updates ? plural(updates, 'update') : null]
              .filter(Boolean)
              .join(' · ')
          : null
        : '…',
      empty: 'Add a repository, then install the sites you want to watch from.',
      add: (): void => {
        tab = installed.length ? 'sources' : 'repos';
      },
      addLabel: 'Install a source',
    },
    {
      tab: 'addons' as const,
      icon: 'puzzle',
      name: 'Stremio add-ons',
      purpose: 'Streams for movies, shows and anime from Stremio add-ons',
      status: addons ? (addons.length ? plural(addons.length, 'add-on') : null) : '…',
      empty: 'Paste an add-on’s link (it ends in manifest.json) to add its streams to Where to watch.',
      add: (): void => {
        tab = 'addons';
        addOpen = true;
        link = '';
        preview = null;
        previewError = null;
      },
      addLabel: 'Add add-on',
    },
    {
      tab: 'plugins' as const,
      icon: 'wand',
      name: 'Plugins (Nuvio & SkyStream)',
      purpose: 'Extra stream finders for movies, shows and anime',
      status: plugins
        ? plugins.length
          ? `${plural(plugins.length, 'repository', 'repositories')} · ${plural(providerCount, 'provider')}`
          : null
        : '…',
      empty: 'Paste a plugin repository link (or a GitHub page) to add its providers.',
      add: (): void => {
        tab = 'plugins';
        pluginOpen = true;
        pluginLink = '';
        pluginPreview = null;
        pluginError = null;
      },
      addLabel: 'Add repository',
    },
    {
      tab: 'servers' as const,
      icon: 'storage',
      name: 'Your servers & folders',
      purpose:
        'Your own Jellyfin, Emby, NAS/PC folders (WebDAV, SMB), or Suwayomi for Android manga extensions',
      status:
        servers && shares
          ? [
              ...servers.map((s) => `${s.kindName} · ${s.signedIn ? 'Signed in' : 'Signed out'}`),
              shares.length ? plural(shares.length, 'shared folder') : null,
              suwayomi?.length ? plural(suwayomi.length, 'Suwayomi server') : null,
            ]
              .filter(Boolean)
              .join(' · ') || null
          : '…',
      empty: 'Sign in to your Jellyfin or Emby server, or add a folder from your NAS or PC.',
      add: (): void => {
        tab = 'servers';
        openAddServer();
      },
      addLabel: 'Add server',
    },
    {
      tab: null,
      icon: 'rocket',
      name: 'Streaming setup',
      purpose: 'Torrent streaming and TorBox (debrid)',
      status: `Torrents ${downloads.prefs.torrent.enabled ? 'on' : 'off'} · TorBox ${torboxOn ? 'connected' : 'not connected'}`,
      empty: '',
      add: (): void => void goto('/settings/player#torrents'),
      addLabel: 'Open settings',
    },
  ]);

  async function addRepo() {
    repoError = null;
    const link = repoUrl.trim();
    repoErrorKind = repoLinkKind(link);
    if (repoErrorKind) {
      repoError = repoLinkMessage(repoErrorKind, 'media');
      return;
    }
    try {
      await mediaApi.addRepo(link);
      repoUrl = '';
      await Promise.all([loadRepos(), loadExts()]);
    } catch (e) {
      ({ kind: repoErrorKind, text: repoError } = explainRepoFailure(link, 'media', e));
    }
  }
</script>

{#snippet yourServers()}
  <!-- Your servers and shared folders next to the sources: each opens its own library directly. -->
  {#if servers?.length || shares?.length}
    <section class="sec">
      <h2 class="t-overline">Your servers</h2>
      <div class="list">
        {#each servers ?? [] as s (s.sourceId)}
          <a
            class="row link"
            href={s.signedIn ? serverHref(s) : undefined}
            onclick={(e) => {
              if (!s.signedIn) {
                e.preventDefault();
                openAddServer(s);
              }
            }}
          >
            <IconSquare icon="server" color={s.kind === 'emby' ? 'green' : 'purple'} size={36} />
            <span class="main">
              <span class="name">{s.name} <span class="tag">{s.kindName}</span></span>
              <span class="sub" class:warnText={!s.signedIn}>
                {s.signedIn ? `Browse your ${s.kindName} library` : 'Signed out: sign in again'}
              </span>
            </span>
            <Icon name="forward" size={16} />
          </a>
        {/each}
        {#each shares ?? [] as s (s.sourceId)}
          <a
            class="row link"
            href={s.signedIn ? shareHref(s) : undefined}
            onclick={(e) => {
              if (!s.signedIn) {
                e.preventDefault();
                openAddServer(s);
              }
            }}
          >
            <IconSquare icon="folder-tree" color="blue" size={36} />
            <span class="main">
              <span class="name">{s.name} <span class="tag">{s.kindName}</span></span>
              <span class="sub" class:warnText={!s.signedIn}>
                {s.signedIn ? 'Browse the shared folder' : 'Password missing: add it again'}
              </span>
            </span>
            <Icon name="forward" size={16} />
          </a>
        {/each}
      </div>
    </section>
  {/if}
{/snippet}

<Page title={titles[tab]} eyebrow={info.label}>
  {#snippet actions()}
    {#if tab !== 'hub'}
      <Button icon="back" onclick={() => (tab = tab === 'repos' ? 'sources' : 'hub')}>
        {tab === 'repos' ? 'Sources' : 'All sources'}
      </Button>
    {/if}
    {#if tab === 'sources'}
      <Button onclick={() => (tab = 'repos')}>Manage repositories</Button>
      <IconButton
        icon="refresh"
        label="Check for updates"
        class={refreshing ? 'spinning' : ''}
        onclick={async () => {
          refreshing = true;
          await loadExts(true);
          refreshing = false;
        }}
      />
    {:else if tab === 'addons'}
      <Button
        variant="mode"
        icon="plus"
        onclick={() => ((addOpen = true), (link = ''), (preview = null), (previewError = null))}
      >
        Add add-on
      </Button>
    {:else if tab === 'servers'}
      <Button variant="mode" icon="plus" onclick={() => openAddServer()}>Add server</Button>
    {:else if tab === 'plugins'}
      <Button
        variant="mode"
        icon="plus"
        onclick={() => ((pluginOpen = true), (pluginLink = ''), (pluginPreview = null), (pluginError = null))}
      >
        Add repository
      </Button>
    {/if}
  {/snippet}

  {#if tab === 'hub'}
    {@render yourServers()}
    <div class="hub">
      {#each cards as card (card.name)}
        <div class="hubcard">
          <button
            type="button"
            class="hubopen"
            onclick={() => (card.tab ? (tab = card.tab) : card.add())}
            aria-label="Open {card.name}"
          >
            <span class="hubicon"><Icon name={card.icon} size={22} /></span>
            <span class="hubtext">
              <span class="hubname">{card.name}</span>
              <span class="hubpurpose">{card.purpose}</span>
              {#if card.status}
                <span class="hubstatus">{card.status}</span>
              {:else}
                <span class="hubstatus none">Not set up yet</span>
                <span class="hubempty">{card.empty}</span>
              {/if}
            </span>
            <Icon name="forward" size={16} />
          </button>
          {#if card.tab === 'servers'}
            <p class="hubnote">
              {SUWAYOMI_WHY}
              <button type="button" class="guide" onclick={() => void openLink(SUWAYOMI_GUIDE)}>
                How to set it up
              </button>
            </p>
          {/if}
          {#if card.tab}
            <Button size="sm" variant="mode" icon="plus" onclick={card.add}>{card.addLabel}</Button>
          {/if}
        </div>
      {/each}
    </div>
  {:else if tab === 'sources'}
    {@render yourServers()}
    {#if error}
      <div class="sec">
        <EmptyState icon="alert" title="Couldn't load the sources" message={error} />
      </div>
    {:else if !exts}
      <div class="list">
        {#each [0, 1, 2] as i (i)}<div class="row"><Skeleton width="50%" /></div>{/each}
      </div>
    {:else}
      {#each [['Installed', installed], ['Available', available]] as const as [label, list] (label)}
        {#if list.length}
          <section class="sec">
            <h2 class="t-overline">{label}</h2>
            <div class="list">
              {#each list as e (e.repoUrl + e.id)}
                <div class="row">
                  <SourceIcon src={e.iconUrl} name={e.name} />
                  <span class="main">
                    <span class="name">
                      {e.name}
                      {#if !e.verified}<span class="tag warn">Unverified</span>{/if}
                      {#if e.nsfw}<span class="tag">18+</span>{/if}
                      {#if e.broken}<span class="tag bad">Broken</span>{/if}
                    </span>
                    <span class="sub">
                      {e.broken ??
                        [langName(e.lang), e.types.join(', '), `v${e.versionName}`]
                          .filter(Boolean)
                          .join(' · ')}
                    </span>
                  </span>
                  {#if e.installed}
                    {#if e.hasSettings}
                      <IconButton icon="settings" label="Settings" onclick={() => void openSettings(e)} />
                    {/if}
                    {#if e.hasUpdate}
                      <Button
                        size="sm"
                        variant="mode"
                        loading={busy[e.sourceId]}
                        onclick={() => void install(e)}
                      >
                        Update
                      </Button>
                    {/if}
                    <IconButton icon="trash" label="Uninstall" onclick={() => void uninstall(e)} />
                  {:else if !e.supported}
                    <span class="sub">Needs a newer Yorin</span>
                  {:else}
                    <Button size="sm" loading={busy[e.sourceId]} onclick={() => void install(e)}>
                      Install
                    </Button>
                  {/if}
                </div>
              {/each}
            </div>
          </section>
        {/if}
      {/each}
      {#if !exts.length}
        <div class="sec">
          <EmptyState
            icon="puzzle"
            title="No media sources yet"
            message="Sources are anime and manga websites, installed from repositories. Add a repository's link, then install the sites you want."
          >
            {#snippet actions()}
              <Button variant="mode" icon="plus" onclick={() => (tab = 'repos')}>Add a repository</Button>
            {/snippet}
          </EmptyState>
        </div>
      {/if}
    {/if}
  {:else if tab === 'addons'}
    {#if !addons}
      <div class="list">
        {#each [0, 1, 2] as i (i)}<div class="row"><Skeleton width="50%" /></div>{/each}
      </div>
    {:else}
      <section class="sec">
        <div class="list">
          {#each addons as a, i (a.key)}
            <div class="row">
              <span class="order">
                <button
                  type="button"
                  aria-label="Move up"
                  disabled={i === 0}
                  onclick={() => void move(a, -1)}
                >
                  <Icon name="arrow-up" size={13} />
                </button>
                <button
                  type="button"
                  aria-label="Move down"
                  disabled={i === addons.length - 1}
                  onclick={() => void move(a, 1)}
                >
                  <Icon name="arrow-down" size={13} />
                </button>
              </span>
              <SourceIcon src={a.logo} name={a.name} />
              <span class="main">
                <span class="name">
                  {a.name}
                  {#if a.builtIn}<span class="tag">Built in</span>{/if}
                  {#if a.returnsTorrents}<span
                      class="tag"
                      title="This add-on returns torrent streams: listed only with torrent streaming on (Settings › Anime, Movies & TV)"
                    >
                      Torrents
                    </span>{/if}
                </span>
                <span class="sub" class:warnText={a.needsSetup}>
                  {a.needsSetup ? 'Needs setting up again' : `${serves(a)} · ${a.host}`}
                </span>
              </span>
              <IconButton
                icon="trash"
                label="Remove add-on"
                onclick={() => ((removeTarget = a), (removeOpen = true))}
              />
              <Toggle
                label="Enabled"
                checked={a.enabled}
                disabled={a.needsSetup}
                onchange={(v) => void toggleAddon(a, v)}
              />
            </div>
          {/each}
        </div>
        <p class="foot">
          Streams are listed in this order, web and debrid streams before torrents. Torrent results stay
          hidden unless torrent streaming is on (Settings › Anime, Movies &amp; TV).
        </p>
      </section>
    {/if}
  {:else if tab === 'servers'}
    {#if !servers}
      <div class="list">
        {#each [0, 1] as i (i)}<div class="row"><Skeleton width="50%" /></div>{/each}
      </div>
    {:else if !servers.length && !shares?.length && !suwayomi?.length}
      <div class="sec">
        <EmptyState
          icon="storage"
          title="Watch from your own server"
          message="Sign in to your Jellyfin or Emby server, or add a WebDAV shared folder from your NAS or PC, to browse and play your movies and shows. Add a Suwayomi server for Android manga extensions."
        >
          {#snippet actions()}
            <Button variant="mode" icon="plus" onclick={() => openAddServer()}>Add server</Button>
          {/snippet}
        </EmptyState>
      </div>
    {:else}
      <section class="sec">
        <div class="list">
          {#each servers as s (s.sourceId)}
            <div class="row">
              <SourceIcon src={null} name={s.name} />
              <a class="main link" href={serverHref(s)}>
                <span class="name">{s.name} <span class="tag">{s.kindName}</span></span>
                <span class="sub" class:warnText={!s.signedIn}>{serverLine(s)}</span>
              </a>
              {#if !s.signedIn}
                <Button size="sm" variant="mode" onclick={() => openAddServer(s)}>Sign in</Button>
              {:else}
                <Button size="sm" onclick={() => void goto(serverHref(s))}>Browse</Button>
              {/if}
              <IconButton
                icon="trash"
                label="Remove server"
                onclick={() => ((removeServer = s), (removeServerOpen = true))}
              />
            </div>
          {/each}
          {#each shares ?? [] as s (s.sourceId)}
            <div class="row">
              <SourceIcon src={null} name={s.name} />
              <a class="main link" href={shareHref(s)}>
                <span class="name">{s.name} <span class="tag">{s.kindName}</span></span>
                <span class="sub" class:warnText={!s.signedIn}>{shareLine(s)}</span>
              </a>
              {#if !s.signedIn}
                <Button size="sm" variant="mode" onclick={() => openAddServer(s)}>Add again</Button>
              {:else}
                <Button size="sm" onclick={() => void goto(shareHref(s))}>Browse</Button>
              {/if}
              <IconButton
                icon="trash"
                label="Remove shared folder"
                onclick={() => ((removeShare = s), (removeShareOpen = true))}
              />
            </div>
          {/each}
          {#each suwayomi ?? [] as s (s.serverId)}
            <div class="row">
              <SourceIcon src={null} name={s.name} />
              <a class="main link" href={suwayomiHref(s)}>
                <span class="name">{s.name} <span class="tag">Suwayomi</span></span>
                <span class="sub" class:warnText={!s.signedIn}>{suwayomiLine(s)}</span>
              </a>
              {#if !s.signedIn}
                <Button size="sm" variant="mode" onclick={() => openAddServer(s)}>Add again</Button>
              {:else}
                <Button size="sm" onclick={() => void goto(suwayomiHref(s))}>Open</Button>
              {/if}
              <IconButton
                icon="trash"
                label="Remove Suwayomi server"
                onclick={() => ((removeSuwayomi = s), (removeSuwayomiOpen = true))}
              />
            </div>
          {/each}
        </div>
        <p class="foot">
          Titles from your servers and shared folders open like any other and land in your Movies &amp; TV
          library; Suwayomi sources are manga sources, so their titles go to your manga library. Yorin talks
          only to the servers you add; sign-in tokens and passwords stay in the system keychain.
        </p>
        <p class="foot">
          {SUWAYOMI_WHY}
          <button type="button" class="guide" onclick={() => void openLink(SUWAYOMI_GUIDE)}>
            How to set it up
          </button>
        </p>
      </section>
    {/if}
  {:else if tab === 'plugins'}
    {#if !plugins}
      <div class="list">
        {#each [0, 1, 2] as i (i)}<div class="row"><Skeleton width="50%" /></div>{/each}
      </div>
    {:else if !plugins.length}
      <div class="sec">
        <EmptyState
          icon="puzzle"
          title="No plugin repositories"
          message="Plugins find extra streams for movies, shows and anime. Paste a Nuvio or SkyStream repository link, a bundle of repositories, or a GitHub repository page."
        >
          {#snippet actions()}
            <Button
              variant="mode"
              icon="plus"
              onclick={() => (
                (pluginOpen = true),
                (pluginLink = ''),
                (pluginPreview = null),
                (pluginError = null)
              )}
            >
              Add repository
            </Button>
          {/snippet}
        </EmptyState>
      </div>
    {:else}
      {#each plugins as r (r.url)}
        <section class="sec">
          <div class="repohead">
            <span class="main">
              <span class="name">{r.name}</span>
              <span class="sub">
                {[
                  r.format === 'skystream' ? 'SkyStream' : null,
                  r.host,
                  r.version ? `v${r.version}` : null,
                  r.author,
                ]
                  .filter(Boolean)
                  .join(' · ')}
              </span>
            </span>
            <IconButton
              icon="refresh"
              label="Update {r.name}"
              class={busy[`plugin:${r.url}`] ? 'spinning' : ''}
              onclick={() => void updatePlugins(r)}
            />
            <IconButton
              icon="trash"
              label="Remove {r.name}"
              onclick={() => ((pluginRemove = r), (pluginRemoveOpen = true))}
            />
          </div>
          <div class="list">
            {#each r.providers as p (p.id)}
              <div class="row">
                <SourceIcon src={p.logo} name={p.name} />
                <span class="main">
                  <span class="name">
                    {p.name}
                    {#if p.error && p.ready}<span class="tag warn" title={p.error}>Update failed</span>{/if}
                    {#if p.hasSettings}<span
                        class="tag"
                        title="This provider has settings Yorin can't show yet; it runs with its defaults"
                      >
                        Default settings
                      </span>{/if}
                  </span>
                  <span
                    class="sub"
                    class:warnText={p.offByRepository || p.unsupported || !p.ready}
                    title={p.description ?? undefined}
                  >
                    {pluginNote(p)}
                  </span>
                </span>
                <Toggle
                  label="Enabled"
                  checked={p.enabled}
                  disabled={p.offByRepository || p.unsupported || !p.ready}
                  onchange={(v) => void togglePlugin(p, v)}
                />
              </div>
            {/each}
          </div>
        </section>
      {/each}
    {/if}
    <section class="sec">
      <div class="list">
        <div class="row">
          <span class="main">
            <span class="name">TMDB API key</span>
            <span class="sub">{tmdbSet ? 'Saved in the keychain' : 'Not set'}</span>
          </span>
          {#if tmdbSet}
            <Button size="sm" variant="ghost" onclick={() => void saveTmdb(null)}>Remove</Button>
          {:else}
            <input class="key" placeholder="Paste key" aria-label="TMDB API key" bind:value={tmdbKey} />
            <Button size="sm" disabled={!tmdbKey.trim()} onclick={() => void saveTmdb(tmdbKey.trim())}>
              Save
            </Button>
          {/if}
        </div>
      </div>
      <p class="foot">
        Providers find streams for movies and episodes by their TMDB id. Cinemeta titles have one; for the
        others Yorin looks it up with your own TMDB API key (v3, free at themoviedb.org), which is also handed
        to the providers as TMDB_API_KEY, as the Nuvio app does. It is the same key as Settings › Tracking ›
        Discover. SkyStream plugins search their site for the title by name and year instead, so they don't
        need the key.
      </p>
      <p class="foot">
        Plugins are third-party code from the repository's author, not from Yorin. They run in a sandbox (no
        files, a time and memory limit, network only through Yorin's guarded client) and their streams are
        listed like add-on streams, web and debrid before torrents. Torrent results follow the torrent
        streaming setting.
      </p>
    </section>
  {:else}
    <section class="sec">
      <div class="list">
        {#each repos ?? [] as r (r.url)}
          <div class="row">
            <span class="main">
              <span class="name">
                {r.name || r.url}
                {#if r.kind === 'zangetsu'}<span class="tag warn">Unverified</span>{/if}
              </span>
              <span class="sub">{r.url}</span>
            </span>
            <IconButton
              icon="trash"
              label="Remove repository"
              onclick={() =>
                void mediaApi.removeRepo(r.url).then(() => Promise.all([loadRepos(), loadExts()]))}
            />
          </div>
        {:else}
          <div class="row">
            <span class="main">
              <span class="sub">No extension repositories yet. Add one by pasting its URL.</span>
            </span>
            <FindRepositories />
          </div>
        {/each}
      </div>
      {#if repos?.length}<div class="find"><FindRepositories /></div>{/if}
      <form
        class="add"
        onsubmit={(e) => {
          e.preventDefault();
          void addRepo();
        }}
      >
        <input bind:value={repoUrl} placeholder="https://…/media.json" aria-label="Repository link" />
        <Button type="submit" disabled={!repoUrl.trim()}>Add</Button>
      </form>
      {#if repoError}
        <p class="err">
          {repoError}
          {#if repoErrorKind === 'aniyomi'}
            <Button onclick={() => (tab = 'addons')}>Open Add-ons</Button>
          {/if}
        </p>
      {/if}
      <p class="foot">
        Third-party repositories are not checked by Yorin. Sources from Zangetsu repositories are marked
        Unverified.
      </p>
    </section>
  {/if}
</Page>

<Sheet bind:open={settingsOpen} label="Source settings" width={460}>
  <div class="sheet">
    <h2 class="t-title3">{settingsFor?.name ?? 'Settings'}</h2>
    {#if !settingsData}
      <Skeleton height="40px" />
    {:else}
      {#each settingsData.definitions as d (d.key)}
        <div class="setting">
          <span class="lbl">{d.label}</span>
          {#if d.type === 'bool'}
            <Toggle
              label={d.label}
              checked={!!settingsData.values[d.key]}
              onchange={(v) => void setSetting(d.key, v)}
            />
          {:else if d.type === 'enum'}
            <select
              value={String(settingsData.values[d.key] ?? d.default ?? '')}
              onchange={(e) => void setSetting(d.key, e.currentTarget.value)}
            >
              {#each d.options as o (o.value)}<option value={o.value}>{o.label}</option>{/each}
            </select>
          {:else if d.type === 'secret'}
            <input
              type="password"
              placeholder={settingsData.values[d.key] === '' ? 'Saved in the keychain' : 'Not set'}
              onchange={(e) => void setSetting(d.key, e.currentTarget.value)}
            />
          {:else}
            <input
              value={String(settingsData.values[d.key] ?? '')}
              onchange={(e) => void setSetting(d.key, e.currentTarget.value)}
            />
          {/if}
        </div>
      {:else}
        <p class="t-2">This source has no settings.</p>
      {/each}
    {/if}
    <div class="end"><Button variant="mode" onclick={() => (settingsOpen = false)}>Done</Button></div>
  </div>
</Sheet>

<Sheet bind:open={addOpen} label="Add add-on" width={480}>
  <div class="sheet">
    <h2 class="t-title3">Add add-on</h2>
    <p class="t-2">Paste an add-on link (manifest.json or stremio://).</p>
    <form
      class="add"
      onsubmit={(e) => {
        e.preventDefault();
        void doPreview();
      }}
    >
      <input
        bind:value={link}
        placeholder="https://…/manifest.json"
        aria-label="Add-on link"
        data-autofocus
      />
      {#if link.trim()}
        <Button type="submit" loading={previewing}>Preview</Button>
      {:else}
        <Button type="button" onclick={paste}>Paste</Button>
      {/if}
    </form>
    {#if previewError}<p class="err">{previewError}</p>{/if}
    {#if preview}
      <div class="card">
        <div class="cardhead">
          <SourceIcon src={preview.logo} name={preview.name} size={48} />
          <span class="main">
            <span class="name big">{preview.name}</span>
            <span class="sub">v{preview.version} · {preview.host}</span>
          </span>
        </div>
        {#if preview.description}<p class="desc">{preview.description}</p>{/if}
        <div class="caps">
          {#each preview.types as t (t)}<span class="cap">{t}</span>{/each}
          {#each preview.resources as r (r)}<span class="cap tint">{r}</span>{/each}
        </div>
        {#if preview.configurationRequired}<p class="warnText">
            This add-on needs to be configured on its site first.
          </p>{/if}
      </div>
      <Button variant="mode" full loading={installing} onclick={doInstall}>
        {preview.replaces ? 'Update add-on' : 'Install'}
      </Button>
    {/if}
  </div>
</Sheet>

<AddServerSheet
  bind:open={serverOpen}
  prefill={serverPrefill}
  onadded={() => void Promise.all([loadServers(), loadShares(), loadSuwayomi()])}
/>

<ConfirmSheet
  bind:open={removeSuwayomiOpen}
  title="Remove {removeSuwayomi?.name ?? 'server'}?"
  message="Yorin forgets it and its password. Titles in your library stay, and come back when you add it again."
  confirm="Remove server"
  onconfirm={() =>
    removeSuwayomi &&
    void suwayomiApi
      .remove(removeSuwayomi.serverId)
      .then(loadSuwayomi)
      .catch((e) => ui.toast({ title: 'Could not remove it', detail: errorText(e), tone: 'danger' }))}
/>

<ConfirmSheet
  bind:open={removeServerOpen}
  title="Remove {removeServer?.name ?? 'server'}?"
  message="Yorin signs out of it. Titles in your library stay."
  confirm="Remove server"
  onconfirm={() =>
    removeServer &&
    void serversApi
      .remove(removeServer.sourceId)
      .then(loadServers)
      .catch((e) => ui.toast({ title: 'Could not remove it', detail: errorText(e), tone: 'danger' }))}
/>

<ConfirmSheet
  bind:open={removeShareOpen}
  title="Remove {removeShare?.name ?? 'shared folder'}?"
  message="Yorin forgets it and its password. Titles in your library stay."
  confirm="Remove shared folder"
  onconfirm={() =>
    removeShare &&
    void sharesApi
      .remove(removeShare.sourceId)
      .then(loadShares)
      .catch((e) => ui.toast({ title: 'Could not remove it', detail: errorText(e), tone: 'danger' }))}
/>

<ConfirmSheet
  bind:open={removeOpen}
  title="Remove {removeTarget?.name ?? 'add-on'}?"
  message="Titles in your library stay."
  confirm="Remove add-on"
  onconfirm={() => removeTarget && void mediaApi.removeAddon(removeTarget.key).then(loadAddons)}
/>

<Sheet bind:open={pluginOpen} label="Add plugin repository" width={500}>
  <div class="sheet">
    <h2 class="t-title3">Add plugin repository</h2>
    <p class="t-2">
      Paste the link to a Nuvio repository (its manifest.json, or the folder that holds it), a SkyStream
      repository (its repo.json), a bundle that lists several repositories (such as a mega_repo.json), or a
      GitHub repository page. CloudStream repositories can't be added: their extensions are Android code made
      for the CloudStream app.
    </p>
    <form
      class="add"
      onsubmit={(e) => {
        e.preventDefault();
        void previewPlugins();
      }}
    >
      <input
        bind:value={pluginLink}
        placeholder="https://…/manifest.json"
        aria-label="Repository link"
        data-autofocus
      />
      {#if pluginLink.trim()}
        <Button type="submit" loading={pluginBusy && !pluginPreview}>Preview</Button>
      {:else}
        <Button type="button" onclick={pastePlugins}>Paste</Button>
      {/if}
    </form>
    {#if pluginError}<p class="err">{pluginError}</p>{/if}
    {#if pluginPreview}
      <div class="card">
        <div class="cardhead">
          <span class="main">
            <span class="name big">{pluginPreview.name}</span>
            <span class="sub">
              {[
                pluginPreview.format === 'skystream'
                  ? 'SkyStream'
                  : pluginPreview.format === 'bundle'
                    ? 'Bundle'
                    : null,
                pluginPreview.version ? `v${pluginPreview.version}` : null,
                pluginPreview.host,
                pluginPreview.author,
              ]
                .filter(Boolean)
                .join(' · ')}
            </span>
          </span>
        </div>
        {#if pluginPreview.description}<p class="desc">{pluginPreview.description}</p>{/if}
        {#if pluginPreview.bundle.length}
          <div class="caps">
            {#each pluginPreview.bundle as r (r)}
              <span class="cap tint">{r.replace(/^https?:\/\//, '')}</span>
            {/each}
          </div>
          <p class="sub">Each repository is added on its own, with its providers turned on.</p>
        {:else}
          <div class="caps">
            {#each pluginPreview.providers as p (p.id)}
              <span class="cap" class:tint={p.enabled}>{p.name}</span>
            {/each}
          </div>
          <p class="sub">
            {pluginPreview.providers.length} provider{pluginPreview.providers.length === 1 ? '' : 's'},
            {pluginPreview.providers.filter((p) => p.enabled).length} turned on. You can switch each one later.
          </p>
        {/if}
      </div>
      <p class="third">
        <Icon name="alert" size={15} />
        <span>
          Plugins are third-party code you choose to install. Yorin doesn't check what they do or the sites
          they get streams from. They run sandboxed, with network access only. Add repositories you trust.
        </span>
      </p>
      <Button variant="mode" full loading={pluginBusy} onclick={addPlugins}>
        {pluginPreview.bundle.length
          ? `Add ${pluginPreview.bundle.length} repositories`
          : pluginPreview.added
            ? 'Update repository'
            : 'Add repository'}
      </Button>
    {/if}
  </div>
</Sheet>

<ConfirmSheet
  bind:open={pluginRemoveOpen}
  title="Remove {pluginRemove?.name ?? 'repository'}?"
  message="Its providers stop finding streams. Titles in your library stay."
  confirm="Remove repository"
  onconfirm={() => pluginRemove && void mediaApi.removePluginRepo(pluginRemove.url).then(loadPlugins)}
/>

<style>
  .hub {
    display: grid;
    grid-template-columns: repeat(auto-fill, minmax(min(100%, 380px), 1fr));
    gap: 12px;
    max-width: 980px;
  }
  .hubcard {
    display: flex;
    flex-direction: column;
    align-items: flex-start;
    gap: 10px;
    padding: 14px;
    border-radius: var(--radius-lg);
    background: var(--color-card);
    box-shadow: 0 0 0 0.5px var(--color-hairline);
  }
  .hubopen {
    display: flex;
    align-items: flex-start;
    gap: 14px;
    width: 100%;
    padding: 0;
    border: 0;
    background: none;
    color: var(--color-text);
    text-align: left;
    cursor: pointer;
  }
  .hubopen:hover .hubname {
    color: var(--mode-accent);
  }
  .hubicon {
    flex: none;
    display: grid;
    place-items: center;
    width: 44px;
    height: 44px;
    border-radius: 12px;
    background: color-mix(in srgb, var(--mode-accent) 16%, transparent);
    color: var(--mode-accent);
  }
  .hubtext {
    flex: 1;
    display: flex;
    flex-direction: column;
    gap: 3px;
    min-width: 0;
  }
  .hubname {
    font-weight: 700;
    font-size: 16px;
  }
  .hubpurpose {
    font-size: 13px;
    color: var(--color-text-2);
  }
  .hubstatus {
    margin-top: 4px;
    font-size: 12.5px;
    font-weight: 600;
    color: var(--color-text);
  }
  .hubstatus.none {
    color: var(--color-text-3);
  }
  .hubempty {
    font-size: 12.5px;
    color: var(--color-text-3);
  }
  .hubnote {
    font-size: 12.5px;
    color: var(--color-text-2);
  }
  .guide {
    padding: 0;
    border: none;
    background: none;
    color: var(--mode-accent);
    font: inherit;
    font-weight: 600;
    cursor: pointer;
  }
  .guide:hover {
    text-decoration: underline;
  }
  .sec {
    display: flex;
    flex-direction: column;
    gap: 8px;
    max-width: 860px;
  }
  .list {
    display: flex;
    flex-direction: column;
    border-radius: var(--radius-lg);
    background: var(--color-card);
    box-shadow: 0 0 0 0.5px var(--color-hairline);
    overflow: hidden;
  }
  .row {
    display: flex;
    align-items: center;
    gap: 12px;
    min-height: 60px;
    padding: 8px 14px;
    border-bottom: 0.5px solid var(--color-separator);
  }
  .row:last-child {
    border-bottom: none;
  }
  .main {
    flex: 1;
    display: flex;
    flex-direction: column;
    min-width: 0;
  }
  .name {
    display: flex;
    align-items: center;
    gap: 8px;
    font-weight: 600;
    font-size: 14.5px;
  }
  .name.big {
    font-size: 17px;
  }
  .sub {
    font-size: 12.5px;
    color: var(--color-text-2);
    white-space: nowrap;
    overflow: hidden;
    text-overflow: ellipsis;
  }
  .tag {
    padding: 1px 7px;
    border-radius: 8px;
    background: var(--color-fill);
    color: var(--color-text-2);
    font-size: 11px;
    font-weight: 700;
  }
  .tag.warn {
    background: color-mix(in srgb, #ff9500 16%, transparent);
    color: #e08600;
  }
  .tag.bad {
    background: color-mix(in srgb, #ff3b30 16%, transparent);
    color: #ff3b30;
  }
  .warnText {
    color: #e08600;
  }
  .order {
    display: flex;
    flex-direction: column;
    gap: 2px;
  }
  .order button {
    display: grid;
    place-items: center;
    width: 22px;
    height: 18px;
    border: none;
    border-radius: 5px;
    background: var(--color-fill);
    color: var(--color-text-2);
  }
  .order button:disabled {
    opacity: 0.35;
  }
  .foot {
    font-size: 12px;
    color: var(--color-text-2);
    padding: 0 6px;
  }
  .add {
    display: flex;
    gap: 8px;
  }
  .add input,
  .setting input,
  .setting select {
    flex: 1;
    height: 36px;
    padding: 0 12px;
    border: none;
    border-radius: var(--radius-sm);
    background: var(--color-fill);
    color: var(--color-text);
  }
  .err {
    color: #ff3b30;
    font-size: 13px;
  }
  .link {
    color: inherit;
    text-decoration: none;
  }
  a.row.link {
    cursor: pointer;
    transition: background var(--dur-fast);
  }
  a.row.link:hover {
    background: var(--color-hover);
  }
  a.row.link > :global(.yorin-icon:last-child) {
    color: var(--color-text-3);
    flex: none;
  }
  .sheet {
    display: flex;
    flex-direction: column;
    gap: 12px;
  }
  .setting {
    display: flex;
    align-items: center;
    gap: 12px;
  }
  .setting .lbl {
    flex: 1;
    font-size: 14px;
  }
  .setting input,
  .setting select {
    flex: 0 0 200px;
  }
  .end {
    display: flex;
    justify-content: flex-end;
  }
  .card {
    display: flex;
    flex-direction: column;
    gap: 10px;
    padding: 14px;
    border-radius: 14px;
    background: var(--color-card);
    box-shadow: 0 0 0 0.5px var(--color-hairline);
  }
  .cardhead {
    display: flex;
    gap: 12px;
    align-items: center;
  }
  .desc {
    font-size: 13.5px;
    display: -webkit-box;
    -webkit-line-clamp: 4;
    line-clamp: 4;
    -webkit-box-orient: vertical;
    overflow: hidden;
  }
  .caps {
    display: flex;
    flex-wrap: wrap;
    gap: 6px;
  }
  .cap {
    padding: 2px 9px;
    border-radius: 10px;
    background: var(--color-fill);
    font-size: 12px;
    font-weight: 600;
  }
  .cap.tint {
    background: color-mix(in srgb, var(--mode-accent) 14%, transparent);
    color: var(--mode-accent);
  }
  :global(.spinning .yorin-icon) {
    animation: spin 0.9s linear infinite;
  }
  @keyframes spin {
    to {
      transform: rotate(360deg);
    }
  }
  .find {
    display: flex;
    justify-content: center;
    margin-top: 8px;
  }
  .repohead {
    display: flex;
    align-items: center;
    gap: 8px;
    padding: 0 6px;
  }
  .key {
    height: 32px;
    width: 200px;
    padding: 0 10px;
    border: none;
    border-radius: var(--radius-sm);
    background: var(--color-fill);
    color: var(--color-text);
  }
  .third {
    display: flex;
    gap: 8px;
    align-items: flex-start;
    padding: 10px 12px;
    border-radius: 12px;
    background: color-mix(in srgb, #ff9500 12%, transparent);
    color: var(--color-text);
    font-size: 13px;
  }
  .third :global(.yorin-icon) {
    flex: none;
    margin-top: 2px;
    color: #e08600;
  }
</style>
