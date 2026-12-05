<script lang="ts">
  import { untrack } from 'svelte';
  import { goto, replaceState } from '$app/navigation';
  import { page } from '$app/state';
  import { api, errorText } from '$lib/api';
  import type { ExtensionInfo, Repo, SourceInfo } from '$lib/api/types';
  import Button from '$lib/ds/components/Button.svelte';
  import EmptyState from '$lib/ds/components/EmptyState.svelte';
  import Icon from '$lib/ds/components/Icon.svelte';
  import IconButton from '$lib/ds/components/IconButton.svelte';
  import SearchField from '$lib/ds/components/SearchField.svelte';
  import Segmented from '$lib/ds/components/Segmented.svelte';
  import Skeleton from '$lib/ds/components/Skeleton.svelte';
  import { tooltip } from '$lib/ds/components/tooltip.svelte';
  import { contextMenu } from '$lib/ds/components/contextmenu.svelte';
  import FindRepositories from '$lib/components/FindRepositories.svelte';
  import { explainRepoFailure, repoLinkKind, repoLinkMessage, type RepoLinkKind } from '$lib/repoLink';
  import Page from '$lib/components/Page.svelte';
  import { langName, shortDate } from '$lib/manga/format';
  import { openMenu } from '$lib/manga/menu';
  import SourceIcon from '$lib/manga/SourceIcon.svelte';
  import { sources as sourcesStore } from '$lib/manga/stores.svelte';
  import { ui } from '$lib/stores/ui.svelte';
  import AddServerSheet from '$lib/media/AddServerSheet.svelte';
  import {
    openLink,
    SUWAYOMI_GUIDE,
    SUWAYOMI_WHY,
    suwayomiApi,
    suwayomiHref,
    suwayomiLine,
    type SuwayomiServer,
  } from '$lib/media/suwayomi';

  /**
   * Sources · Extensions · Repos (plan §1.2: under Library). Sources on a Suwayomi server (Android extensions,
   * docs/SUWAYOMI.md) are listed per server as "Suwayomi · <server>", with the servers and Add server below.
   */
  type Tab = 'sources' | 'extensions' | 'repos';
  const initial = page.url.searchParams.get('tab');
  let tab = $state<Tab>(initial === 'extensions' || initial === 'repos' ? initial : 'sources');

  let srcs = $state<SourceInfo[] | null>(null);
  let exts = $state<ExtensionInfo[] | null>(null);
  let repos = $state<Repo[] | null>(null);
  let extQuery = $state('');
  let busy = $state<Record<string, boolean>>({});
  let refreshing = $state(false);
  let loadError = $state<string | null>(null);

  let repoUrl = $state('');
  let repoError = $state<string | null>(null);
  let repoErrorKind = $state<RepoLinkKind | null>(null);
  let addingRepo = $state(false);
  let repoInput = $state<HTMLInputElement>();

  async function loadSources() {
    srcs = await sourcesStore.load();
  }
  async function loadExts(refresh = false) {
    try {
      exts = await api.extensions(refresh);
      loadError = null;
    } catch (e) {
      loadError = errorText(e);
    }
  }
  async function loadRepos() {
    repos = await api.repos();
  }

  let suwayomi = $state<SuwayomiServer[] | null>(null);
  let addServerOpen = $state(false);
  const loadSuwayomi = async () => (suwayomi = await suwayomiApi.list().catch(() => []));

  $effect(() => {
    void loadSources();
    void loadExts();
    void loadRepos();
    void loadSuwayomi();
  });

  // The palette can navigate here with another ?tab= while the page is open.
  $effect(() => {
    const t = page.url.searchParams.get('tab');
    if ((t === 'sources' || t === 'extensions' || t === 'repos') && t !== untrack(() => tab)) tab = t;
  });

  $effect(() => {
    const url = new URL(page.url.href);
    if (url.searchParams.get('tab') !== tab) {
      url.searchParams.set('tab', tab);
      url.searchParams.delete('add');
      void replaceState(url, {});
    }
  });

  $effect(() => {
    if (tab === 'repos' && page.url.searchParams.has('add')) queueMicrotask(() => repoInput?.focus());
  });

  // Sources grouped by language; Local first.
  const groups = $derived.by(() => {
    const list = (srcs ?? []).filter((s) => !s.isLocal && !s.serverId);
    const by: Record<string, SourceInfo[]> = {};
    for (const s of list) (by[s.lang] ??= []).push(s);
    return Object.entries(by)
      .map(([lang, items]) => ({ lang, items: items.sort((a, b) => a.name.localeCompare(b.name)) }))
      .sort((a, b) =>
        a.lang === 'en' ? -1 : b.lang === 'en' ? 1 : langName(a.lang).localeCompare(langName(b.lang)),
      );
  });
  const local = $derived((srcs ?? []).find((s) => s.isLocal));
  // Suwayomi sources, one group per server.
  const serverGroups = $derived.by(() => {
    const by: Record<string, { name: string; items: SourceInfo[] }> = {};
    for (const s of srcs ?? []) {
      if (!s.serverId) continue;
      (by[s.serverId] ??= { name: s.serverName ?? 'Suwayomi', items: [] }).items.push(s);
    }
    return Object.entries(by).map(([id, g]) => ({ id, ...g }));
  });

  const shownExts = $derived(
    (exts ?? []).filter(
      (e) =>
        !extQuery.trim() ||
        e.name.toLowerCase().includes(extQuery.trim().toLowerCase()) ||
        langName(e.lang).toLowerCase().includes(extQuery.trim().toLowerCase()),
    ),
  );
  const updatable = $derived(shownExts.filter((e) => e.installed && e.hasUpdate));
  const installed = $derived(shownExts.filter((e) => e.installed && !e.hasUpdate));
  const available = $derived(shownExts.filter((e) => !e.installed));
  const updateCount = $derived((exts ?? []).filter((e) => e.hasUpdate).length);

  async function install(e: ExtensionInfo, verb: 'Installed' | 'Updated') {
    busy = { ...busy, [e.pkg]: true };
    try {
      await api.installExtension(e.pkg, e.repoUrl);
      ui.toast({ title: `${verb} ${e.name}`, tone: 'success' });
      await Promise.all([loadExts(), loadSources()]);
    } catch (err) {
      ui.toast({ title: `Could not install ${e.name}`, detail: errorText(err), tone: 'danger' });
    } finally {
      busy = { ...busy, [e.pkg]: false };
    }
  }

  async function uninstall(e: ExtensionInfo) {
    busy = { ...busy, [e.pkg]: true };
    try {
      await api.uninstallExtension(e.pkg);
      ui.toast({
        title: `Removed ${e.name}`,
        detail: 'Titles from it stay in your library.',
        action: { label: 'Undo', run: () => void install(e, 'Installed') },
      });
      await Promise.all([loadExts(), loadSources()]);
    } catch (err) {
      ui.toast({ title: `Could not remove ${e.name}`, detail: errorText(err), tone: 'danger' });
    } finally {
      busy = { ...busy, [e.pkg]: false };
    }
  }

  async function updateAll() {
    for (const e of (exts ?? []).filter((x) => x.hasUpdate)) await install(e, 'Updated');
  }

  /** A repo URL must be http(s) and point at a JSON index. */
  function validateRepo(url: string): string | null {
    const v = url.trim();
    if (!v) return 'Paste the address of a repo’s index.json.';
    let u: URL;
    try {
      u = new URL(v);
    } catch {
      return 'That doesn’t look like a web address.';
    }
    if (u.protocol !== 'https:' && u.protocol !== 'http:') return 'Repo addresses start with https://.';
    const known = repoLinkKind(v);
    if (known) {
      repoErrorKind = known;
      return repoLinkMessage(known, 'manga');
    }
    if (!/\.json$/i.test(u.pathname)) return 'Point at the repo’s index file (ending in .json).';
    if ((repos ?? []).some((r) => r.url === v)) return 'This repo is already added.';
    return null;
  }

  async function addRepo(url: string) {
    repoErrorKind = null;
    repoError = validateRepo(url);
    if (repoError) return;
    addingRepo = true;
    try {
      const r = await api.addRepo(url.trim());
      repoUrl = '';
      ui.toast({
        title: `Added ${r.name}`,
        detail: `${r.extensionCount} extensions available`,
        tone: 'success',
      });
      await Promise.all([loadRepos(), loadExts(true)]);
    } catch (e) {
      ({ kind: repoErrorKind, text: repoError } = explainRepoFailure(url, 'manga', e));
    } finally {
      addingRepo = false;
    }
  }

  async function removeRepo(r: Repo) {
    try {
      await api.removeRepo(r.url);
      ui.toast({
        title: `Removed ${r.name}`,
        detail: 'Installed extensions stay installed.',
        action: {
          label: 'Undo',
          run: () => void api.addRepo(r.url).then(() => Promise.all([loadRepos(), loadExts()])),
        },
      });
      await Promise.all([loadRepos(), loadExts()]);
    } catch (e) {
      ui.toast({ title: 'Could not remove the repo', detail: errorText(e), tone: 'danger' });
    }
  }
