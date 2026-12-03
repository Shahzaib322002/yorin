<script lang="ts">
  import Button from '$lib/ds/components/Button.svelte';
  import Group from '$lib/ds/components/Group.svelte';
  import ListRow from '$lib/ds/components/ListRow.svelte';
  import Segmented from '$lib/ds/components/Segmented.svelte';
  import Toggle from '$lib/ds/components/Toggle.svelte';
  import Chip from '$lib/ds/components/Chip.svelte';
  import { commands, type Category, type StorageInfo } from '$lib/ipc/bindings';
  import { isTauri } from '$lib/platform';
  import { ui } from '$lib/stores/ui.svelte';
  import { downloads, formatBytes } from './store.svelte';

  /** Settings › Downloads (iOS "Downloads and storage"): folder, queue, quality, cleanup rules, storage, caches. */
  let storage = $state<StorageInfo | null>(null);
  let categories = $state<Category[]>([]);
  let hold = $state<string | null>(null);
  const p = $derived(downloads.prefs.downloads);
  const a = $derived(downloads.prefs.auto);

  $effect(() => {
    if (!isTauri) return;
    void commands
      .categoriesList()
      .then((c) => (categories = c))
      .catch(() => {});
  });
  $effect(() => {
    void downloads.version;
    if (isTauri)
      void commands
        .downloadsHold()
        .then((h) => (hold = h))
        .catch(() => {});
  });

  /** J2K/iOS category cycle: not chosen → included → excluded → not chosen. "0" is the default category. */
  function cycle(id: string) {
    void downloads.setPrefs((x) => {
      const inc = x.auto.chapterCategories.filter((c) => c !== id);
      const exc = x.auto.chapterExcluded.filter((c) => c !== id);
      if (x.auto.chapterCategories.includes(id)) exc.push(id);
      else if (!x.auto.chapterExcluded.includes(id)) inc.push(id);
      x.auto.chapterCategories = inc;
      x.auto.chapterExcluded = exc;
    });
  }
  const categoryChoices = $derived([
    { id: '0', name: 'Default' },
    ...categories.filter((c) => c.id !== 0).map((c) => ({ id: String(c.id), name: c.name })),
  ]);
  const categorySummary = $derived.by(() => {
    const name = (id: string) => categoryChoices.find((c) => c.id === id)?.name ?? id;
    const inc = a.chapterCategories.map(name);
    const exc = a.chapterExcluded.map(name);
    const head = inc.length ? inc.join(', ') : 'All categories';
    return exc.length ? `${head} · not ${exc.join(', ')}` : head;
  });

  $effect(() => {
    downloads.start();
    void downloads.version;
    if (isTauri) void commands.downloadsStorage().then((s) => (storage = s));
  });

  async function pickFolder() {
    if (!isTauri) return;
    const folder = await commands.dialogPickFolder('Choose the downloads folder');
    if (folder) await downloads.setPrefs((x) => (x.downloads.folder = folder));
  }

  async function clearCache() {
    if (!isTauri) return;
    const freed = await commands.cacheClear();
    ui.toast({ title: 'Cache cleared', detail: `${formatBytes(freed ?? 0)} freed`, tone: 'success' });
    storage = await commands.downloadsStorage();
  }
</script>

<Group
  header="Location"
  footer="Chapters are saved as CBZ in Mihon's folder layout, so the folder also works with Mihon and Yorin on Android. Moving the folder doesn't move what's already downloaded."
