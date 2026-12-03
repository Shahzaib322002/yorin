<script lang="ts">
  import type { Action } from 'svelte/action';
  import { lineStyle, type Cue, type SubtitleStyle } from './subtitles';

  /**
   * Cues laid out like iOS `SubtitleCanvas`: top-placed cues at the top, the rest centred above the bottom edge at
   * the style's position (never closer than `minBottom`, which lifts the lines over the player's controls). The
   * overlay and the style preview both draw through here, so the preview is exactly what plays.
   */
  let {
    cues,
    style,
    minBottom = 8,
    topInset = 8,
  }: { cues: Cue[]; style: SubtitleStyle; minBottom?: number; topInset?: number } = $props();

  let width = $state(800);
  let height = $state(450);
  const top = $derived(cues.filter((c) => c.top));
  const bottom = $derived(cues.filter((c) => !c.top));
  const css = $derived(lineStyle(style, width));

  /** Writes the runs as text nodes (never markup), one line per cue; `<i>`/`<b>` become classes. */
  function render(node: HTMLElement, list: Cue[]) {
    node.replaceChildren();
    list.forEach((cue, i) => {
      if (i > 0) node.append(document.createElement('br'));
      for (const run of cue.runs) {
        const span = document.createElement('span');
        span.textContent = run.text;
        if (run.italic) span.classList.add('i');
        if (run.bold) span.classList.add('b');
        node.append(span);
      }
    });
  }
  const draw: Action<HTMLElement, Cue[]> = (node, list) => {
    render(node, list);
    return { update: (next) => render(node, next) };
  };
</script>

{#snippet lines(list: Cue[])}
  {#if list.length}
    <p class="lines" style={css} use:draw={list}></p>
  {/if}
{/snippet}

<div
  class="canvas"
  bind:clientWidth={width}
  bind:clientHeight={height}
  style:padding-top="{topInset}px"
  style:padding-bottom="{Math.max(minBottom, height * style.position)}px"
  aria-hidden="true"
>
  <div class="slot">{@render lines(top)}</div>
  <div class="slot end">{@render lines(bottom)}</div>
</div>

<style>
  .canvas {
    position: absolute;
    inset: 0;
    display: flex;
    flex-direction: column;
    justify-content: space-between;
    padding-left: 24px;
    padding-right: 24px;
    pointer-events: none;
    transition: padding-bottom var(--dur-base, 200ms) var(--ease-out, ease-out);
  }
  .slot {
    display: flex;
    justify-content: center;
  }
  .lines {
    margin: 0;
    max-width: 100%;
    border-radius: 6px;
    font-family: var(--font-sans, system-ui, sans-serif);
    line-height: 1.22;
    text-align: center;
    white-space: pre-line;
    overflow-wrap: break-word;
  }
  .lines :global(.i) {
    font-style: italic;
  }
  .lines :global(.b) {
    font-weight: 800;
  }
</style>
