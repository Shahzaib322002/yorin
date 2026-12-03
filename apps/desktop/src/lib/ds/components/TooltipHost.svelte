<script lang="ts">
  import { formatCombo } from '$lib/keys/combo';
  import { isMac } from '$lib/platform';
  import { tooltipState } from './tooltip.svelte';

  let el = $state<HTMLDivElement>();
  let pos = $state({ x: 0, y: 0 });

  $effect(() => {
    const r = tooltipState.rect;
    const spec = tooltipState.spec;
    if (!r || !spec || !el) return;
    const w = el.offsetWidth;
    const h = el.offsetHeight;
    const side = spec.side ?? (r.bottom + h + 12 > window.innerHeight ? 'top' : 'bottom');
    let x = side === 'right' ? r.right + 8 : r.left + r.width / 2 - w / 2;
    let y = side === 'right' ? r.top + r.height / 2 - h / 2 : side === 'top' ? r.top - h - 8 : r.bottom + 8;
    x = Math.max(8, Math.min(x, window.innerWidth - w - 8));
    y = Math.max(8, Math.min(y, window.innerHeight - h - 8));
    pos = { x, y };
  });
</script>

{#if tooltipState.spec}
  <div bind:this={el} class="tip" role="tooltip" style:transform="translate({pos.x}px, {pos.y}px)">
    {tooltipState.spec.text}
    {#if tooltipState.spec.shortcut}<kbd>{formatCombo(tooltipState.spec.shortcut, isMac)}</kbd>{/if}
  </div>
{/if}

<style>
  .tip {
    position: fixed;
    top: 0;
    left: 0;
    z-index: 1000;
    display: flex;
    align-items: center;
    gap: 8px;
    padding: 5px 9px;
    border-radius: 7px;
    background: var(--color-elevated);
    color: var(--color-text);
    font-size: 12px;
    font-weight: 500;
    box-shadow:
      var(--shadow-2),
      0 0 0 0.5px var(--color-separator);
    pointer-events: none;
    white-space: nowrap;
    animation: tip-in var(--dur-fast) var(--ease-out);
  }
  kbd {
    font-family: inherit;
    color: var(--color-text-3);
    font-size: 11px;
  }
  @keyframes tip-in {
    from {
      opacity: 0;
    }
  }
</style>