>
  <ListRow title="Downloads folder" subtitle={storage?.folder ?? ''} icon="folder" color="blue">
    {#snippet trailing()}
      <Button size="sm" variant="secondary" onclick={pickFolder}>Change…</Button>
      {#if p.folder}
        <Button
          size="sm"
          variant="ghost"
          onclick={() => downloads.setPrefs((x) => (x.downloads.folder = null))}
        >
          Default
        </Button>
      {/if}
    {/snippet}
  </ListRow>
  <ListRow
    title="Show in folder"
    icon="external"
    color="gray"
    chevron
    onclick={() => downloads.reveal(null)}
  />
</Group>

<Group
  header="Queue"
  footer="Downloads you start run on any connection; only automatic downloads can wait (below)."
>
  <ListRow title="Downloads at once" icon="downloads" color="green">
    {#snippet trailing()}
      <Segmented
        label="Downloads at once"
        size="sm"
        value={String(p.atOnce)}
        onchange={(v) => downloads.setPrefs((x) => (x.downloads.atOnce = Number(v)))}
        options={[
          { value: '1', label: '1' },
          { value: '2', label: '2' },
          { value: '3', label: '3' },
        ]}
      />
    {/snippet}
  </ListRow>
  <ListRow title="Episode quality" subtitle="The closest one the stream has" icon="film" color="pink">
    {#snippet trailing()}
      <Segmented
        label="Download quality"
        size="sm"
        value={p.quality}
        onchange={(v) => downloads.setPrefs((x) => (x.downloads.quality = v))}
        options={[
          { value: 'best', label: 'Best' },
          { value: '1080p', label: '1080p' },
          { value: '720p', label: '720p' },
          { value: '480p', label: '480p' },
          { value: '360p', label: '360p' },
        ]}
      />
    {/snippet}
  </ListRow>
  <ListRow title="Save subtitles with downloads" icon="language" color="indigo">
    {#snippet trailing()}<Toggle
        label="Save subtitles"
        checked={p.saveSubtitles}
        onchange={(v) => downloads.setPrefs((x) => (x.downloads.saveSubtitles = v))}
      />{/snippet}
  </ListRow>
</Group>

<Group
  header="Automatic downloads"
  footer={`New chapters download after the library update finds them (only unread ones, for series that already had chapters). Shows keep their next unwatched episodes downloaded; set it per show on its page. Automatic downloads stop at the storage limit and can wait while this computer is on battery or on a metered connection (Linux tells apps; macOS and Windows don't, so only battery counts there).${hold ? ` Waiting now: ${hold}.` : ''}`}
>
  <ListRow
    title="Download new chapters"
    subtitle={a.newChapters ? categorySummary : 'Off'}
    icon="manga"
    color="orange"
  >
    {#snippet trailing()}<Toggle
        label="Download new chapters"
        checked={a.newChapters}
        onchange={(v) => downloads.setPrefs((x) => (x.auto.newChapters = v))}
      />{/snippet}
  </ListRow>
  {#if a.newChapters}
    <div class="cats" role="group" aria-label="Categories for new chapters">
      {#each categoryChoices as c (c.id)}
        {@const inc = a.chapterCategories.includes(c.id)}
        {@const exc = a.chapterExcluded.includes(c.id)}
        <Chip selected={inc} icon={inc ? 'check' : exc ? 'minus' : undefined} onclick={() => cycle(c.id)}>
          <span class:struck={exc}>{c.name}</span>
        </Chip>
      {/each}
      <span class="t-2 hint">Click to include, again to exclude. None included = every category.</span>
    </div>
  {/if}
  <ListRow
    title="Keep the next episodes downloaded"
    subtitle={a.rollingEpisodes
      ? `Next ${a.rollingCount} unwatched, for anime and shows in your library`
      : 'Off (shows can still turn it on)'}
    icon="film"
    color="pink"
  >
    {#snippet trailing()}
      {#if a.rollingEpisodes}
        <Segmented
          label="Episodes ahead"
          size="sm"
          value={String(a.rollingCount)}
          onchange={(v) => downloads.setPrefs((x) => (x.auto.rollingCount = Number(v)))}
          options={[1, 2, 3, 5].map((n) => ({ value: String(n), label: String(n) }))}
        />
      {/if}
      <Toggle
        label="Keep the next episodes downloaded"
        checked={a.rollingEpisodes}
        onchange={(v) => downloads.setPrefs((x) => (x.auto.rollingEpisodes = v))}
      />
    {/snippet}
  </ListRow>
  <ListRow title="Wait while on battery" icon="gauge" color="green">
    {#snippet trailing()}<Toggle
        label="Wait while on battery"
        checked={a.pauseOnBattery}
        onchange={(v) => downloads.setPrefs((x) => (x.auto.pauseOnBattery = v))}
      />{/snippet}
  </ListRow>
  <ListRow title="Wait on metered connections" icon="cloud" color="gray">
    {#snippet trailing()}<Toggle
        label="Wait on metered connections"
        checked={a.pauseOnMetered}
        onchange={(v) => downloads.setPrefs((x) => (x.auto.pauseOnMetered = v))}
      />{/snippet}
  </ListRow>
</Group>

<Group header="Cleanup">
  <ListRow
    title="Delete after watching"
    subtitle="When an episode reaches the watched mark"
    icon="trash"
    color="red"
  >
    {#snippet trailing()}<Toggle
        label="Delete after watching"
        checked={p.deleteAfterWatching}
        onchange={(v) => downloads.setPrefs((x) => (x.downloads.deleteAfterWatching = v))}
      />{/snippet}
  </ListRow>
  <ListRow title="Delete after reading" subtitle="When a chapter is marked read" icon="trash" color="orange">
    {#snippet trailing()}<Toggle
        label="Delete after reading"
        checked={p.deleteAfterReading}
        onchange={(v) => downloads.setPrefs((x) => (x.downloads.deleteAfterReading = v))}
      />{/snippet}
  </ListRow>
  <ListRow
    title="Storage limit"
    subtitle="Over the limit, watched and read downloads go first, oldest first"
    icon="storage"
    color="teal"
  >
    {#snippet trailing()}
      <Segmented
        label="Storage limit"
        size="sm"
        value={String(p.limitGb)}
        onchange={(v) => downloads.setPrefs((x) => (x.downloads.limitGb = Number(v)))}
        options={[
          { value: '0', label: 'None' },
          { value: '10', label: '10 GB' },
          { value: '25', label: '25 GB' },
          { value: '50', label: '50 GB' },
          { value: '100', label: '100 GB' },
        ]}
      />
    {/snippet}
  </ListRow>
</Group>

<Group header="Storage">
  <ListRow title="Downloads use" icon="archive" color="cyan">
    {#snippet trailing()}<span class="t-2">{formatBytes(storage?.usedBytes ?? 0)}</span>{/snippet}
  </ListRow>
  {#each storage?.titles.slice(0, 3) ?? [] as t (t.kind + t.ownerId)}
    <ListRow title={t.title} subtitle="{t.count} downloaded">
      {#snippet trailing()}<span class="t-2">{formatBytes(t.bytes)}</span>{/snippet}
    </ListRow>
  {/each}
  <ListRow title="Cache" subtitle="Covers, pages, show info and add-on answers" icon="layers" color="gray">
    {#snippet trailing()}
      <span class="t-2">{formatBytes(storage?.cacheBytes ?? 0)}</span>
      <Button size="sm" variant="secondary" onclick={clearCache}>Clear cache</Button>
    {/snippet}
  </ListRow>
</Group>

<style>
  .cats {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    gap: 6px;
    padding: 4px 16px 12px 56px;
  }
  .struck {
    text-decoration: line-through;
    opacity: 0.7;
  }
  .hint {
    flex-basis: 100%;
    font-size: 12px;
  }
</style>
