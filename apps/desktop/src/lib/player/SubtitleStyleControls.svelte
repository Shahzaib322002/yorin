<script lang="ts">
  import Check from '@lucide/svelte/icons/check';
  import {
    POSITION_MAX,
    SIZE_RANGE,
    subtitleColors,
    subtitleDefaults,
    subtitleEdges,
    subtitleWeights,
    type SubtitleStyle,
  } from './subtitles';

  /**
   * Size, weight, colour, background, edge and position (iOS `SubtitleStyleControls`), plus "Override styled
   * subtitles" for mpv's ASS. `tone="player"` is the player's dark glass; `settings` follows the app theme.
   */
  let {
    style,
    onchange,
    tone = 'settings',
  }: {
    style: SubtitleStyle;
    onchange: (next: SubtitleStyle) => void;
    tone?: 'player' | 'settings';
  } = $props();

  const set = <K extends keyof SubtitleStyle>(key: K, value: SubtitleStyle[K]) =>
    onchange({ ...style, [key]: value });
  const isDefault = $derived(
    (Object.keys(subtitleDefaults) as (keyof SubtitleStyle)[]).every((k) => style[k] === subtitleDefaults[k]),
  );
  const pct = (v: number, lo: number, hi: number) => `${((v - lo) / (hi - lo)) * 100}%`;
</script>

