<script lang="ts">
  import { untrack } from 'svelte';
  import { goto } from '$app/navigation';
  import { api, errorText } from '$lib/api';
  import type { UpdateEntry } from '$lib/api/types';
  import Button from '$lib/ds/components/Button.svelte';
  import EmptyState from '$lib/ds/components/EmptyState.svelte';
  import Icon from '$lib/ds/components/Icon.svelte';
  import IconButton from '$lib/ds/components/IconButton.svelte';
  import ProgressBar from '$lib/ds/components/ProgressBar.svelte';
  import Skeleton from '$lib/ds/components/Skeleton.svelte';
  import { contextMenu } from '$lib/ds/components/contextmenu.svelte';
  import { gridNav } from '$lib/ds/components/gridnav';
  import Page from '$lib/components/Page.svelte';
  import Cover from '$lib/manga/Cover.svelte';
  import { groupByDay } from '$lib/manga/days';
  import { ago, clock, plural } from '$lib/manga/format';
  import { mangaHref, readerHref, updateJob } from '$lib/manga/stores.svelte';
  import { ui } from '$lib/stores/ui.svelte';
  import { libraryTitle } from '$lib/tracking/titles';

  /** New chapters from your library, grouped by day, with the library update and its progress. */
  const PAGE = 80;
  let rows = $state<UpdateEntry[] | null>(null);
  let more = $state(false);
  let loadingMore = $state(false);
  let error = $state<string | null>(null);
  let showErrors = $state(false);

  async function load() {
    try {
      const res = await api.updates(
        Math.max(
          PAGE,
          untrack(() => rows?.length ?? 0),
        ),
        0,
      );
      rows = res;
      more = res.length >= PAGE;
      error = null;
    } catch (e) {
      error = errorText(e);
    }
  }

  $effect(() => {
    void load();
    let off: (() => void) | undefined;
    let gone = false;
    void api.onLibraryChanged(() => void load()).then((u) => (gone ? u() : (off = u)));
    return () => {
      gone = true;
      off?.();
    };
  });

  async function loadMore() {
    if (!rows || loadingMore) return;
    loadingMore = true;
    try {
      const res = await api.updates(PAGE, rows.length);
      rows = [...rows, ...res];
      more = res.length === PAGE;
    } finally {
      loadingMore = false;
    }
  }

  async function setRead(u: UpdateEntry, read: boolean) {
    rows = rows?.map((r) => (r.chapterId === u.chapterId ? { ...r, read } : r)) ?? null;
    try {
      await api.setChaptersRead([u.chapterId], read);
    } catch (e) {
      ui.toast({ title: 'Could not save', detail: errorText(e), tone: 'danger' });
      void load();
    }
  }

  async function setBookmark(u: UpdateEntry, bookmark: boolean) {
    rows = rows?.map((r) => (r.chapterId === u.chapterId ? { ...r, bookmark } : r)) ?? null;
    await api.setChaptersBookmark([u.chapterId], bookmark).catch(() => void load());
  }

  async function markGroupRead(items: UpdateEntry[]) {
    const ids = items.filter((u) => !u.read).map((u) => u.chapterId);
    if (!ids.length) return;
    const set = new Set(ids);
    rows = rows?.map((r) => (set.has(r.chapterId) ? { ...r, read: true } : r)) ?? null;
    try {
      await api.setChaptersRead(ids, true);
      ui.toast({
        title: `Marked ${plural(ids.length, 'chapter')} read`,
        tone: 'success',
        action: { label: 'Undo', run: () => void api.setChaptersRead(ids, false) },
      });
    } catch (e) {
      ui.toast({ title: 'Could not save', detail: errorText(e), tone: 'danger' });
      void load();
    }
  }

  const groups = $derived(groupByDay(rows ?? [], (u) => u.dateFetch));
  const p = $derived(updateJob.progress);
  const running = $derived(!!p?.running);
</script>

