<script lang="ts">
  import Segmented from '$lib/ds/components/Segmented.svelte';
  import Sheet from '$lib/ds/components/Sheet.svelte';
  import Slider from '$lib/ds/components/Slider.svelte';
  import Toggle from '$lib/ds/components/Toggle.svelte';
  import { COVER_MAX, COVER_MIN, categoryLayouts } from '$lib/library/layout';
  import { settings } from '$lib/settings/settings.svelte';
  import { setVideoPrefs, videoPrefs } from './library-prefs.svelte';
  import type { MediaSection, VideoLibraryPrefs } from './library-view';

  /** The Anime or Movies & TV library's display menu: layout, poster size, badges, per-category sort, category layout. */
  let { open = $bindable(false), section }: { open?: boolean; section: MediaSection } = $props();

  const p = $derived(videoPrefs(section));
  const set = (patch: Partial<VideoLibraryPrefs>) => setVideoPrefs(section, patch);
  const layout = $derived(p.view === 'list' ? 'list' : p.display);
  const badges: { key: keyof VideoLibraryPrefs['badges']; label: string }[] = [
    { key: 'unwatched', label: 'Unwatched count' },
    { key: 'downloaded', label: 'Downloaded' },
    { key: 'server', label: 'Server' },
    { key: 'language', label: 'Language (sub or dub)' },
  ];
</script>

<Sheet bind:open label="Display" width={440}>
  <div class="body">
    <h2 class="t-title3">Display</h2>
    <Segmented
      label="Layout"
      value={layout}
      onchange={(v) => set(v === 'list' ? { view: 'list' } : { view: 'grid', display: v })}
      options={[
        { value: 'comfortable', label: 'Comfortable', icon: 'grid' },
        { value: 'compact', label: 'Compact', icon: 'layers' },
        { value: 'list', label: 'List', icon: 'list' },
      ]}
    />
    {#if p.view === 'grid'}
      <div class="card pad">
        <span class="t-footnote t-2">Poster size</span>
        <Slider
          label="Poster size"
          min={COVER_MIN}
          max={COVER_MAX}
          step={2}
          value={p.coverSize}
          format={(v) => `${Math.round(v)} px`}
          onchange={(v) => set({ coverSize: Math.round(v) })}
        />
      </div>
    {/if}
    <h3 class="t-overline">Badges</h3>
    <div class="card">
      {#each badges as b (b.key)}
        <div class="row">
          <span class="lbl">{b.label}</span>
          <Toggle
            label="{b.label} badge"
            checked={p.badges[b.key]}
            onchange={(v) => set({ badges: { ...p.badges, [b.key]: v } })}
          />
        </div>
      {/each}
    </div>
    <h3 class="t-overline">Categories</h3>
    <div class="card">
      <div class="row">
        <span class="lbl">Remember sort and status per category</span>
        <Toggle
          label="Remember sort and status per category"
          checked={p.perCategory}
          onchange={(v) => set({ perCategory: v })}
        />
      </div>
      <div class="row">
        <span class="lbl">Category layout</span>
        <Segmented
          label="Category layout"
          size="sm"
          value={settings.value.categoryLayout}
          onchange={(v) => settings.set('categoryLayout', v)}
          options={categoryLayouts}
        />
      </div>
    </div>
    <p class="t-footnote t-3">The category layout applies to every library.</p>
  </div>
</Sheet>

<style>
  .body {
    display: flex;
    flex-direction: column;
    gap: 12px;
  }
  h3 {
    padding: 6px 0 0 4px;
  }
  .card {
    border-radius: var(--radius-lg);
    background: var(--color-card);
    box-shadow: 0 0 0 0.5px var(--color-hairline);
  }
  .pad {
    display: flex;
    flex-direction: column;
    gap: 8px;
    padding: 12px 14px;
  }
  .row {
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: 12px;
    min-height: 44px;
    padding: 0 14px;
    border-bottom: 0.5px solid var(--color-separator);
    font-size: 14px;
  }
  .row:last-child {
    border-bottom: none;
  }
</style>