<div class="controls {tone}">
  <div class="row">
    <span class="label">Size <output>{style.size} pt</output></span>
    <input
      type="range"
      min={SIZE_RANGE[0]}
      max={SIZE_RANGE[1]}
      step="1"
      value={style.size}
      aria-label="Subtitle size"
      style:--pct={pct(style.size, SIZE_RANGE[0], SIZE_RANGE[1])}
      oninput={(e) => set('size', +e.currentTarget.value)}
    />
  </div>

  <div class="row">
    <span class="label">Weight</span>
    <div class="seg" role="radiogroup" aria-label="Subtitle weight">
      {#each subtitleWeights as w (w.value)}
        <button
          type="button"
          role="radio"
          aria-checked={style.weight === w.value}
          class:on={style.weight === w.value}
          style:font-weight={w.css}
          onclick={() => set('weight', w.value)}
        >
          {w.label}
        </button>
      {/each}
    </div>
  </div>

  <div class="row">
    <span class="label">Text colour</span>
    <div class="swatches" role="radiogroup" aria-label="Subtitle colour">
      {#each subtitleColors as c (c.value)}
        <button
          type="button"
          role="radio"
          class="swatch"
          aria-checked={style.color === c.value}
          aria-label={c.label}
          title={c.label}
          style:background={c.hex}
          onclick={() => set('color', c.value)}
        >
          {#if style.color === c.value}<Check size={14} strokeWidth={3} color="#000" />{/if}
        </button>
      {/each}
    </div>
  </div>

  <div class="row">
    <span class="label">Background <output>{Math.round(style.background * 100)}%</output></span>
    <input
      type="range"
      min="0"
      max="1"
      step="0.05"
      value={style.background}
      aria-label="Subtitle background"
      style:--pct={pct(style.background, 0, 1)}
      oninput={(e) => set('background', +e.currentTarget.value)}
    />
  </div>

  <div class="row">
    <span class="label">Edge</span>
    <div class="seg" role="radiogroup" aria-label="Subtitle edge">
      {#each subtitleEdges as e (e.value)}
        <button
          type="button"
          role="radio"
          aria-checked={style.edge === e.value}
          class:on={style.edge === e.value}
          onclick={() => set('edge', e.value)}
        >
          {e.label}
        </button>
      {/each}
    </div>
  </div>

  <div class="row">
    <span class="label">Position <output>{Math.round(style.position * 100)}% from the bottom</output></span>
    <input
      type="range"
      min="0"
      max={POSITION_MAX}
      step="0.01"
      value={style.position}
      aria-label="Subtitle position"
      style:--pct={pct(style.position, 0, POSITION_MAX)}
      oninput={(e) => set('position', +e.currentTarget.value)}
    />
  </div>

  <label class="toggle">
    <span>
      <strong>Override styled subtitles</strong>
      <small>
        Apply this style to ASS/SSA subtitles too (mpv). Off keeps fansubs' own fonts and placement.
      </small>
    </span>
    <input
      type="checkbox"
      role="switch"
      checked={style.overrideAss}
      onchange={(e) => set('overrideAss', e.currentTarget.checked)}
    />
  </label>

  <button type="button" class="reset" disabled={isDefault} onclick={() => onchange({ ...subtitleDefaults })}>
    Reset to default
  </button>
</div>

<style>
  .controls {
    --c-label: var(--color-text-2);
    --c-text: var(--color-text);
    --c-fill: var(--color-fill);
    --c-on: var(--color-elevated);
    --c-track: var(--color-fill-2);
    --c-accent: var(--color-primary);
    --c-ring: rgb(0 0 0 / 0.18);
    display: grid;
    gap: 16px;
    color: var(--c-text);
  }
  .controls.player {
    --c-label: rgb(255 255 255 / 0.6);
    --c-text: #fff;
    --c-fill: rgb(255 255 255 / 0.08);
    --c-on: rgb(255 255 255 / 0.22);
    --c-track: rgb(255 255 255 / 0.2);
    --c-accent: #fff;
    --c-ring: rgb(255 255 255 / 0.3);
  }
  .row {
    display: grid;
    gap: 8px;
  }
  .label {
    display: flex;
    justify-content: space-between;
    gap: 8px;
    font: 600 11.5px/1 var(--font-sans);
    letter-spacing: 0.04em;
    text-transform: uppercase;
    color: var(--c-label);
  }
  output {
    font-variant-numeric: tabular-nums;
    text-transform: none;
    letter-spacing: 0;
  }
  input[type='range'] {
    width: 100%;
    height: 22px;
    margin: 0;
    appearance: none;
    background: transparent;
    cursor: pointer;
  }
  input[type='range']::-webkit-slider-runnable-track {
    height: 4px;
    border-radius: 2px;
    background: linear-gradient(to right, var(--c-accent) var(--pct), var(--c-track) var(--pct));
  }
  input[type='range']::-webkit-slider-thumb {
    appearance: none;
    width: 18px;
    height: 18px;
    margin-top: -7px;
    border-radius: 50%;
    background: #fff;
    box-shadow: 0 1px 5px rgb(0 0 0 / 0.3);
  }
  .seg {
    display: grid;
    grid-auto-columns: 1fr;
    grid-auto-flow: column;
    gap: 2px;
    padding: 3px;
    border-radius: 10px;
    background: var(--c-fill);
  }
  .seg button {
    min-width: 0;
    height: 28px;
    padding: 0 2px;
    border: 0;
    border-radius: 8px;
    background: transparent;
    color: var(--c-text);
    font: 500 11.5px/1 var(--font-sans);
    letter-spacing: -0.01em;
    white-space: nowrap;
    overflow: hidden;
    text-overflow: ellipsis;
    cursor: pointer;
  }
  .seg button.on {
    background: var(--c-on);
    box-shadow: 0 1px 3px rgb(0 0 0 / 0.14);
  }
  .swatches {
    display: flex;
    gap: 12px;
  }
  .swatch {
    display: grid;
    place-items: center;
    width: 30px;
    height: 30px;
    border: 0;
    border-radius: 50%;
    box-shadow: inset 0 0 0 1px var(--c-ring);
    cursor: pointer;
  }
  .swatch[aria-checked='true'] {
    outline: 2px solid var(--c-accent);
    outline-offset: 2px;
  }
  .toggle {
    display: flex;
    align-items: center;
    gap: 12px;
    cursor: pointer;
  }
  .toggle span {
    flex: 1;
    display: grid;
    gap: 3px;
  }
  .toggle strong {
    font: 600 13.5px/1.2 var(--font-sans);
  }
  .toggle small {
    font: 500 12px/1.3 var(--font-sans);
    color: var(--c-label);
  }
  .toggle input {
    appearance: none;
    position: relative;
    flex: none;
    width: 40px;
    height: 24px;
    margin: 0;
    border-radius: 12px;
    background: var(--c-track);
    cursor: pointer;
    transition: background var(--dur-fast, 120ms);
  }
  .toggle input::after {
    content: '';
    position: absolute;
    top: 2px;
    left: 2px;
    width: 20px;
    height: 20px;
    border-radius: 50%;
    background: #fff;
    box-shadow: 0 1px 3px rgb(0 0 0 / 0.3);
    transition: transform var(--dur-fast, 120ms) var(--ease-out, ease-out);
  }
  .toggle input:checked {
    background: var(--color-success, #34c759);
  }
  .toggle input:checked::after {
    transform: translateX(16px);
  }
  .reset {
    justify-self: start;
    padding: 6px 0;
    border: 0;
    background: transparent;
    color: var(--c-accent);
    font: 600 13px/1 var(--font-sans);
    cursor: pointer;
  }
  .reset:disabled {
    opacity: 0.4;
    cursor: default;
  }
</style>