</script>

{#snippet extRow(e: ExtensionInfo)}
  <div
    class="row"
    use:contextMenu={e.installed
      ? [
          { label: 'Uninstall', icon: 'trash', danger: true, run: () => void uninstall(e) },
          { label: 'Copy package name', icon: 'copy', run: () => void navigator.clipboard?.writeText(e.pkg) },
        ]
      : [{ label: 'Install', icon: 'download', run: () => void install(e, 'Installed') }]}
  >
    <SourceIcon src={e.iconUrl} name={e.name} />
    <span class="main">
      <span class="name">
        {e.name}
        {#if e.nsfw}<span class="tag nsfw">18+</span>{/if}
        {#if e.broken}
          <span class="tag warn" use:tooltip={{ text: e.broken }}>
            <Icon name="alert" size={11} stroke={2.4} /> Unverified
          </span>
        {/if}
      </span>
      <span class="sub">
        {langName(e.lang)} · {e.hasUpdate ? `v${e.versionName} available` : `v${e.versionName}`}
        {#if e.sources.length > 1}· {e.sources.length} sources{/if}
      </span>
    </span>
    {#if e.broken}
      <Button size="sm" variant="secondary" loading={busy[e.pkg]} onclick={() => install(e, 'Installed')}>
        Reinstall
      </Button>
    {:else if e.hasUpdate}
      <Button size="sm" variant="primary" loading={busy[e.pkg]} onclick={() => install(e, 'Updated')}>
        Update
      </Button>
    {:else if !e.installed}
      <Button size="sm" variant="secondary" loading={busy[e.pkg]} onclick={() => install(e, 'Installed')}>
        Install
      </Button>
    {/if}
    {#if e.installed}
      <IconButton
        icon="more"
        label="More"
        onclick={(ev) =>
          openMenu(ev, [
            { label: 'Uninstall', icon: 'trash', danger: true, run: () => void uninstall(e) },
            {
              label: 'Copy package name',
              icon: 'copy',
              run: () => void navigator.clipboard?.writeText(e.pkg),
            },
          ])}
      />
    {/if}
  </div>
{/snippet}

<Page title="Sources" eyebrow="Manga">
  {#snippet actions()}
    <Segmented
      label="Section"
      bind:value={tab}
      options={[
        { value: 'sources', label: 'Sources' },
        { value: 'extensions', label: updateCount ? `Extensions · ${updateCount}` : 'Extensions' },
        { value: 'repos', label: 'Repos' },
      ]}
    />
  {/snippet}

  {#if tab === 'sources'}
    {#if !srcs}
      <div class="list">
        {#each [0, 1, 2, 3] as i (i)}<div class="row"><Skeleton width="60%" /></div>{/each}
      </div>
    {:else}
      <div class="groups">
        {#if local}
          <section>
            <div class="list">
              <a class="row link" href="/sources/{local.id}">
                <SourceIcon src={null} name="Local" local />
                <span class="main">
                  <span class="name">Local</span>
                  <span class="sub">Comics on this computer: .cbz, .zip and folders</span>
                </span>
                <Icon name="forward" size={16} class="chev" />
              </a>
            </div>
          </section>
        {/if}
        <!-- Sources on your Suwayomi servers, one group per server, browsed and searched like any other. -->
        {#each serverGroups as g (g.id)}
          <section>
            <h2 class="t-overline">{g.name} · Suwayomi</h2>
            <div class="list">
              {#each g.items as s (s.id)}
                <a class="row link" href="/sources/{s.id}">
                  <SourceIcon src={s.iconUrl} name={s.name} />
                  <span class="main">
                    <span class="name">
                      {s.name}
                      {#if s.nsfw}<span class="tag nsfw">18+</span>{/if}
                      <span class="tag srv">{g.name}</span>
                    </span>
                    <span class="sub">{langName(s.lang)} · on your Suwayomi server</span>
                  </span>
                  {#if s.supportsLatest}
                    <Button
                      size="sm"
                      variant="ghost"
                      onclick={(e) => {
                        e.preventDefault();
                        void goto(`/sources/${s.id}?list=latest`);
                      }}
                    >
                      Latest
                    </Button>
                  {/if}
                  <Icon name="forward" size={16} class="chev" />
                </a>
              {/each}
            </div>
          </section>
        {/each}
        {#each groups as g (g.lang)}
          <section>
            <h2 class="t-overline">{langName(g.lang)}</h2>
            <div class="list">
              {#each g.items as s (s.id)}
                <a class="row link" href="/sources/{s.id}">
                  <SourceIcon src={s.iconUrl} name={s.name} />
                  <span class="main">
                    <span class="name">
                      {s.name}
                      {#if s.nsfw}<span class="tag nsfw">18+</span>{/if}
                    </span>
                    <span class="sub">{s.baseUrl.replace(/^https?:\/\//, '')}</span>
                  </span>
                  {#if s.supportsLatest}
                    <Button
                      size="sm"
                      variant="ghost"
                      onclick={(e) => {
                        e.preventDefault();
                        void goto(`/sources/${s.id}?list=latest`);
                      }}
                    >
                      Latest
                    </Button>
                  {/if}
                  <Icon name="forward" size={16} class="chev" />
                </a>
              {/each}
            </div>
          </section>
        {:else}
          {#if !serverGroups.length}
            <EmptyState
              icon="puzzle"
              title="No sources yet"
              message="Sources come from extensions. Add a repo, then install the ones you want."
            >
              {#snippet actions()}
                <Button variant="primary" icon="plus" onclick={() => (tab = 'extensions')}>
                  Get extensions
                </Button>
              {/snippet}
            </EmptyState>
          {/if}
        {/each}
        <section>
          <h2 class="t-overline">Suwayomi servers</h2>
          <div class="list">
            {#each suwayomi ?? [] as sv (sv.serverId)}
              <a class="row link" href={suwayomiHref(sv)}>
                <SourceIcon src={null} name={sv.name} />
                <span class="main">
                  <span class="name">{sv.name}</span>
                  <span class="sub">{suwayomiLine(sv)}</span>
                </span>
                <Icon name="forward" size={16} class="chev" />
              </a>
            {/each}
            <button type="button" class="row link addrow" onclick={() => (addServerOpen = true)}>
              <span class="repo-ic"><Icon name="plus" size={18} /></span>
              <span class="main">
                <span class="name">Connect a Suwayomi server</span>
                <span class="sub">Use Android extensions: their sources show up here like any other</span>
              </span>
              <Icon name="forward" size={16} class="chev" />
            </button>
          </div>
          <p class="note">
            {SUWAYOMI_WHY}
            <button type="button" class="guide" onclick={() => void openLink(SUWAYOMI_GUIDE)}>
              How to set it up
            </button>
          </p>
        </section>
      </div>
    {/if}
  {:else if tab === 'extensions'}
    <div class="toolbar">
      <div class="search"><SearchField bind:value={extQuery} placeholder="Find an extension" /></div>
      {#if updateCount > 1}
        <Button variant="secondary" icon="download" onclick={updateAll}>Update all</Button>
      {/if}
      <IconButton
        icon="refresh"
        label="Check repos for updates"
        disabled={refreshing}
        onclick={async () => {
          refreshing = true;
          await loadExts(true);
          refreshing = false;
        }}
      />
    </div>
    {#if loadError}
      <EmptyState icon="alert" title="Couldn't load extensions" message={loadError}>
        {#snippet actions()}<Button variant="primary" onclick={() => loadExts(true)}>
            Try again
          </Button>{/snippet}
      </EmptyState>
    {:else if !exts}
      <div class="list">
        {#each [0, 1, 2, 3, 4] as i (i)}<div class="row"><Skeleton width="50%" /></div>{/each}
      </div>
    {:else}
      <div class="groups">
        {#if suwayomi?.length && !extQuery.trim()}
          <section>
            <h2 class="t-overline">On your Suwayomi servers</h2>
            <div class="list">
              {#each suwayomi as sv (sv.serverId)}
                <a class="row link" href={suwayomiHref(sv)}>
                  <SourceIcon src={null} name={sv.name} />
                  <span class="main">
                    <span class="name">{sv.name} <span class="tag srv">Suwayomi</span></span>
                    <span class="sub">
                      {sv.sources.length}
                      {sv.sources.length === 1 ? 'source' : 'sources'} · install and update its Android extensions
                    </span>
                  </span>
                  <Icon name="forward" size={16} class="chev" />
                </a>
              {/each}
            </div>
          </section>
        {/if}
        {#if updatable.length}
          <section>
            <h2 class="t-overline">Updates</h2>
            <div class="list">
              {#each updatable as e (e.pkg)}{@render extRow(e)}{/each}
            </div>
          </section>
        {/if}
        {#if installed.length}
          <section>
            <h2 class="t-overline">Installed</h2>
            <div class="list">
              {#each installed as e (e.pkg)}{@render extRow(e)}{/each}
            </div>
          </section>
        {/if}
        {#if available.length}
          <section>
            <h2 class="t-overline">Available</h2>
            <div class="list">
              {#each available as e (e.pkg)}{@render extRow(e)}{/each}
            </div>
          </section>
        {/if}
        {#if !shownExts.length}
          <EmptyState
            icon="puzzle"
            title={extQuery ? `Nothing matches “${extQuery}”` : 'No extensions'}
            message={extQuery
              ? 'Try a shorter name or a language.'
              : 'Add a repo to see what you can install.'}
          >
            {#snippet actions()}
              {#if !extQuery}<Button variant="primary" onclick={() => (tab = 'repos')}>
                  Add a repo
                </Button>{/if}
            {/snippet}
          </EmptyState>
        {/if}
      </div>
    {/if}
  {:else}
    <div class="repos">
      <form
        class="add"
        onsubmit={(e) => {
          e.preventDefault();
          void addRepo(repoUrl);
        }}
      >
        <div class="field" class:bad={repoError}>
          <Icon name="link" size={16} />
          <input
            bind:this={repoInput}
            bind:value={repoUrl}
            type="url"
            placeholder="https://…/index.json"
            aria-label="Repo address"
            aria-invalid={!!repoError}
            oninput={() => (repoError = null)}
          />
        </div>
        <Button variant="primary" type="submit" loading={addingRepo} disabled={!repoUrl.trim()}>
          Add repo
        </Button>
      </form>
      {#if repoError}
        <p class="err" role="alert">
          {repoError}
          {#if repoErrorKind === 'mihon'}
            <button type="button" class="guide" onclick={() => void openLink(SUWAYOMI_GUIDE)}>
              How to set it up
            </button>
          {/if}
        </p>
      {/if}
      <details class="what">
        <summary>What can I add here?</summary>
        <ul>
          <li><span class="ok">✓</span> Yorin extension repositories (index.json)</li>
          <li><span class="ok">✓</span> Aidoku source lists (index.min.json)</li>
          <li>
            <span class="via">→</span> Mihon and Tachiyomi extension repositories run through a Suwayomi
            server.
            <button type="button" class="guide" onclick={() => (addServerOpen = true)}>
              Connect a Suwayomi server
            </button>
            ·
            <button type="button" class="guide" onclick={() => void openLink(SUWAYOMI_GUIDE)}>Guide</button>
          </li>
          <li><span class="no">✗</span> Aniyomi anime repositories work only in Yorin for Android.</li>
          <li>
            <span class="via">→</span> Stremio add-ons and Nuvio or SkyStream plugins go under Add-ons and Plugins
            in the anime and TV sources.
          </li>
        </ul>
      </details>
      <p class="t-footnote t-3">
        Yorin only installs extensions you choose, checks each script against the repo before it runs, and
        runs Aidoku sources in a sandbox.
      </p>

      {#if repos}
        {#if repos.length}
          <div class="list">
            {#each repos as r (r.url)}
              <div class="row">
                <span class="repo-ic"><Icon name="globe" size={18} /></span>
                <span class="main">
                  <span class="name">{r.name}</span>
                  <span class="sub" title={r.url}>{r.url.replace(/^https?:\/\//, '')}</span>
                </span>
                <span class="meta">{r.extensionCount} extensions · added {shortDate(r.addedAt)}</span>
                <IconButton icon="trash" label="Remove repo" onclick={() => removeRepo(r)} />
              </div>
            {/each}
          </div>
          <div class="find"><FindRepositories /></div>
        {:else}
          <EmptyState
            icon="globe"
            title="No repos yet"
            message="No extension repositories yet. Add one by pasting its URL."
          >
            {#snippet actions()}<FindRepositories />{/snippet}
          </EmptyState>
        {/if}
      {/if}
    </div>
  {/if}
</Page>

<AddServerSheet
  bind:open={addServerOpen}
  kind="suwayomi"
  onadded={() => void Promise.all([loadSuwayomi(), loadSources()])}
/>

<style>
  .what {
    font-size: 13px;
    color: var(--color-text-2);
    background: var(--color-card);
    border-radius: var(--radius-lg);
    box-shadow: 0 0 0 0.5px var(--color-hairline);
    padding: 10px 14px;
  }
  .what summary {
    cursor: pointer;
    font-weight: 600;
    color: var(--color-text);
  }
  .what ul {
    margin: 8px 0 2px;
    padding: 0;
    list-style: none;
    display: flex;
    flex-direction: column;
    gap: 5px;
  }
  .what .ok {
    color: var(--sys-green);
    font-weight: 700;
  }
  .what .no {
    color: var(--sys-red);
    font-weight: 700;
  }
  .what .via {
    color: var(--color-text-3);
    font-weight: 700;
  }
  .note {
    font-size: 12.5px;
    color: var(--color-text-2);
    margin: 8px 0;
  }
  .guide {
    padding: 0;
    border: none;
    background: none;
    color: var(--mode-accent, var(--color-accent));
    font: inherit;
    font-weight: 600;
    cursor: pointer;
  }
  .guide:hover {
    text-decoration: underline;
  }
  .groups {
    display: flex;
    flex-direction: column;
    gap: 24px;
    max-width: 920px;
  }
  section {
    display: flex;
    flex-direction: column;
    gap: 8px;
  }
  h2 {
    padding-left: 16px;
  }
  .list {
    display: flex;
    flex-direction: column;
    background: var(--color-card);
    border-radius: var(--radius-lg);
    box-shadow: 0 0 0 0.5px var(--color-hairline);
    overflow: hidden;
    max-width: 920px;
  }
  .row {
    display: flex;
    align-items: center;
    gap: 14px;
    min-height: 60px;
    padding: 10px 14px;
    border-bottom: 0.5px solid var(--color-separator);
  }
  .row:last-child {
    border-bottom: none;
  }
  .link {
    transition: background var(--dur-fast);
  }
  .link:hover {
    background: var(--color-hover);
  }
  .main {
    flex: 1;
    min-width: 0;
    display: flex;
    flex-direction: column;
  }
  .name {
    display: flex;
    align-items: center;
    gap: 7px;
    font-weight: 600;
  }
  .sub {
    font-size: 12.5px;
    color: var(--color-text-2);
    white-space: nowrap;
    overflow: hidden;
    text-overflow: ellipsis;
  }
  .row :global(.chev) {
    color: var(--color-text-3);
    flex: none;
  }
  .tag {
    display: inline-flex;
    align-items: center;
    gap: 3px;
    height: 18px;
    padding: 0 6px;
    border-radius: 5px;
    font-size: 10.5px;
    font-weight: 700;
    letter-spacing: 0.02em;
  }
  .nsfw {
    background: color-mix(in srgb, var(--sys-red) 16%, transparent);
    color: var(--sys-red);
  }
  .warn {
    background: color-mix(in srgb, var(--sys-orange) 18%, transparent);
    color: var(--sys-orange);
  }
  .srv {
    background: var(--color-fill);
    color: var(--color-text-2);
  }
  .addrow {
    width: 100%;
    border: none;
    background: none;
    font: inherit;
    color: inherit;
    text-align: left;
    cursor: pointer;
  }
  .addrow .repo-ic {
    color: var(--mode-accent, var(--color-accent));
  }
  .toolbar {
    display: flex;
    align-items: center;
    gap: 8px;
    max-width: 920px;
  }
  .search {
    flex: 1;
    max-width: 420px;
    margin-right: auto;
  }
  .repos {
    display: flex;
    flex-direction: column;
    gap: 14px;
    max-width: 920px;
  }
  .add {
    display: flex;
    gap: 10px;
  }
  .field {
    flex: 1;
    display: flex;
    align-items: center;
    gap: 10px;
    height: 40px;
    padding: 0 14px;
    border-radius: 11px;
    background: var(--color-fill);
    color: var(--color-text-2);
    transition: box-shadow var(--dur-fast);
  }
  .field:focus-within {
    box-shadow: 0 0 0 2px var(--color-focus);
  }
  .field.bad {
    box-shadow: 0 0 0 1.5px var(--color-danger);
  }
  .field input {
    flex: 1;
    border: none;
    background: none;
    font-size: 14px;
    color: var(--color-text);
  }
  .err {
    margin-top: -6px;
    font-size: 13px;
    color: var(--color-danger);
  }
  .repo-ic {
    width: 36px;
    height: 36px;
    border-radius: 10px;
    display: grid;
    place-items: center;
    background: var(--color-fill);
    color: var(--color-text-2);
    flex: none;
  }
  .meta {
    font-size: 12.5px;
    color: var(--color-text-3);
    white-space: nowrap;
  }
  .find {
    display: flex;
    justify-content: center;
    margin-top: 8px;
  }
</style>
