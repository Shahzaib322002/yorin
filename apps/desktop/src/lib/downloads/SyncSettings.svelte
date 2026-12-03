<script lang="ts">
  import Button from '$lib/ds/components/Button.svelte';
  import Group from '$lib/ds/components/Group.svelte';
  import ListRow from '$lib/ds/components/ListRow.svelte';
  import Segmented from '$lib/ds/components/Segmented.svelte';
  import Toggle from '$lib/ds/components/Toggle.svelte';
  import { commands, type BackupStatus_Serialize as BackupStatus } from '$lib/ipc/bindings';
  import ConfirmSheet from '$lib/manga/ConfirmSheet.svelte';
  import { ui } from '$lib/stores/ui.svelte';
  import { isTauri, platform } from '$lib/platform';
  import { downloads, formatBytes } from './store.svelte';

  /**
   * Settings › Sync & Backup, the M4 half: the Yorin Sync folder shared with the phones (format 3 + media sync) and
   * automatic backups (iOS defaults: every 12 hours, keep 2).
   */
  const s = $derived(downloads.prefs.sync);
  const b = $derived(downloads.prefs.backups);
  const status = $derived(downloads.sync);
  let backups = $state<BackupStatus | null>(null);
  /** The device "Forget" asks about. */
  let forgetting = $state<{ id: string; name: string } | null>(null);
  let forgetOpen = $state(false);

  async function forget() {
    const d = forgetting;
    if (!d || !isTauri) return;
    try {
      downloads.sync = await commands.syncForgetDevice(d.id);
      ui.toast({ title: `Forgot ${d.name}`, detail: 'Its files were removed from the sync folder.' });
    } catch (e) {
      ui.toast({ title: "Couldn't forget the device", detail: String(e), tone: 'danger' });
    }
  }
  /** Edited here, saved on blur; follows the saved name otherwise. */
  let name = $derived(s.deviceName);

  $effect(() => {
    downloads.start();
    void downloads.refreshSync();
  });
  $effect(() => {
    void b.lastBackup;
    void b.folder;
    if (isTauri) void commands.backupsStatus().then((x) => (backups = x));
  });

  const hint =
    platform === 'macos'
      ? 'iCloud Drive is in ~/Library/Mobile Documents/com~apple~CloudDocs.'
      : platform === 'windows'
        ? 'iCloud for Windows keeps iCloud Drive in your user folder.'
        : 'Syncthing, Dropbox or any synced folder works.';

  async function pick() {
    if (!isTauri) return;
    const folder = await commands.dialogPickFolder(
      'Choose the folder your phone syncs (Yorin Sync lives inside it)',
    );
    if (folder) await downloads.setPrefs((x) => ((x.sync.folder = folder), (x.sync.enabled = true)));
  }

  async function pickBackups() {
    if (!isTauri) return;
    const folder = await commands.dialogPickFolder('Choose the folder for automatic backups');
    if (folder) await downloads.setPrefs((x) => (x.backups.folder = folder));
  }

  const ago = (ms: number | null | undefined) => {
    if (!ms) return 'never';
    const min = Math.round((Date.now() - ms) / 60000);
    if (min < 1) return 'just now';
    if (min < 60) return `${min} min ago`;
    if (min < 60 * 24) return `${Math.round(min / 60)} h ago`;
    return new Date(ms).toLocaleDateString();
  };

  const syncLine = $derived.by(() => {
    if (!s.enabled || !s.folder) return 'Off';
    if (status?.running) return 'Syncing…';
    const parts = [`Last sync ${ago(status?.lastSync ?? s.lastSync)}`];
    if (status?.pending) parts.push(`${status.pending} waiting for iCloud`);
    return parts.join(' · ');
  });
</script>

<Group
  header="Yorin Sync"
  footer="Your phones and this computer each write their own file in a “Shiori Sync” folder inside the folder you pick, and read the others: library, chapters read, episodes watched, positions and categories. {hint} Files iCloud hasn't downloaded yet are counted as waiting."
