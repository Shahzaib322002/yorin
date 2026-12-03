<script lang="ts">
  import { api, errorText } from '$lib/api';
  import type { BackupPreview, RestoreSummary } from '$lib/api/types';
  import Button from '$lib/ds/components/Button.svelte';
  import Icon from '$lib/ds/components/Icon.svelte';
  import Toggle from '$lib/ds/components/Toggle.svelte';
  import { plural } from './format';

  /**
   * Restore from a backup: read it, show what's inside with manga / media / settings switches, restore, then a
   * summary. Used in the restore sheet (file picker, drag and drop, palette) and inline in onboarding.
   */
  let {
    path,
    oncancel,
    ondone,
    onpick,
    compact = false,
  }: {
    path: string;
    oncancel: () => void;
    ondone: (summary: RestoreSummary | null) => void;
    /** Choose a different file (shown after an error). */
    onpick?: () => void;
    /** Three headline counts instead of six (onboarding). */
    compact?: boolean;
  } = $props();

  type Phase = 'loading' | 'preview' | 'restoring' | 'done' | 'error';
  let phase = $state<Phase>('loading');
  let preview = $state<BackupPreview | null>(null);
  let summary = $state<RestoreSummary | null>(null);
  let error = $state('');
  let manga = $state(true);
  let media = $state(true);
  let prefs = $state(false);

  const fileName = $derived(path.split(/[\\/]/).pop() ?? path);
  const from = $derived(
    !preview?.appId
      ? 'another app'
      : /yorin|shiori/i.test(preview.appId)
        ? 'Yorin'
        : /aniyomi/i.test(preview.appId)
          ? 'Aniyomi'
          : /mihon|tachiyomi/i.test(preview.appId)
            ? 'Mihon'
            : preview.appId,
  );

  $effect(() => {
    const p = path;
    phase = 'loading';
    preview = null;
    void api
      .previewBackup(p)
      .then((res) => {
        if (p !== path) return;
        preview = res;
        media = res.anime > 0;
        phase = 'preview';
      })
      .catch((e) => {
        error = errorText(e);
        phase = 'error';
      });
  });

  async function restore() {
    phase = 'restoring';
    try {
      summary = await api.restoreBackup(path, { manga, media, settings: prefs });
      phase = 'done';
    } catch (e) {
      error = errorText(e);
      phase = 'error';
    }
  }

  const n = (v: number) => v.toLocaleString('en-GB');
</script>

