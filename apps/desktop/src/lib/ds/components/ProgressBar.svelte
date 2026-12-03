<script lang="ts">
  let {
    value,
    label,
    color = 'var(--mode-accent, var(--color-primary))',
    height = 4,
    track = 'var(--color-fill-2)',
  }: { value: number; label?: string; color?: string; height?: number; track?: string } = $props();
  const pct = $derived(Math.round(Math.max(0, Math.min(1, value)) * 100));
</script>

<div
  class="bar"
  role="progressbar"
  aria-valuemin={0}
  aria-valuemax={100}
  aria-valuenow={pct}
  aria-label={label}
  style:--h="{height}px"
  style:--track={track}
>
  <span style:width="{pct}%" style:background={color}></span>
</div>

<style>
  .bar {
    width: 100%;
    height: var(--h);
    border-radius: var(--h);
    background: var(--track);
    overflow: hidden;
  }
  span {
    display: block;
    height: 100%;
    border-radius: inherit;
    transition: width var(--dur-slow) var(--ease-out);
  }
</style>
