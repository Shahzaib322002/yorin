<script lang="ts">
  let {
    value = $bindable(0),
    min = 0,
    max = 1,
    step = 0.01,
    label,
    format,
    onchange,
  }: {
    value?: number;
    min?: number;
    max?: number;
    step?: number;
    label: string;
    format?: (v: number) => string;
    onchange?: (v: number) => void;
  } = $props();
  const pct = $derived(((value - min) / (max - min)) * 100);
</script>

<div class="slider">
  <input
    type="range"
    {min}
    {max}
    {step}
    bind:value
    aria-label={label}
    aria-valuetext={format?.(value)}
    style:--pct="{pct}%"
    oninput={() => onchange?.(value)}
  />
  {#if format}<output class="tabular">{format(value)}</output>{/if}
</div>

<style>
  .slider {
    display: flex;
    align-items: center;
    gap: 12px;
    width: 100%;
  }
  output {
    min-width: 44px;
    text-align: right;
    font-size: 13px;
    color: var(--color-text-2);
  }
  input {
    flex: 1;
    appearance: none;
    -webkit-appearance: none;
    height: 22px;
    background: transparent;
    margin: 0;
  }
  input::-webkit-slider-runnable-track {
    height: 4px;
    border-radius: 2px;
    background: linear-gradient(to right, var(--color-primary) var(--pct), var(--color-fill-2) var(--pct));
  }
  input::-moz-range-track {
    height: 4px;
    border-radius: 2px;
    background: linear-gradient(to right, var(--color-primary) var(--pct), var(--color-fill-2) var(--pct));
  }
  input::-webkit-slider-thumb {
    -webkit-appearance: none;
    width: 20px;
    height: 20px;
    margin-top: -8px;
    border-radius: 50%;
    background: #fff;
    box-shadow:
      0 2px 6px rgb(0 0 0 / 0.22),
      0 0 0 0.5px rgb(0 0 0 / 0.08);
    transition: transform var(--dur-fast) var(--ease-out);
  }
  input:active::-webkit-slider-thumb {
    transform: scale(1.12);
  }
  input::-moz-range-thumb {
    width: 20px;
    height: 20px;
    border: none;
    border-radius: 50%;
    background: #fff;
    box-shadow: 0 2px 6px rgb(0 0 0 / 0.22);
  }
  input:focus-visible {
    outline: none;
  }
  input:focus-visible::-webkit-slider-thumb {
    box-shadow: 0 0 0 3px var(--color-focus);
  }
</style>
