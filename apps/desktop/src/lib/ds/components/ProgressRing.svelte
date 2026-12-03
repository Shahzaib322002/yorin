<script lang="ts">
  import type { Snippet } from 'svelte';
  let {
    value,
    size = 36,
    stroke = 3.5,
    color = 'var(--color-primary)',
    label,
    indeterminate = false,
    children,
  }: {
    value: number;
    size?: number;
    stroke?: number;
    color?: string;
    label?: string;
    indeterminate?: boolean;
    children?: Snippet;
  } = $props();
  const r = $derived((size - stroke) / 2);
  const c = $derived(2 * Math.PI * r);
  const pct = $derived(Math.max(0, Math.min(1, value)));
</script>

<span
  class="ring"
  class:spin={indeterminate}
  role="progressbar"
  aria-label={label}
  aria-valuemin={0}
  aria-valuemax={100}
  aria-valuenow={indeterminate ? undefined : Math.round(pct * 100)}
  style:width="{size}px"
  style:height="{size}px"
>
  <svg width={size} height={size} viewBox="0 0 {size} {size}">
    <circle cx={size / 2} cy={size / 2} {r} fill="none" stroke="var(--color-fill-2)" stroke-width={stroke} />
    <circle
      cx={size / 2}
      cy={size / 2}
      {r}
      fill="none"
      stroke={color}
      stroke-width={stroke}
      stroke-linecap="round"
      stroke-dasharray={c}
      stroke-dashoffset={indeterminate ? c * 0.7 : c * (1 - pct)}
      transform="rotate(-90 {size / 2} {size / 2})"
    />
  </svg>
  {#if children}<span class="inner">{@render children()}</span>{/if}
</span>

<style>
  .ring {
    position: relative;
    display: inline-grid;
    place-items: center;
    flex: none;
  }
  svg {
    position: absolute;
    inset: 0;
  }
  circle {
    transition: stroke-dashoffset var(--dur-slow) var(--ease-out);
  }
  .spin svg {
    /* WebKit spins an <svg> around its top-left corner unless the origin is set, which swung the ring off-centre. */
    transform-origin: 50% 50%;
    transform-box: border-box;
    animation: yorin-spin 0.9s linear infinite;
  }
  .inner {
    position: relative;
    font-size: 11px;
    font-weight: 700;
    font-variant-numeric: tabular-nums;
  }
</style>
