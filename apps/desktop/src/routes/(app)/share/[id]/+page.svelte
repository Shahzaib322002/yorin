<script lang="ts">
  import { goto } from '$app/navigation';
  import { page } from '$app/state';
  import { errorText } from '$lib/api';
  import EmptyState from '$lib/ds/components/EmptyState.svelte';
  import Icon from '$lib/ds/components/Icon.svelte';
  import IconButton from '$lib/ds/components/IconButton.svelte';
  import SearchField from '$lib/ds/components/SearchField.svelte';
  import Skeleton from '$lib/ds/components/Skeleton.svelte';
  import Page from '$lib/components/Page.svelte';
  import { mediaHref, watchHref } from '$lib/media/format';
  import { serverHealth } from '$lib/media/server-health.svelte';
  import { mediaApi } from '$lib/media';
  import {
    crumbs,
    filterEntries,
    shareHref,
    shareLine,
    sharesApi,
    type MediaShare,
    type MediaShareEntry,
  } from '$lib/media/shares';
  import { formatSize } from '$lib/media/streams';
  import { ui } from '$lib/stores/ui.svelte';

  /**
   * A shared folder (WebDAV): the current folder's folders, then its video files, with a breadcrumb and a search
   * of this folder. A video plays in the normal player and lands in Continue watching as its own title.
   */
  const sourceId = $derived(page.params.id ?? '');
  const path = $derived(page.url.searchParams.get('path') || '/');
  let share = $state<MediaShare | null>(null);
  let entries = $state<MediaShareEntry[] | null>(null);
  let error = $state<string | null>(null);
  let query = $state('');
  let busy = $state<string | null>(null);

  $effect(() => {
    const id = sourceId;
    void sharesApi.list().then((list) => (share = list.find((s) => s.sourceId === id) ?? null));
  });

  $effect(() => {
    const id = sourceId;
    const at = path;
    entries = null;
    error = null;
    query = '';
    let gone = false;
    sharesApi
      .folder(id, at)
      .then((list) => {
        serverHealth.report(id, true);
        if (!gone) entries = list;
      })
      .catch((e) => {
        serverHealth.failed(id, e);
        if (!gone) error = errorText(e);
      });
    return () => {
      gone = true;
    };
  });

  const shown = $derived(entries ? filterEntries(entries, query) : null);
  const trail = $derived(crumbs(path));

  /** Stores the file as a title (once), fills its one episode and returns the title's id. */
  async function titleOf(e: MediaShareEntry): Promise<number> {
    const provider = share?.provider ?? `share:${sourceId}`;
    const id =
      e.mediaId ??
      (await mediaApi.open({ provider, url: e.path, title: e.title, kind: 'movie', thumbnailUrl: null }));
    e.mediaId = id;
    return id;
  }

  async function play(e: MediaShareEntry) {
    if (busy) return;
    busy = e.path;
    try {
      const id = await titleOf(e);
      await mediaApi.refresh(id);
      const [episode] = await mediaApi.episodes(id);
      if (!episode) throw new Error('This file has nothing to play');
      await goto(watchHref(episode.id));
    } catch (err) {
      ui.toast({ title: "Couldn't play this file", detail: errorText(err), tone: 'danger' });
    } finally {
      busy = null;
    }
  }

  async function details(e: MediaShareEntry) {
    try {
      await goto(mediaHref('movie', await titleOf(e)));
    } catch (err) {
      ui.toast({ title: "Couldn't open this file", detail: errorText(err), tone: 'danger' });
    }
  }

  const fileLine = (e: MediaShareEntry) =>
    [e.name, formatSize(e.size), e.subtitles ? `${e.subtitles} subtitle${e.subtitles > 1 ? 's' : ''}` : null]
      .filter(Boolean)
      .join(' · ');
</script>

<Page
  title={path === '/' ? (share?.name ?? 'Shared folder') : (trail[trail.length - 1]?.name ?? '')}
  eyebrow={share?.kindName ?? 'Shared folder'}
  subtitle={share ? shareLine(share) : undefined}
  width="wide"
