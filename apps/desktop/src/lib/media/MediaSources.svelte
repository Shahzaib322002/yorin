<script lang="ts">
  import { page } from '$app/state';
  import { errorText } from '$lib/api';
  import Button from '$lib/ds/components/Button.svelte';
  import EmptyState from '$lib/ds/components/EmptyState.svelte';
  import Icon from '$lib/ds/components/Icon.svelte';
  import IconButton from '$lib/ds/components/IconButton.svelte';
  import Segmented from '$lib/ds/components/Segmented.svelte';
  import Sheet from '$lib/ds/components/Sheet.svelte';
  import Skeleton from '$lib/ds/components/Skeleton.svelte';
  import Toggle from '$lib/ds/components/Toggle.svelte';
  import FindRepositories from '$lib/components/FindRepositories.svelte';
  import Page from '$lib/components/Page.svelte';
  import ConfirmSheet from '$lib/manga/ConfirmSheet.svelte';
  import SourceIcon from '$lib/manga/SourceIcon.svelte';
  import { langName } from '$lib/manga/format';
  import { modeInfo } from '$lib/nav';
  import { settings } from '$lib/settings/settings.svelte';
  import { ui } from '$lib/stores/ui.svelte';
  import { mediaApi } from './index';
  import type { MediaExtension, MediaRepo, MediaSourceSettings, StremioAddon, StremioPreview } from './types';

  /**
   * Sources for Anime and Movies & TV: media sources (JS, mediaApi 1) with install / update / settings, Stremio
   * add-ons (order = stream order, add by link with a preview, Built in, "Needs setting up again") and media
   * repos.
   */
  type Tab = 'sources' | 'addons' | 'repos';
  const initial = page.url.searchParams.get('tab');
  let tab = $state<Tab>(
    initial === 'addons' || initial === 'repos' || initial === 'sources'
      ? initial
      : settings.value.mode === 'movies'
        ? 'addons'
        : 'sources',
  );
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

  // Repos
  let repoUrl = $state('');
  let repoError = $state<string | null>(null);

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

  $effect(() => {
    void loadExts();
    void loadAddons();
    void loadRepos();
  });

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

  // Anime › Sources › Add-ons: add-ons that take anime ids, with "Use for anime" (docs/stremio-anime.md).
  const animeAddons = $derived(
    settings.value.mode === 'anime' ? (addons ?? []).filter((a) => a.anime !== 'none') : [],
  );

  async function toggleAnime(a: StremioAddon, on: boolean) {
    addons = addons?.map((x) => (x.key === a.key ? { ...x, useForAnime: on } : x)) ?? null;
    await mediaApi.setAddonAnime(a.key, on);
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

  async function addRepo() {
    repoError = null;
    try {
      await mediaApi.addRepo(repoUrl.trim());
      repoUrl = '';
      await Promise.all([loadRepos(), loadExts()]);
    } catch (e) {
      repoError = errorText(e);
    }
  }
</script>

<Page title="Sources" eyebrow={info.label}>
  {#snippet actions()}
    <Segmented
      label="Section"
      bind:value={tab}
      options={[
        { value: 'sources', label: updates ? `Sources · ${updates}` : 'Sources' },
        { value: 'addons', label: 'Add-ons' },
        { value: 'repos', label: 'Repos' },
      ]}
    />
    {#if tab === 'sources'}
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
    {/if}
  {/snippet}

  {#if tab === 'sources'}
    {#if error}
      <EmptyState icon="alert" title="Couldn't load the sources" message={error} />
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
        <EmptyState
          icon="puzzle"
          title="No media sources yet"
          message="Add a media repository under Repos to see its sources."
        />
      {/if}
    {/if}
    {#if animeAddons.length}
      <section class="sec">
        <h2 class="t-overline">Add-ons</h2>
        <div class="list">
          {#each animeAddons as a (a.key)}
            <div class="row">
              <SourceIcon src={a.logo} name={a.name} />
              <span class="main">
                <span class="name">
                  {a.name}
                  {#if a.returnsTorrents}<span
                      class="tag"
                      title="Torrent results are listed only with torrent streaming on (Settings › Anime, Movies & TV)"
                    >
                      Torrents
                    </span>{/if}
                </span>
                <span class="sub" class:warnText={a.needsSetup}>
                  {a.needsSetup
                    ? 'Needs setting up again'
                    : !a.enabled
                      ? 'Off in Add-ons'
                      : `${a.anime === 'kitsu' ? 'Kitsu ids' : 'IMDb ids only'} · ${a.host}`}
                </span>
              </span>
              <Toggle
                label="Use for anime"
                checked={a.useForAnime}
                disabled={a.needsSetup || !a.enabled}
                onchange={(v) => void toggleAnime(a, v)}
              />
            </div>
          {/each}
        </div>
        <p class="foot">
          Streams from these add-ons are listed next to the anime sources. Add, remove and order add-ons in
          the Add-ons tab.
        </p>
      </section>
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
      {#if repoError}<p class="err">{repoError}</p>{/if}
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

<ConfirmSheet
  bind:open={removeOpen}
  title="Remove {removeTarget?.name ?? 'add-on'}?"
  message="Titles in your library stay."
  confirm="Remove add-on"
  onconfirm={() => removeTarget && void mediaApi.removeAddon(removeTarget.key).then(loadAddons)}
/>

<style>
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
</style>
