<script lang="ts">
  import { goto } from '$app/navigation';
  import { page } from '$app/state';
  import { errorText } from '$lib/api';
  import Button from '$lib/ds/components/Button.svelte';
  import EmptyState from '$lib/ds/components/EmptyState.svelte';
  import Icon from '$lib/ds/components/Icon.svelte';
  import IconButton from '$lib/ds/components/IconButton.svelte';
  import SearchField from '$lib/ds/components/SearchField.svelte';
  import Segmented from '$lib/ds/components/Segmented.svelte';
  import Skeleton from '$lib/ds/components/Skeleton.svelte';
  import Page from '$lib/components/Page.svelte';
  import ConfirmSheet from '$lib/manga/ConfirmSheet.svelte';
  import SourceIcon from '$lib/manga/SourceIcon.svelte';
  import { langName } from '$lib/manga/format';
  import { sources as sourcesStore } from '$lib/manga/stores.svelte';
  import AddServerSheet from '$lib/media/AddServerSheet.svelte';
  import {
    openLink,
    SUWAYOMI_GUIDE,
    suwayomiApi,
    suwayomiLine,
    type SuwayomiAction,
    type SuwayomiExtension,
    type SuwayomiServer,
    type SuwayomiSource,
  } from '$lib/media/suwayomi';
  import { settings } from '$lib/settings/settings.svelte';
  import { ui } from '$lib/stores/ui.svelte';

  /**
   * A Suwayomi server (`docs/SUWAYOMI.md`): its sources, each opening the normal manga source page, and its
   * extensions (install, update, remove on the server; the source list is re-read after each). Opening the page
   * re-reads the server's sources; offline, the stored list still shows.
   */
  const serverId = $derived(page.params.id ?? '');
  type Tab = 'sources' | 'extensions';
  let tab = $state<Tab>(page.url.searchParams.get('tab') === 'extensions' ? 'extensions' : 'sources');
  let server = $state<SuwayomiServer | null>(null);
  let missing = $state(false);
  let offline = $state<string | null>(null);
  let exts = $state<SuwayomiExtension[] | null>(null);
  let extError = $state<string | null>(null);
  let extQuery = $state('');
  let busy = $state<Record<string, boolean>>({});
  let refreshing = $state(false);
  let removeOpen = $state(false);
  let addAgainOpen = $state(false);

  $effect(() => {
    const id = serverId;
    server = null;
    missing = false;
    offline = null;
    exts = null;
    void (async () => {
      const list = await suwayomiApi.list().catch(() => []);
      const stored = list.find((s) => s.serverId === id) ?? null;
      if (id !== serverId) return;
      server = stored;
      missing = !stored;
      if (!stored?.signedIn) return;
      try {
        server = await suwayomiApi.refreshSources(id);
        void sourcesStore.load();
      } catch (e) {
        offline = errorText(e);
      }
    })();
  });

  async function loadExts(refresh = false) {
    if (!server) return;
    try {
      exts = await suwayomiApi.extensions(server.serverId, refresh);
      extError = null;
    } catch (e) {
      extError = errorText(e);
    }
  }

  $effect(() => {
    if (tab === 'extensions' && server && !exts && !extError) void loadExts();
  });

  const shownExts = $derived(
    (exts ?? []).filter((e) => {
      const q = extQuery.trim().toLowerCase();
      return !q || e.name.toLowerCase().includes(q) || langName(e.lang).toLowerCase().includes(q);
    }),
  );
  const updatable = $derived(shownExts.filter((e) => e.installed && e.hasUpdate));
  const installed = $derived(shownExts.filter((e) => e.installed && !e.hasUpdate));
  const available = $derived(shownExts.filter((e) => !e.installed && !e.obsolete));
  const updateCount = $derived((exts ?? []).filter((e) => e.hasUpdate).length);

  const verbs: Record<SuwayomiAction, [string, string]> = {
    install: ['Installed', 'install'],
    update: ['Updated', 'update'],
    uninstall: ['Removed', 'remove'],
  };

  async function act(e: SuwayomiExtension, action: SuwayomiAction) {
    if (!server) return;
    busy = { ...busy, [e.pkgName]: true };
    const [done, verb] = verbs[action];
    try {
      server = await suwayomiApi.extensionAction(server.serverId, e.pkgName, action);
      ui.toast({
        title: `${done} ${e.name}`,
        detail: action === 'uninstall' ? 'Titles from it stay in your library.' : 'Its sources are ready.',
        tone: 'success',
      });
      void sourcesStore.load();
      await loadExts();
    } catch (err) {
      ui.toast({ title: `Could not ${verb} ${e.name}`, detail: errorText(err), tone: 'danger' });
    } finally {
      busy = { ...busy, [e.pkgName]: false };
    }
  }

  /** A source opens the normal manga source page, in the Manga mode. */
  function openSource(s: SuwayomiSource, latest = false) {
    if (settings.value.mode !== 'manga' && settings.value.enabledModes.manga) settings.set('mode', 'manga');
    void goto(`/sources/${s.id}${latest ? '?list=latest' : ''}`);
  }

  async function remove() {
    if (!server) return;
    try {
      await suwayomiApi.remove(server.serverId);
      ui.toast({ title: `Removed ${server.name}`, detail: 'Titles from it stay in your library.' });
      void sourcesStore.load();
      await goto('/sources?tab=servers');
    } catch (e) {
      ui.toast({ title: 'Could not remove it', detail: errorText(e), tone: 'danger' });
    }
  }