>
  <ListRow title="Sync folder" subtitle={s.folder ?? 'Not set'} icon="cloud" color="cyan">
    {#snippet trailing()}
      <Button size="sm" variant="secondary" onclick={pick}>{s.folder ? 'Change…' : 'Choose…'}</Button>
    {/snippet}
  </ListRow>
  {#if s.folder}
    <ListRow title="Sync with this folder" subtitle={syncLine} icon="refresh" color="teal">
      {#snippet trailing()}
        <Button size="sm" variant="ghost" loading={status?.running} onclick={() => downloads.syncNow()}>
          Sync now
        </Button>
        <Toggle
          label="Sync"
          checked={s.enabled}
          onchange={(v) => downloads.setPrefs((x) => (x.sync.enabled = v))}
        />
      {/snippet}
    </ListRow>
  {/if}
  <ListRow
    title="This computer's name"
    subtitle="Phones show “Continue at 12:31 · {s.deviceName}”"
    icon="monitor"
    color="indigo"
  >
    {#snippet trailing()}
      <input
        class="name"
        aria-label="Device name"
        bind:value={name}
        onblur={() =>
          name.trim() &&
          name !== s.deviceName &&
          downloads.setPrefs((x) => (x.sync.deviceName = name.trim()))}
      />
    {/snippet}
  </ListRow>
  {#if s.lastError}
    <ListRow title="Last problem" subtitle={s.lastError} icon="alert" color="red" />
  {/if}
  {#each status?.skipped ?? [] as msg (msg)}
    <ListRow title="Skipped a file" subtitle={msg} icon="alert" color="orange" />
  {/each}
</Group>

{#if status?.devices.length}
  <Group
    header="Other devices"
    footer="Forget a device you no longer use: its files leave the sync folder and it stops showing here. What it already synced stays. A device that's still in use comes back on its next sync."
  >
    {#each status.devices as d (d.id || d.name + d.writtenAt)}
      <ListRow
        title={d.name || 'Another device'}
        subtitle="{d.model} · {d.app} · {d.libraryCount} in library · {ago(d.writtenAt)}"
        icon={d.model.toLowerCase().includes('mac') ? 'monitor' : 'user'}
        color="gray"
      >
        {#snippet trailing()}
          {#if d.id}
            <Button
              size="sm"
              variant="ghost"
              onclick={() => {
                forgetting = { id: d.id, name: d.name || 'this device' };
                forgetOpen = true;
              }}
            >
              Forget…
            </Button>
          {/if}
        {/snippet}
      </ListRow>
    {/each}
  </Group>

  <ConfirmSheet
    bind:open={forgetOpen}
    title="Forget {forgetting?.name ?? 'this device'}?"
    message="Its sync files are removed from the folder, so this computer and your other devices stop reading them. Everything it already synced stays in your library. If the device is still in use, it writes its file again the next time it syncs."
    confirm="Forget device"
    onconfirm={() => void forget()}
  />
{/if}

<Group
  header="Automatic backups"
  footer="Backups run while Yorin is open once the interval has passed. They're .tachibk files the phones restore too; pick an iCloud Drive folder to keep them off this computer."
>
  <ListRow title="Back up" icon="archive" color="blue">
    {#snippet trailing()}
      <Segmented
        label="Backup interval"
        size="sm"
        value={String(b.intervalHours)}
        onchange={(v) => downloads.setPrefs((x) => (x.backups.intervalHours = Number(v)))}
        options={[
          { value: '0', label: 'Off' },
          { value: '6', label: '6 h' },
          { value: '12', label: '12 h' },
          { value: '24', label: 'Daily' },
          { value: '168', label: 'Weekly' },
        ]}
      />
    {/snippet}
  </ListRow>
  <ListRow title="Keep" icon="layers" color="purple">
    {#snippet trailing()}
      <Segmented
        label="Backups kept"
        size="sm"
        value={String(b.keep)}
        onchange={(v) => downloads.setPrefs((x) => (x.backups.keep = Number(v)))}
        options={[1, 2, 3, 4, 5].map((n) => ({ value: String(n), label: String(n) }))}
      />
    {/snippet}
  </ListRow>
  <ListRow title="Folder" subtitle={backups?.folder ?? ''} icon="folder" color="gray">
    {#snippet trailing()}
      <Button size="sm" variant="secondary" onclick={pickBackups}>Change…</Button>
    {/snippet}
  </ListRow>
  <ListRow
    title="Back up now"
    subtitle={b.lastError
      ? `Last automatic backup failed: ${b.lastError}`
      : `Last backup ${ago(b.lastBackup)}${backups?.nextBackup ? ` · next ${new Date(backups.nextBackup).toLocaleString()}` : ''}`}
    icon="upload"
    color="green"
  >
    {#snippet trailing()}
      <Button size="sm" variant="secondary" onclick={() => downloads.backUpNow()}>Back up</Button>
    {/snippet}
  </ListRow>
  {#each backups?.files.slice(0, 5) ?? [] as f (f.path)}
    <ListRow title={f.name}>
      {#snippet trailing()}<span class="t-2">{formatBytes(f.bytes)}</span>{/snippet}
    </ListRow>
  {/each}
</Group>

<style>
  .name {
    width: 200px;
    height: 32px;
    padding: 0 10px;
    border: none;
    border-radius: var(--radius-sm);
    background: var(--color-fill);
    color: var(--color-text);
    font: inherit;
  }
</style>
