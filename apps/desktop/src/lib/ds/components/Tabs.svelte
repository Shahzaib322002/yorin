<script lang="ts" generics="T extends string">
  /** Underlined tabs with a sliding indicator; arrow keys move between them (roving tabindex). */
  type Tab = { value: T; label: string; count?: number };
  let {
    tabs,
    value = $bindable(),
    label,
    onchange,
  }: { tabs: Tab[]; value: T; label: string; onchange?: (v: T) => void } = $props();

  let els: HTMLButtonElement[] = $state([]);
  let ind = $state({ x: 0, w: 0 });

  $effect(() => {
    const i = tabs.findIndex((t) => t.value === value);
    const el = els[i];
    if (el) ind = { x: el.offsetLeft, w: el.offsetWidth };
  });

  function key(e: KeyboardEvent, i: number) {
    const d = e.key === 'ArrowRight' ? 1 : e.key === 'ArrowLeft' ? -1 : 0;
    if (!d) return;
    e.preventDefault();
    const n = (i + d + tabs.length) % tabs.length;
    value = tabs[n]!.value;
    onchange?.(value);
    els[n]?.focus();
  }
</script>

<div class="tabs" role="tablist" aria-label={label}>
  {#each tabs as t, i (t.value)}
    <button
      bind:this={els[i]}
      type="button"
      role="tab"
      aria-selected={t.value === value}
      tabindex={t.value === value ? 0 : -1}
      onclick={() => ((value = t.value), onchange?.(t.value))}
      onkeydown={(e) => key(e, i)}
    >
      {t.label}
      {#if t.count !== undefined}<span class="count">{t.count}</span>{/if}
    </button>
  {/each}
  <span class="ind" style:transform="translateX({ind.x}px)" style:width="{ind.w}px" aria-hidden="true"></span>
</div>

<style>
  .tabs {
    position: relative;
    display: flex;
    gap: 22px;
    border-bottom: 1px solid var(--color-separator);
    overflow-x: auto;
    scrollbar-width: none;
  }
  button {
    display: inline-flex;
    align-items: center;
    gap: 6px;
    height: 38px;
    padding: 0;
    border: none;
    background: none;
    color: var(--color-text-2);
    font-size: 14px;
    font-weight: 600;
    white-space: nowrap;
    transition: color var(--dur-base);
  }
  button:hover,
  button[aria-selected='true'] {
    color: var(--color-text);
  }
  .count {
    font-size: 12px;
    color: var(--color-text-3);
    font-variant-numeric: tabular-nums;
  }
  .ind {
    position: absolute;
    left: 0;
    bottom: -1px;
    height: 2px;
    border-radius: 2px;
    background: var(--mode-accent, var(--color-primary));
    transition:
      transform var(--dur-slow) var(--ease-spring),
      width var(--dur-slow) var(--ease-spring);
  }
</style>
