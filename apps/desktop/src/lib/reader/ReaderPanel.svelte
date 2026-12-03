<script lang="ts">
  import Bookmark from '@lucide/svelte/icons/bookmark';
  import X from '@lucide/svelte/icons/x';
  import { fly } from 'svelte/transition';
  import Segmented from '$lib/ds/components/Segmented.svelte';
  import Slider from '$lib/ds/components/Slider.svelte';
  import Toggle from '$lib/ds/components/Toggle.svelte';
  import { keys } from '$lib/keys/scopes.svelte';
  import { autoScrollPxPerSecond, filterKeys, readerDefaults, readerRanges, type ReaderPrefs } from './prefs';
  import type { Direction, FitMode, PageLayout, ReadingMode } from './types';

  /**
   * The reader's right-side settings panel, the player's panel style (deep tint and a hairline, no backdrop
   * blur): Mode · Direction · Pages · Fit · Spread offset · Strip width · Gap · Filters · Auto-scroll · Zoom,
   * then the chapter's bookmarks. The design-system controls are re-tinted for the dark panel through their
   * tokens. Esc closes it (a modal key scope).
   */
  let {
    open = $bindable(false),
    prefs,
    mode,
    spreadsShown,
    bookmarks,
    total,
    set,
    setMode,
    onjump,
    onunbookmark,
  }: {
    open?: boolean;
    prefs: ReaderPrefs;
    /** The mode in effect (a session override may differ from the stored one). */
    mode: ReadingMode;
    spreadsShown: boolean;
    bookmarks: number[];
    total: number;
    set: <K extends keyof ReaderPrefs>(key: K, value: ReaderPrefs[K]) => void;
    setMode: (mode: ReadingMode) => void;
    onjump: (page: number) => void;
    onunbookmark: (page: number) => void;
  } = $props();

  $effect(() => {
    if (!open) return;
    return keys.push('reader-panel', [{ combo: 'Escape', run: () => (open = false), inInputs: true }], {
      modal: true,
    });
  });

  const pct = (v: number) => `${Math.round(v)}%`;
  const filtersChanged = $derived(filterKeys.some((k) => prefs[k] !== readerDefaults[k]));

  function resetFilters() {
    for (const k of filterKeys) set(k, readerDefaults[k]);
  }
</script>