>
  <nav class="trail" aria-label="Folders">
    {#each trail as c, i (c.path)}
      {#if i > 0}<Icon name="forward" size={12} />{/if}
      {#if i === trail.length - 1}
        <span class="here">{i === 0 ? (share?.name ?? c.name) : c.name}</span>
      {:else}
        <a href={shareHref({ sourceId }, c.path)}>{i === 0 ? (share?.name ?? c.name) : c.name}</a>
      {/if}
    {/each}
  </nav>

  <div class="field">
    <SearchField bind:value={query} placeholder="Search this folder" />
  </div>

  {#if error}
    <EmptyState icon="alert" title="Couldn't open this folder" message={error} />
  {:else if !shown}
    <div class="list">
      {#each Array.from({ length: 6 }, (_, k) => k) as k (k)}<div class="row">
          <Skeleton width="45%" />
        </div>{/each}
    </div>
  {:else if !shown.length}
    {#if query.trim()}
      <EmptyState
        icon="search"
        title="Nothing found"
        message="This folder has nothing called “{query.trim()}”."
      />
    {:else}
      <EmptyState icon="folder" title="No videos here" message="This folder has no folders or video files." />
    {/if}
  {:else}
    <div class="list">
      {#each shown as e (e.path)}
        {#if e.folder}
          <a class="row link" href={shareHref({ sourceId }, e.path)}>
            <span class="ic"><Icon name="folder" size={18} /></span>
            <span class="main"><span class="name">{e.name}</span></span>
            <Icon name="forward" size={14} />
          </a>
        {:else}
          <div class="row">
            <button class="main btn" onclick={() => void play(e)} disabled={busy !== null}>
              <span class="ic"><Icon name={busy === e.path ? 'refresh' : 'play'} size={18} /></span>
              <span class="text">
                <span class="name">{e.title}</span>
                <span class="sub">{fileLine(e)}</span>
              </span>
            </button>
            <IconButton icon="info" label="Details" onclick={() => void details(e)} />
          </div>
        {/if}
      {/each}
    </div>
  {/if}
  <p class="foot">
    Videos play straight from the share and land in Continue watching. Yorin talks only to the shares you add;
    the password stays in the system keychain.
  </p>
</Page>

<style>
  .trail {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    gap: 6px;
    font-size: 13px;
    color: var(--color-text-2);
  }
  .trail a {
    color: inherit;
  }
  .trail a:hover {
    color: var(--color-text);
  }
  .here {
    color: var(--color-text);
    font-weight: 600;
  }
  .field {
    max-width: 520px;
  }
  .list {
    display: flex;
    flex-direction: column;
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
    min-height: 48px;
    color: var(--color-text);
    text-decoration: none;
  }
  .row + .row {
    border-top: 0.5px solid var(--color-hairline);
  }
  .row.link:hover,
  .btn:hover {
    background: var(--color-fill);
  }
  .main {
    display: flex;
    align-items: center;
    gap: 12px;
    flex: 1;
    min-width: 0;
  }
  .btn {
    all: unset;
    display: flex;
    align-items: center;
    gap: 12px;
    flex: 1;
    min-width: 0;
    cursor: pointer;
    border-radius: var(--radius-md);
    margin: -6px;
    padding: 6px;
  }
  .btn:disabled {
    cursor: progress;
  }
  .ic {
    display: grid;
    place-items: center;
    width: 32px;
    height: 32px;
    border-radius: var(--radius-md);
    background: var(--color-fill);
    color: var(--color-text-2);
    flex: none;
  }
  .text {
    display: flex;
    flex-direction: column;
    min-width: 0;
  }
  .name {
    font-weight: 500;
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
  }
  .sub {
    font-size: 12px;
    color: var(--color-text-2);
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
  }
  .foot {
    font-size: 12px;
    color: var(--color-text-3);
  }
</style>