</script>

{#snippet extRow(e: SuwayomiExtension)}
  <div class="row">
    <SourceIcon src={e.iconUrl} name={e.name} />
    <span class="main">
      <span class="name">
        {e.name}
        {#if e.nsfw}<span class="tag">18+</span>{/if}
        {#if e.obsolete}<span class="tag warn">Obsolete</span>{/if}
      </span>
      <span class="sub">{langName(e.lang)} · v{e.versionName}</span>
    </span>
    {#if e.hasUpdate}
      <Button size="sm" variant="mode" loading={busy[e.pkgName]} onclick={() => void act(e, 'update')}>
        Update
      </Button>
    {:else if !e.installed}
      <Button size="sm" loading={busy[e.pkgName]} onclick={() => void act(e, 'install')}>Install</Button>
    {/if}
    {#if e.installed}
      <IconButton
        icon="trash"
        label="Remove from the server"
        disabled={busy[e.pkgName]}
        onclick={() => void act(e, 'uninstall')}
      />
    {/if}
  </div>
{/snippet}

<Page
  title={server?.name ?? 'Suwayomi server'}
  eyebrow="Suwayomi"
  subtitle={server ? suwayomiLine(server) : undefined}
>
  {#snippet actions()}
    <!-- Back one step (manga Sources, or Sources › Your servers); straight to the servers when opened directly. -->
    <Button
      icon="back"
      onclick={() => (history.length > 1 ? history.back() : void goto('/sources?tab=servers'))}
    >
      Back
    </Button>
    {#if server}
      <Button icon="globe" onclick={() => server && void openLink(server.url)}>
        Open the server's web page
      </Button>
      <IconButton icon="trash" label="Remove server" onclick={() => (removeOpen = true)} />
    {/if}
  {/snippet}

  {#if missing}
    <EmptyState icon="alert" title="This server was removed" message="Add it again in Sources › Servers." />
  {:else if !server}
    <div class="list">
      {#each [0, 1, 2] as i (i)}<div class="row"><Skeleton width="50%" /></div>{/each}
    </div>
  {:else}
    {#if !server.signedIn}
      <div class="banner">
        <span>The password for this server is gone from the system keychain.</span>
        <Button size="sm" variant="mode" onclick={() => (addAgainOpen = true)}>Add again</Button>
      </div>
    {:else if offline}
      <div class="banner">
        <span>Couldn't reach the server ({offline}). These are the sources it had last time.</span>
      </div>
    {/if}

    <div class="bar">
      <Segmented
        label="Section"
        bind:value={tab}
        options={[
          { value: 'sources', label: `Sources · ${server.sources.length}` },
          { value: 'extensions', label: updateCount ? `Extensions · ${updateCount}` : 'Extensions' },
        ]}
      />
    </div>

    {#if tab === 'sources'}
      {#if !server.sources.length}
        <EmptyState
          icon="puzzle"
          title="No sources on this server yet"
          message="Install extensions on the server, and their sources show up here and in Sources."
        >
          {#snippet actions()}
            <Button variant="mode" icon="plus" onclick={() => (tab = 'extensions')}>Get extensions</Button>
          {/snippet}
        </EmptyState>
      {:else}
        <div class="list">
          {#each server.sources as s (s.id)}
            <div class="row">
              <button type="button" class="main btn" onclick={() => openSource(s)}>
                <SourceIcon src={s.iconUrl} name={s.name} />
                <span class="text">
                  <span class="name">
                    {s.name}
                    {#if s.nsfw}<span class="tag">18+</span>{/if}
                  </span>
                  <span class="sub">{langName(s.lang)}</span>
                </span>
              </button>
              {#if s.supportsLatest}
                <Button size="sm" variant="ghost" onclick={() => openSource(s, true)}>Latest</Button>
              {/if}
              <Icon name="forward" size={16} />
            </div>
          {/each}
        </div>
      {/if}
    {:else}
      <div class="toolbar">
        <div class="search"><SearchField bind:value={extQuery} placeholder="Find an extension" /></div>
        <IconButton
          icon="refresh"
          label="Check the server's repositories"
          class={refreshing ? 'spinning' : ''}
          disabled={refreshing}
          onclick={async () => {
            refreshing = true;
            await loadExts(true);
            refreshing = false;
          }}
        />
      </div>
      {#if extError}
        <EmptyState icon="alert" title="Couldn't load the extensions" message={extError}>
          {#snippet actions()}
            <Button variant="mode" onclick={() => ((extError = null), void loadExts())}>Try again</Button>
          {/snippet}
        </EmptyState>
      {:else if !exts}
        <div class="list">
          {#each [0, 1, 2, 3] as i (i)}<div class="row"><Skeleton width="50%" /></div>{/each}
        </div>
      {:else}
        {#each [['Updates', updatable], ['Installed', installed], ['Available', available]] as const as [label, list] (label)}
          {#if list.length}
            <section class="sec">
              <h2 class="t-overline">{label}</h2>
              <div class="list">
                {#each list as e (e.pkgName)}{@render extRow(e)}{/each}
              </div>
            </section>
          {/if}
        {/each}
        {#if !shownExts.length}
          <EmptyState
            icon="puzzle"
            title={extQuery ? `Nothing matches “${extQuery}”` : 'No extensions'}
            message={extQuery
              ? 'Try a shorter name or a language.'
              : "Add an extension repository in the server's settings, then check again."}
          />
        {/if}
      {/if}
    {/if}

    <p class="foot">
      Extensions run on your Suwayomi server, and its sources work here like any other: your library, updates
      and the reader. Covers and pages come from the server too.
      <button type="button" class="guide" onclick={() => void openLink(SUWAYOMI_GUIDE)}>
        How to set it up
      </button>
    </p>
  {/if}
</Page>

<ConfirmSheet
  bind:open={removeOpen}
  title="Remove {server?.name ?? 'server'}?"
  message="Yorin forgets it and its password. Titles in your library stay, and come back when you add it again."
  confirm="Remove server"
  onconfirm={() => void remove()}
/>

<AddServerSheet
  bind:open={addAgainOpen}
  prefill={server}
  kind="suwayomi"
  onadded={(s) => 'serverId' in s && (server = s)}
/>

<style>
  .bar {
    display: flex;
  }
  .banner {
    display: flex;
    align-items: center;
    gap: 12px;
    padding: 10px 14px;
    border-radius: var(--radius-md);
    background: color-mix(in srgb, var(--color-warning, #ff9500) 14%, transparent);
    font-size: 13px;
    max-width: 860px;
  }
  .banner span {
    flex: 1;
  }
  .toolbar {
    display: flex;
    align-items: center;
    gap: 8px;
    max-width: 860px;
  }
  .search {
    flex: 1;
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
    max-width: 860px;
    background: var(--color-card);
    border-radius: var(--radius-lg);
    box-shadow: 0 0 0 0.5px var(--color-hairline);
    overflow: hidden;
  }
  .row {
    display: flex;
    align-items: center;
    gap: 12px;
    padding: 10px 14px;
    min-height: 52px;
    color: var(--color-text);
  }
  .row + .row {
    border-top: 0.5px solid var(--color-hairline);
  }
  .main {
    display: flex;
    flex-direction: column;
    flex: 1;
    min-width: 0;
  }
  .btn {
    all: unset;
    display: flex;
    flex-direction: row;
    align-items: center;
    gap: 12px;
    flex: 1;
    min-width: 0;
    cursor: pointer;
  }
  .btn:hover .name {
    color: var(--mode-accent);
  }
  .text {
    display: flex;
    flex-direction: column;
    min-width: 0;
  }
  .name {
    font-weight: 600;
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
  }
  .sub {
    font-size: 12px;
    color: var(--color-text-2);
  }
  .tag {
    margin-left: 4px;
    padding: 1px 6px;
    border-radius: 6px;
    background: var(--color-fill);
    color: var(--color-text-2);
    font-size: 11px;
    font-weight: 600;
  }
  .tag.warn {
    color: #ff9500;
  }
  .foot {
    font-size: 12px;
    color: var(--color-text-3);
    max-width: 860px;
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
</style>