{#if open}
  <button class="scrim" aria-label="Close settings" onclick={() => (open = false)}></button>
  <aside class="panel" aria-label="Reader settings" transition:fly={{ x: 24, duration: 220 }}>
    <header>
      <h2>Reader</h2>
      <button class="close" aria-label="Close" onclick={() => (open = false)}>
        <X size={16} strokeWidth={2.4} />
      </button>
    </header>

    <section>
      <h3>Reading</h3>
      <div class="field">
        <span>Mode</span>
        <Segmented
          label="Mode"
          size="sm"
          value={mode}
          options={[
            { value: 'paged', label: 'Paged' },
            { value: 'strip', label: 'Long strip' },
          ]}
          onchange={(v: ReadingMode) => setMode(v)}
        />
      </div>
      {#if mode === 'paged'}
        <div class="field">
          <span>Direction</span>
          <Segmented
            label="Direction"
            size="sm"
            value={prefs.direction}
            options={[
              { value: 'ltr', label: 'Left to right' },
              { value: 'rtl', label: 'Right to left' },
              { value: 'vertical', label: 'Vertical' },
            ]}
            onchange={(v: Direction) => set('direction', v)}
          />
        </div>
        <div class="field">
          <span>Pages</span>
          <Segmented
            label="Pages"
            size="sm"
            value={prefs.pageLayout}
            options={[
              { value: 'single', label: 'Single' },
              { value: 'double', label: 'Double' },
              { value: 'auto', label: 'Automatic' },
            ]}
            onchange={(v: PageLayout) => set('pageLayout', v)}
          />
        </div>
        <div class="field">
          <span>Fit</span>
          <Segmented
            label="Fit"
            size="sm"
            value={prefs.fit}
            options={[
              { value: 'height', label: 'Height' },
              { value: 'width', label: 'Width' },
              { value: 'original', label: 'Original' },
            ]}
            onchange={(v: FitMode) => set('fit', v)}
          />
        </div>
        <label class="row" class:dim={!spreadsShown}>
          <span>Cover stands alone<small>Shift spreads by one page</small></span>
          <Toggle
            label="Cover stands alone"
            checked={prefs.shiftDoublePages}
            onchange={(v) => set('shiftDoublePages', v)}
          />
        </label>
        <label class="row" class:dim={!spreadsShown}>
          <span>Swap spread sides</span>
          <Toggle
            label="Swap spread sides"
            checked={prefs.invertDoublePages}
            onchange={(v) => set('invertDoublePages', v)}
          />
        </label>
        <label class="row">
          <span>Reset zoom on page change</span>
          <Toggle
            label="Reset zoom on page change"
            checked={prefs.resetZoomOnPage}
            onchange={(v) => set('resetZoomOnPage', v)}
          />
        </label>
      {:else}
        <div class="field">
          <span>Width</span>
          <Slider
            label="Strip width"
            min={readerRanges.stripWidth[0]}
            max={readerRanges.stripWidth[1]}
            step={5}
            value={prefs.stripWidth}
            format={pct}
            onchange={(v) => set('stripWidth', v)}
          />
        </div>
        <div class="field">
          <span>Gap between pages</span>
          <Slider
            label="Gap between pages"
            min={readerRanges.stripGap[0]}
            max={readerRanges.stripGap[1]}
            step={2}
            value={prefs.stripGap}
            format={(v) => `${v} px`}
            onchange={(v) => set('stripGap', v)}
          />
        </div>
        <label class="row">
          <span>Smooth mouse wheel<small>Trackpads keep their own momentum</small></span>
          <Toggle
            label="Smooth mouse wheel"
            checked={prefs.smoothWheel}
            onchange={(v) => set('smoothWheel', v)}
          />
        </label>
      {/if}
    </section>

    <section>
      <div class="head">
        <h3>Filters</h3>
        {#if filtersChanged}<button class="link" onclick={resetFilters}>Reset</button>{/if}
      </div>
      <div class="field">
        <span>Brightness</span>
        <Slider
          label="Brightness"
          min={50}
          max={150}
          step={1}
          value={prefs.brightness}
          format={pct}
          onchange={(v) => set('brightness', v)}
        />
      </div>
      <div class="field">
        <span>Contrast</span>
        <Slider
          label="Contrast"
          min={50}
          max={150}
          step={1}
          value={prefs.contrast}
          format={pct}
          onchange={(v) => set('contrast', v)}
        />
      </div>
      <div class="field">
        <span>Saturation</span>
        <Slider
          label="Saturation"
          min={0}
          max={200}
          step={1}
          value={prefs.saturation}
          format={pct}
          onchange={(v) => set('saturation', v)}
        />
      </div>
      <div class="field">
        <span>Warmth</span>
        <Slider
          label="Warmth"
          min={0}
          max={100}
          step={1}
          value={prefs.warmth}
          format={(v) => (v ? pct(v) : 'Off')}
          onchange={(v) => set('warmth', v)}
        />
      </div>
      <label class="row">
        <span>Grayscale</span>
        <Toggle label="Grayscale" checked={prefs.grayscale} onchange={(v) => set('grayscale', v)} />
      </label>
      <label class="row">
        <span>Sepia</span>
        <Toggle label="Sepia" checked={prefs.sepia} onchange={(v) => set('sepia', v)} />
      </label>
      <label class="row">
        <span>Invert colours</span>
        <Toggle label="Invert colours" checked={prefs.invert} onchange={(v) => set('invert', v)} />
      </label>
    </section>

    <section>
      <h3>Auto-scroll</h3>
      {#if mode === 'strip'}
        <div class="field">
          <span>Speed</span>
          <Slider
            label="Auto-scroll speed"
            min={1}
            max={10}
            step={1}
            value={prefs.autoScrollSpeed}
            format={(v) => `${Math.round(autoScrollPxPerSecond(v))} px/s`}
            onchange={(v) => set('autoScrollSpeed', v)}
          />
        </div>
      {:else}
        <div class="field">
          <span>Turn every</span>
          <Slider
            label="Seconds between pages"
            min={2}
            max={30}
            step={1}
            value={prefs.autoPageInterval}
            format={(v) => `${v} s`}
            onchange={(v) => set('autoPageInterval', v)}
          />
        </div>
      {/if}
    </section>

    <section>
      <h3>Bookmarks</h3>
      {#each bookmarks as b (b)}
        <div class="bm">
          <button class="bm-go" onclick={() => onjump(b)}>
            <Bookmark size={14} strokeWidth={2.4} />
            <span>Page {b + 1}</span>
            <small>of {total}</small>
          </button>
          <button class="bm-x" aria-label="Remove bookmark on page {b + 1}" onclick={() => onunbookmark(b)}>
            <X size={14} strokeWidth={2.4} />
          </button>
        </div>
      {:else}
        <p class="empty">No bookmarks in this chapter. Press B to bookmark the page you're on.</p>
      {/each}
    </section>
  </aside>
{/if}

<style>
  .scrim {
    position: absolute;
    inset: 0;
    z-index: 8;
    border: 0;
    background: transparent;
  }
  .panel {
    position: absolute;
    top: 12px;
    right: 12px;
    bottom: 12px;
    z-index: 9;
    width: 340px;
    padding: 18px 14px 22px;
    overflow-y: auto;
    border-radius: 22px;
    background: rgb(16 16 20 / 0.94);
    border: 1px solid rgb(255 255 255 / 0.12);
    box-shadow: 0 18px 50px rgb(0 0 0 / 0.5);
    color: #fff;
    scrollbar-width: thin;
    /* The design-system controls, tinted for a dark panel in either theme. */
    --color-fill: rgb(255 255 255 / 0.08);
    --color-fill-2: rgb(255 255 255 / 0.18);
    --color-elevated: rgb(255 255 255 / 0.2);
    --color-text: #fff;
    --color-text-2: rgb(255 255 255 / 0.62);
    --color-separator: rgb(255 255 255 / 0.1);
    --color-primary: var(--mode-accent, var(--mode-manga));
    --sw-on: var(--mode-accent, var(--mode-manga));
  }
  header {
    display: flex;
    align-items: center;
    justify-content: space-between;
    padding: 0 6px 6px;
  }
  h2 {
    margin: 0;
    font: 700 17px/1.2 var(--font-sans);
  }
  h3 {
    margin: 18px 8px 8px;
    font: 600 11.5px/1 var(--font-sans);
    letter-spacing: 0.05em;
    text-transform: uppercase;
    color: rgb(255 255 255 / 0.5);
  }
  .head {
    display: flex;
    align-items: center;
    justify-content: space-between;
  }
  .link {
    margin: 10px 8px 0;
    border: 0;
    background: none;
    color: var(--mode-accent, var(--mode-manga));
    font: 600 12px/1 var(--font-sans);
    cursor: pointer;
  }
  .close {
    display: grid;
    place-items: center;
    width: 30px;
    height: 30px;
    border-radius: 50%;
    border: 0;
    background: rgb(255 255 255 / 0.1);
    color: #fff;
    cursor: pointer;
  }
  .field {
    display: grid;
    gap: 7px;
    padding: 6px 8px 8px;
  }
  .field > span,
  .row > span {
    font: 500 13px/1.25 var(--font-sans);
    color: rgb(255 255 255 / 0.85);
  }
  .row {
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: 12px;
    min-height: 40px;
    padding: 2px 8px;
    border-radius: 12px;
    cursor: pointer;
  }
  .row:hover {
    background: rgb(255 255 255 / 0.04);
  }
  .row.dim {
    opacity: 0.5;
  }
  .row small {
    display: block;
    margin-top: 2px;
    font: 500 11.5px/1.2 var(--font-sans);
    color: rgb(255 255 255 / 0.45);
  }
  .bm {
    display: flex;
    align-items: center;
    gap: 4px;
  }
  .bm-go {
    flex: 1;
    display: flex;
    align-items: center;
    gap: 10px;
    min-height: 38px;
    padding: 0 10px;
    border: 0;
    border-radius: 12px;
    background: transparent;
    color: #fff;
    font: 550 13.5px/1 var(--font-sans);
    text-align: left;
    cursor: pointer;
  }
  .bm-go :global(svg) {
    color: var(--mode-accent, var(--mode-manga));
  }
  .bm-go small {
    color: rgb(255 255 255 / 0.45);
    font-weight: 500;
  }
  .bm-go:hover {
    background: rgb(255 255 255 / 0.08);
  }
  .bm-x {
    display: grid;
    place-items: center;
    width: 30px;
    height: 30px;
    border: 0;
    border-radius: 50%;
    background: transparent;
    color: rgb(255 255 255 / 0.5);
    cursor: pointer;
  }
  .bm-x:hover {
    background: rgb(255 255 255 / 0.1);
    color: #fff;
  }
  .empty {
    margin: 4px 10px;
    font: 500 12.5px/1.4 var(--font-sans);
    color: rgb(255 255 255 / 0.45);
  }
</style>
