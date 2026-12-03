<script lang="ts">
  import { api, errorText } from '$lib/api';
  import type { ExportOptions } from '$lib/api/types';
  import Button from '$lib/ds/components/Button.svelte';
  import Sheet from '$lib/ds/components/Sheet.svelte';
  import Toggle from '$lib/ds/components/Toggle.svelte';
  import { ui } from '$lib/stores/ui.svelte';
  import { backupUi } from './stores.svelte';

  /** Create a backup: choose what goes in, pick where it goes, done. Same .tachibk as the phone apps. */
  let opts = $state<ExportOptions>({
    categories: true,
    chapters: true,
    history: true,
    tracking: true,
    media: true,
    fullEpisodeLists: false,
  });
  let busy = $state(false);

  const rows: { key: keyof ExportOptions; title: string; detail: string }[] = [
    { key: 'categories', title: 'Categories', detail: 'Your shelves and what is on them' },
    { key: 'chapters', title: 'Chapters', detail: 'Read state, bookmarks and progress' },
    { key: 'history', title: 'History', detail: 'When you last read each chapter' },
    { key: 'tracking', title: 'Tracking', detail: 'AniList, MyAnimeList and other links' },
    { key: 'media', title: 'Anime, movies & TV', detail: 'Your watch library alongside manga' },
    {
      key: 'fullEpisodeLists',
      title: 'Full episode lists',
      detail: 'Larger file; only needed for restoring offline',
    },
  ];

  function stamp() {
    const d = new Date();
    const p = (n: number) => String(n).padStart(2, '0');
    return `${d.getFullYear()}-${p(d.getMonth() + 1)}-${p(d.getDate())}_${p(d.getHours())}-${p(d.getMinutes())}`;
  }

  async function create() {
    const path = await api.saveFile('Save backup', `yorin_${stamp()}.tachibk`);
    if (!path) return;
    busy = true;
    try {
      await api.exportBackup(path, $state.snapshot(opts));
      backupUi.createOpen = false;
      ui.toast({ title: 'Backup saved', detail: path.split(/[\\/]/).pop(), tone: 'success' });
    } catch (e) {
      ui.toast({ title: 'The backup could not be saved', detail: errorText(e), tone: 'danger' });
    } finally {
      busy = false;
    }
  }
</script>

<Sheet bind:open={backupUi.createOpen} label="Create backup" width={480}>
  <div class="c">
    <h2 class="t-title3">Create backup</h2>
    <p class="t-2 t-footnote">
      Your library is always included. Opens in Yorin, Mihon and Aniyomi on any device.
    </p>
    <div class="opts">
      {#each rows as r (r.key)}
        <div class="opt" class:sub={r.key === 'fullEpisodeLists'}>
          <span class="txt"><strong>{r.title}</strong><span>{r.detail}</span></span>
          <Toggle
            label={r.title}
            bind:checked={opts[r.key]}
            disabled={r.key === 'fullEpisodeLists' && !opts.media}
          />
        </div>
      {/each}
    </div>
    <div class="actions">
      <Button variant="ghost" onclick={() => (backupUi.createOpen = false)}>Cancel</Button>
      <Button variant="primary" icon="archive" loading={busy} onclick={create}>Save backup…</Button>
    </div>
  </div>
</Sheet>

<style>
  .c {
    display: flex;
    flex-direction: column;
    gap: 12px;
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
    padding: 11px 14px;
    border-bottom: 0.5px solid var(--color-separator);
  }
  .opt:last-child {
    border-bottom: none;
  }
  .opt.sub {
    padding-left: 28px;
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
    margin-top: 6px;
  }
</style>