<div class="flow">
  {#if phase === 'loading'}
    <div class="center">
      <span class="spin" aria-hidden="true"></span>
      <p class="t-2">Reading {fileName}…</p>
    </div>
  {:else if phase === 'error'}
    <div class="center">
      <span class="badge bad"><Icon name="alert" size={22} stroke={2} /></span>
      <h2 class="t-title3">That didn't work</h2>
      <p class="t-2">{error}</p>
      <div class="actions">
        <Button variant="ghost" onclick={oncancel}>Close</Button>
        {#if onpick}<Button variant="primary" onclick={onpick}>Choose another file</Button>{/if}
      </div>
    </div>
  {:else if phase === 'preview' && preview}
    <div class="head">
      <span class="file"><Icon name="archive" size={20} stroke={1.9} /></span>
      <div>
        <h2 class="t-title3">Restore from backup</h2>
        <p class="t-footnote t-2" title={path}>{fileName} · from {from}</p>
      </div>
    </div>
    <div class="stats" class:compact>
      <div><strong class="tabular">{n(preview.libraryMangas)}</strong><span>Library titles</span></div>
      <div><strong class="tabular">{n(preview.chapters)}</strong><span>Chapters</span></div>
      {#if !compact}
        <div><strong class="tabular">{n(preview.categories)}</strong><span>Categories</span></div>
      {/if}
      <div><strong class="tabular">{n(preview.history)}</strong><span>History</span></div>
      {#if !compact}
        <div><strong class="tabular">{n(preview.tracks)}</strong><span>Tracking</span></div>
        <div><strong class="tabular">{n(preview.sources)}</strong><span>Sources</span></div>
      {/if}
    </div>
    <div class="opts">
      <div class="opt">
        <span class="txt">
          <strong>Manga</strong>
          <span>{plural(preview.mangas, 'title')}, read progress, categories and history</span>
        </span>
        <Toggle label="Restore manga" bind:checked={manga} />
      </div>
      <div class="opt" class:off={preview.anime === 0}>
        <span class="txt">
          <strong>Anime, movies & TV</strong>
          <span>
            {preview.anime
              ? `${plural(preview.anime, 'title')} and ${plural(preview.episodes, 'episode')}`
              : 'Nothing in this backup'}
          </span>
        </span>
        <Toggle label="Restore media" bind:checked={media} disabled={preview.anime === 0} />
      </div>
      <div class="opt">
        <span class="txt">
          <strong>App settings</strong>
          <span>Reader and library preferences that Yorin understands</span>
        </span>
        <Toggle label="Restore settings" bind:checked={prefs} />
      </div>
    </div>
    {#if !compact}
      <p class="t-footnote t-3">Restoring merges into your library. Nothing you have is deleted.</p>
    {/if}
    <div class="actions">
      <Button variant="ghost" onclick={oncancel}>Cancel</Button>
      <Button variant="primary" icon="upload" disabled={!manga && !media && !prefs} onclick={restore}>
        Restore
      </Button>
    </div>
  {:else if phase === 'restoring'}
    <div class="center">
      <span class="spin" aria-hidden="true"></span>
      <h2 class="t-title3">Restoring…</h2>
      <p class="t-2">
        {preview ? `${plural(preview.libraryMangas, 'title')} and their chapters` : 'Your library'}. You can
        keep using Yorin.
      </p>
    </div>
  {:else if phase === 'done' && summary}
    <div class="center">
      <span class="badge ok"><Icon name="check" size={24} stroke={2.6} /></span>
      <h2 class="t-title3">Your library is here</h2>
      <p class="t-2">
        {[
          summary.mangas && plural(summary.mangas, 'title'),
          summary.chapters && plural(summary.chapters, 'chapter'),
          summary.categories && plural(summary.categories, 'category', 'categories'),
          summary.history && `${n(summary.history)} history entries`,
          summary.anime && plural(summary.anime, 'show'),
        ]
          .filter(Boolean)
          .join(' · ') || 'Settings restored'}
      </p>
      <div class="actions"><Button variant="primary" onclick={() => ondone(summary)}>Done</Button></div>
    </div>
  {/if}
</div>

<style>
  .flow {
    display: flex;
    flex-direction: column;
    gap: 16px;
    min-height: 260px;
  }
  .center {
    flex: 1;
    display: flex;
    flex-direction: column;
    align-items: center;
    justify-content: center;
    text-align: center;
    gap: 10px;
    padding: 20px 0;
  }
  .center p {
    max-width: 380px;
  }
  .spin {
    width: 28px;
    height: 28px;
    border-radius: 50%;
    border: 3px solid var(--color-fill-2);
    border-top-color: var(--mode-accent, var(--color-primary));
    animation: spin 0.9s linear infinite;
  }
  @keyframes spin {
    to {
      transform: rotate(360deg);
    }
  }
  .badge {
    width: 48px;
    height: 48px;
    border-radius: 50%;
    display: grid;
    place-items: center;
  }
  .badge.ok {
    background: color-mix(in srgb, var(--color-success) 18%, transparent);
    color: var(--color-success);
  }
  .badge.bad {
    background: color-mix(in srgb, var(--color-danger) 15%, transparent);
    color: var(--color-danger);
  }
  .head {
    display: flex;
    align-items: center;
    gap: 14px;
  }
  .file {
    width: 44px;
    height: 44px;
    border-radius: 12px;
    display: grid;
    place-items: center;
    background: color-mix(in srgb, var(--sys-blue) 16%, transparent);
    color: var(--sys-blue);
    flex: none;
  }
  .stats {
    display: grid;
    grid-template-columns: repeat(3, 1fr);
    gap: 8px;
  }
  .stats div {
    display: flex;
    flex-direction: column;
    padding: 12px 14px;
    border-radius: var(--radius-lg);
    background: var(--color-card);
    box-shadow: 0 0 0 0.5px var(--color-hairline);
  }
  .stats.compact div {
    padding: 9px 12px;
  }
  .stats strong {
    font-size: 20px;
    font-weight: 700;
    letter-spacing: -0.01em;
  }
  .stats span {
    font-size: 12px;
    color: var(--color-text-2);
  }
  .opts {
    display: flex;
    flex-direction: column;
    border-radius: var(--radius-lg);
    background: var(--color-card);
    box-shadow: 0 0 0 0.5px var(--color-hairline);
  }
  .opt {
    display: flex;
    align-items: center;
    gap: 14px;
    padding: 12px 14px;
    border-bottom: 0.5px solid var(--color-separator);
  }
  .opt:last-child {
    border-bottom: none;
  }
  .opt.off {
    opacity: 0.55;
  }
  .txt {
    flex: 1;
    display: flex;
    flex-direction: column;
  }
  .txt strong {
    font-size: 14px;
    font-weight: 600;
  }
  .txt span {
    font-size: 12.5px;
    color: var(--color-text-2);
  }
  .actions {
    display: flex;
    justify-content: flex-end;
    gap: 8px;
    margin-top: 4px;
  }
  .center .actions {
    justify-content: center;
  }
</style>
