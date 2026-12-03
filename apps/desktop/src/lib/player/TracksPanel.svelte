<script lang="ts">
  import Check from '@lucide/svelte/icons/check';
  import ChevronLeft from '@lucide/svelte/icons/chevron-left';
  import ChevronRight from '@lucide/svelte/icons/chevron-right';
  import Minus from '@lucide/svelte/icons/minus';
  import Plus from '@lucide/svelte/icons/plus';
  import X from '@lucide/svelte/icons/x';
  import type { Snippet } from 'svelte';
  import { fly } from 'svelte/transition';
  import { keys } from '$lib/keys/scopes.svelte';
  import { settings } from '$lib/settings/settings.svelte';
  import { outputIcons } from './output-icons';
  import { audioOutputs } from './output.svelte';
  import SubtitlePreview from './SubtitlePreview.svelte';
  import SubtitleStyleControls from './SubtitleStyleControls.svelte';
  import { trackLabel, type PlayerModel } from './model.svelte';
  import type { SubtitleStyle } from './subtitles';

  /**
   * "Audio & Subtitles", the iOS panel as a right-side glass panel (plan §3.3): audio tracks, subtitle tracks with
   * Off, external files marked, the subtitle delay stepper, and "Style…" (the subtitle style with a live preview, the
   * same as Settings › Anime, Movies & TV). Esc goes back from the style, then closes.
   */
  let {
    model,
    open = $bindable(false),
    extra,
  }: { model: PlayerModel; open?: boolean; extra?: Snippet } = $props();

  let styling = $state(false);
  $effect(() => {
    if (!open) styling = false;
  });

  $effect(() => {
    if (!open) return;
    return keys.push(
      'player-panel',
      [{ combo: 'Escape', run: () => (styling ? (styling = false) : (open = false)), inInputs: true }],
      { modal: true },
    );
  });

  const style = $derived(settings.value.player.subtitles);
  function setStyle(next: SubtitleStyle) {
    settings.set('player', { ...settings.value.player, subtitles: next });
  }

  const noSubtitle = $derived(!model.subtitleTracks.some((t) => t.selected));

  // Sound output: the same choice as Settings › Audio output and the speaker button (mpv only).
  const outputs = $derived(model.engine?.kind === 'mpv');
  $effect(() => {
    if (open && outputs) void audioOutputs.refresh();
  });
</script>