<Page title="Updates" eyebrow="Manga" subtitle="New chapters from your library">
  {#snippet actions()}
    <!-- Like the phone, an update checks only the titles that are due (Settings › Library › Global update);
         "Update everything" is for when every title should be checked now. -->
    <Button
      variant="secondary"
      disabled={running}
      title="Check every title in the library, whatever the update settings say"
      onclick={() => void updateJob.start(null, true)}
    >
      Update everything
    </Button>
    <Button
      variant="primary"
      icon="refresh"
      loading={running}
      disabled={running}
      onclick={() => void updateJob.start()}
    >
      {running ? 'Updating…' : 'Update library'}
    </Button>
  {/snippet}

  {#if p && (p.running || p.finishedAt)}
    <div class="job" class:live={p.running}>
      {#if p.running}
        <div class="job-top">
          <span class="spin" aria-hidden="true"></span>
          <span class="job-text">
            <strong>Checking {p.done + 1 > p.total ? p.total : p.done + 1} of {p.total}</strong>
            <span class="t-2">{p.current ? libraryTitle(p.current, 'manga') : 'Starting…'}</span>
          </span>
          {#if p.newChapters}<span class="found tabular">{plural(p.newChapters, 'new chapter')}</span>{/if}
        </div>
        <ProgressBar value={p.total ? p.done / p.total : 0} height={4} />
      {:else if p.finishedAt}
        <div class="job-top">
          <span class="ok" class:warn={p.errors.length > 0}>
            <Icon name={p.errors.length ? 'alert' : 'check'} size={14} stroke={2.6} />
          </span>
          <span class="job-text">
            <strong>
              {p.newChapters ? `Found ${plural(p.newChapters, 'new chapter')}` : 'Everything is up to date'}
            </strong>
            <span class="t-2">
              Checked {plural(p.total, 'title')}{p.skipped ? ` · ${p.skipped} skipped` : ''} · {ago(
                p.finishedAt,
              ) === 'now'
                ? 'just now'
                : `${ago(p.finishedAt)} ago`}
            </span>
          </span>
          {#if p.errors.length}
            <Button
              size="sm"
              variant="ghost"
              trailingIcon="chevron-down"
              onclick={() => (showErrors = !showErrors)}
            >
              {plural(p.errors.length, 'problem')}
            </Button>
          {/if}
        </div>
      {/if}
      {#if p.errors.length && (showErrors || p.running)}
        <ul class="errors">
          {#each p.errors as e (e.mangaId)}
            <li>
              <a href={mangaHref(e.mangaId)}>{libraryTitle(e.title, 'manga')}</a>
              <span class="t-2">{e.message}</span>
            </li>
          {/each}
        </ul>
      {/if}
    </div>
  {/if}

  {#if error}
    <EmptyState icon="alert" title="Updates didn't load" message={error}>
      {#snippet actions()}<Button variant="primary" onclick={load}>Try again</Button>{/snippet}
    </EmptyState>
  {:else if !rows}
    <div class="groups">
      {#each [0, 1, 2, 3] as i (i)}<Skeleton height="58px" radius="14px" />{/each}
    </div>
  {:else if !rows.length}
    <EmptyState
      icon="updates"
      title="No new chapters"
      message="When titles in your library get new chapters, they show up here. Update the library to check now."
    />
  {:else}
    <div class="groups" use:gridNav>
      {#each groups as g (g.key)}
        <section>
          <div class="gh">
            <h2 class="t-overline">{g.label}</h2>
            {#if g.items.some((u) => !u.read)}
              <button type="button" class="link" onclick={() => markGroupRead(g.items)}>Mark all read</button>
            {/if}
          </div>
          <div class="list">
            {#each g.items as u (u.chapterId)}
              <div
                class="row"
                class:read={u.read}
                use:contextMenu={[
                  { label: 'Read', icon: 'manga', run: () => void goto(readerHref(u.mangaId, u.chapterId)) },
                  { label: 'Open title', icon: 'forward', run: () => void goto(mangaHref(u.mangaId)) },
                  { separator: true },
                  {
                    label: u.read ? 'Mark unread' : 'Mark read',
                    icon: 'check-circle',
                    run: () => void setRead(u, !u.read),
                  },
                  {
                    label: u.bookmark ? 'Remove bookmark' : 'Bookmark',
                    icon: 'bookmark',
                    run: () => void setBookmark(u, !u.bookmark),
                  },
                ]}
              >
                <a class="hit" href={mangaHref(u.mangaId)} data-grid-item>
                  <span class="thumb">
                    <Cover
                      src={u.thumbnailUrl}
                      seed={String(u.mangaId)}
                      title={libraryTitle(u.mangaTitle, 'manga')}
                    />
                  </span>
                  <span class="main">
                    <span class="name">{libraryTitle(u.mangaTitle, 'manga')}</span>
                    <span class="label">
                      {#if !u.read}<i class="dot"></i>{/if}{u.chapterName}{#if u.scanlator}<span class="sep">
                          ·
                        </span>{u.scanlator}{/if}{#if u.lastPageRead > 0 && !u.read}<span class="sep">
                          ·
                        </span>Page {u.lastPageRead + 1}{/if}
                    </span>
                  </span>
                </a>
                {#if u.bookmark}<span class="bm"><Icon name="bookmark" size={14} fill /></span>{/if}
                <span class="when tabular">{clock(u.dateFetch)}</span>
                <span class="acts">
                  <IconButton
                    icon={u.read ? 'circle-x' : 'check-circle'}
                    label={u.read ? 'Mark unread' : 'Mark read'}
                    size="sm"
                    onclick={() => setRead(u, !u.read)}
                  />
                </span>
                <IconButton
                  icon="manga"
                  label="Read"
                  variant="filled"
                  onclick={() => goto(readerHref(u.mangaId, u.chapterId))}
                />
              </div>
            {/each}
          </div>
        </section>
      {/each}
      {#if more}
        <div class="more">
          <Button variant="ghost" loading={loadingMore} onclick={loadMore}>Show older</Button>
        </div>
      {/if}
    </div>
  {/if}
</Page>

<style>
  .job {
    display: flex;
    flex-direction: column;
    gap: 12px;
    max-width: 920px;
    padding: 14px 16px;
    border-radius: var(--radius-lg);
    background: var(--color-card);
    box-shadow: 0 0 0 0.5px var(--color-hairline);
  }
  .job-top {
    display: flex;
    align-items: center;
    gap: 12px;
  }
  .job-text {
    flex: 1;
    min-width: 0;
    display: flex;
    flex-direction: column;
    font-size: 13px;
  }
  .job-text strong {
    font-size: 14px;
    font-weight: 600;
  }
  .job-text span {
    white-space: nowrap;
    overflow: hidden;
    text-overflow: ellipsis;
  }
  .spin {
    width: 20px;
    height: 20px;
    border-radius: 50%;
    border: 2.5px solid var(--color-fill-2);
    border-top-color: var(--mode-accent, var(--color-primary));
    animation: spin 0.9s linear infinite;
    flex: none;
  }
  @keyframes spin {
    to {
      transform: rotate(360deg);
    }
  }
  .found {
    font-size: 12.5px;
    font-weight: 600;
    color: var(--mode-accent, var(--color-accent-text));
  }
  .ok {
    width: 24px;
    height: 24px;
    border-radius: 50%;
    display: grid;
    place-items: center;
    background: color-mix(in srgb, var(--color-success) 18%, transparent);
    color: var(--color-success);
    flex: none;
  }
  .ok.warn {
    background: color-mix(in srgb, var(--sys-orange) 18%, transparent);
    color: var(--sys-orange);
  }
  .errors {
    list-style: none;
    margin: 0;
    padding: 10px 0 0;
    border-top: 0.5px solid var(--color-separator);
    display: flex;
    flex-direction: column;
    gap: 6px;
    font-size: 13px;
  }
  .errors li {
    display: flex;
    gap: 10px;
  }
  .errors a {
    font-weight: 600;
    flex: none;
  }
  .errors a:hover {
    text-decoration: underline;
  }
  .groups {
    display: flex;
    flex-direction: column;
    gap: 28px;
    max-width: 920px;
  }
  section {
    display: flex;
    flex-direction: column;
    gap: 8px;
  }
  .gh {
    display: flex;
    align-items: baseline;
    justify-content: space-between;
    padding: 0 4px;
  }
  .link {
    border: none;
    background: none;
    padding: 0;
    color: var(--color-accent-text);
    font-size: 12.5px;
    font-weight: 600;
  }
  .list {
    display: flex;
    flex-direction: column;
    gap: 2px;
  }
  .row {
    display: flex;
    align-items: center;
    gap: 14px;
    padding: 8px 12px 8px 8px;
    border-radius: 14px;
    transition: background var(--dur-fast);
  }
  .row:hover {
    background: var(--color-hover);
  }
  .hit {
    flex: 1;
    min-width: 0;
    display: flex;
    align-items: center;
    gap: 14px;
    border-radius: 10px;
  }
  .thumb {
    width: 42px;
    flex: none;
    --art-radius: 7px;
  }
  .main {
    flex: 1;
    min-width: 0;
    display: flex;
    flex-direction: column;
  }
  .name {
    font-weight: 600;
    white-space: nowrap;
    overflow: hidden;
    text-overflow: ellipsis;
  }
  .label {
    display: flex;
    align-items: center;
    font-size: 13px;
    color: var(--color-text-2);
    white-space: nowrap;
    overflow: hidden;
  }
  .dot {
    width: 7px;
    height: 7px;
    margin-right: 7px;
    border-radius: 50%;
    background: var(--mode-accent);
    flex: none;
  }
  .sep {
    margin: 0 5px;
    opacity: 0.6;
  }
  .read .name,
  .read .label {
    color: var(--color-text-3);
  }
  .bm {
    color: var(--mode-accent, var(--color-accent-text));
    display: grid;
  }
  .when {
    font-size: 12.5px;
    color: var(--color-text-3);
  }
  .acts {
    opacity: 0;
    transition: opacity var(--dur-fast);
  }
  .row:hover .acts,
  .row:focus-within .acts {
    opacity: 1;
  }
  .more {
    display: flex;
    justify-content: center;
  }
</style>