{#if open}
  <button class="scrim" aria-label="Close panel" onclick={() => (open = false)}></button>
  <aside class="panel" aria-label="Audio and subtitles" transition:fly={{ x: 24, duration: 220 }}>
    {#if styling}
      <header>
        <button class="back" onclick={() => (styling = false)}>
          <ChevronLeft size={18} strokeWidth={2.4} /> Back
        </button>
        <h2>Subtitle style</h2>
        <button class="close" aria-label="Close" onclick={() => (open = false)}>
          <X size={16} strokeWidth={2.4} />
        </button>
      </header>
      <div class="style">
        <SubtitlePreview {style} />
        <SubtitleStyleControls {style} onchange={setStyle} tone="player" />
      </div>
    {:else}
      <header>
        <h2>Audio &amp; Subtitles</h2>
        <button class="close" aria-label="Close" onclick={() => (open = false)}>
          <X size={16} strokeWidth={2.4} />
        </button>
      </header>

      <section>
        <h3>Audio</h3>
        {#each model.audioTracks as t (t.id)}
          <button class="row" class:on={t.selected} onclick={() => model.setAudio(t.id)}>
            <span class="label">{trackLabel(t)}</span>
            {#if t.codec}<span class="meta">{t.codec}</span>{/if}
            <span class="check">
              {#if t.selected}<Check size={16} strokeWidth={2.6} />{/if}
            </span>
          </button>
        {:else}
          <p class="empty">No audio tracks</p>
        {/each}
      </section>

      {#if outputs}
        <section>
          <h3>Sound output</h3>
          {#each audioOutputs.rows as r (r.key)}
            {@const Glyph = outputIcons[r.kind]}
            <button
              class="row wrap"
              class:on={r.selected}
              class:gone={r.missing}
              aria-disabled={r.missing}
              title={r.detail ?? undefined}
              onclick={() => audioOutputs.pick(r.key)}
            >
              <span class="glyph"><Glyph size={15} strokeWidth={2.2} /></span>
              <span class="label">{r.title}</span>
              {#if r.missing}<span class="meta">Not connected</span>{/if}
              <span class="check">
                {#if r.selected}<Check size={16} strokeWidth={2.6} />{/if}
              </span>
            </button>
          {/each}
        </section>
      {/if}

      <section>
        <h3>Subtitles</h3>
        <button class="row" class:on={noSubtitle} onclick={() => model.setSubtitle(null)}>
          <span class="label">Off</span>
          <span class="check">
            {#if noSubtitle}<Check size={16} strokeWidth={2.6} />{/if}
          </span>
        </button>
        {#each model.subtitleTracks as t (t.id)}
          <button class="row" class:on={t.selected} onclick={() => model.setSubtitle(t.id)}>
            <span class="label">{trackLabel(t)}</span>
            {#if t.external}<span class="meta">File</span>{/if}
            <span class="check">
              {#if t.selected}<Check size={16} strokeWidth={2.6} />{/if}
            </span>
          </button>
        {/each}
      </section>

      <section>
        <button class="row" onclick={() => (styling = true)}>
          <span class="label">Style…</span>
          <span class="meta">{style.size} pt</span>
          <span class="check"><ChevronRight size={16} strokeWidth={2.4} /></span>
        </button>
      </section>

      {#if model.engine}
        <section>
          <h3>Subtitle delay</h3>
          <div class="stepper">
            <button aria-label="Earlier" onclick={() => model.setSubDelay(model.subDelay - 0.1)}>
              <Minus size={16} />
            </button>
            <span>{model.subDelay > 0 ? '+' : ''}{model.subDelay.toFixed(1)} s</span>
            <button aria-label="Later" onclick={() => model.setSubDelay(model.subDelay + 0.1)}>
              <Plus size={16} />
            </button>
          </div>
        </section>
      {/if}
      {@render extra?.()}
    {/if}
  </aside>
{/if}

<style>
  .scrim {
    position: absolute;
    inset: 0;
    background: transparent;
    border: 0;
    z-index: 4;
  }
  .panel {
    position: absolute;
    top: 12px;
    right: 12px;
    bottom: 12px;
    width: 340px;
    z-index: 5;
    padding: 18px 14px;
    overflow-y: auto;
    border-radius: 22px;
    /* Glass without backdrop-filter: the video is a native layer the page can't sample, and big backdrop blurs
       flicker in WebKit. A deep tint plus the hairline reads the same over moving video. */
    background: rgb(16 16 20 / 0.84);
    border: 1px solid rgb(255 255 255 / 0.12);
    box-shadow: 0 18px 50px rgb(0 0 0 / 0.5);
    color: #fff;
  }
  header {
    display: flex;
    align-items: center;
    justify-content: space-between;
    padding: 0 6px 10px;
  }
  h2 {
    margin: 0;
    font: 700 17px/1.2 var(--font-sans);
  }
  h3 {
    margin: 14px 8px 6px;
    font: 600 12px/1 var(--font-sans);
    letter-spacing: 0.04em;
    text-transform: uppercase;
    color: rgb(255 255 255 / 0.55);
  }
  .back {
    display: flex;
    align-items: center;
    gap: 2px;
    padding: 4px 6px 4px 0;
    border: 0;
    background: transparent;
    color: #fff;
    font: 600 14px/1 var(--font-sans);
    cursor: pointer;
  }
  .style {
    display: grid;
    gap: 18px;
    padding: 4px 6px;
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
  .row {
    display: flex;
    align-items: center;
    gap: 10px;
    width: 100%;
    min-height: 42px;
    padding: 0 10px;
    border: 0;
    border-radius: 12px;
    background: transparent;
    color: #fff;
    font: 500 14px/1.2 var(--font-sans);
    text-align: left;
    cursor: pointer;
    transition: background var(--dur-fast) var(--ease-out);
  }
  .row:hover {
    background: rgb(255 255 255 / 0.08);
  }
  .row.on {
    background: rgb(255 255 255 / 0.12);
    font-weight: 650;
  }
  .label {
    flex: 1;
    min-width: 0;
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
  }
  .meta {
    padding: 3px 7px;
    border-radius: 6px;
    background: rgb(255 255 255 / 0.1);
    font: 600 11px/1 var(--font-sans);
    color: rgb(255 255 255 / 0.7);
  }
  .check {
    display: grid;
    place-items: center;
    width: 18px;
  }
  .glyph {
    display: grid;
    place-items: center;
    flex: none;
    width: 24px;
    height: 24px;
    border-radius: 7px;
    background: rgb(255 255 255 / 0.1);
  }
  .row.gone {
    cursor: default;
    opacity: 0.55;
  }
  /* Output names are long ("LG TV SSCR2"): wrap them instead of cutting them off. */
  .row.wrap {
    padding-top: 6px;
    padding-bottom: 6px;
  }
  .row.wrap .label {
    white-space: normal;
    overflow-wrap: anywhere;
  }
  .empty {
    margin: 6px 10px;
    color: rgb(255 255 255 / 0.5);
    font: 500 13px/1.3 var(--font-sans);
  }
  .stepper {
    display: flex;
    align-items: center;
    justify-content: space-between;
    margin: 0 6px;
    padding: 4px;
    border-radius: 14px;
    background: rgb(255 255 255 / 0.08);
    font: 600 14px/1 var(--font-sans);
    font-variant-numeric: tabular-nums;
  }
  .stepper button {
    display: grid;
    place-items: center;
    width: 36px;
    height: 32px;
    border: 0;
    border-radius: 10px;
    background: rgb(255 255 255 / 0.1);
    color: #fff;
    cursor: pointer;
  }
</style>
