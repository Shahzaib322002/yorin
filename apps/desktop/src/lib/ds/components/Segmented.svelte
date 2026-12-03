<script lang="ts" generics="T extends string">
  import Icon from './Icon.svelte';

  type Option = { value: T; label: string; icon?: string };
  let {
    options,
    value = $bindable(),
    label,
    size = 'md',
    accent,
    onchange,
  }: {
    options: Option[];
    value: T;
    label: string;
    size?: 'sm' | 'md';
    /** A CSS colour for the selected pill's text (mode identity). */
    accent?: string;
    onchange?: (v: T) => void;
  } = $props();

  const index = $derived(
    Math.max(
      0,
      options.findIndex((o) => o.value === value),
    ),
  );
  let buttons: HTMLButtonElement[] = $state([]);

  function select(v: T) {
    value = v;
    onchange?.(v);
  }

  function key(e: KeyboardEvent) {
    const d = e.key === 'ArrowRight' ? 1 : e.key === 'ArrowLeft' ? -1 : 0;
    if (!d) return;
    e.preventDefault();
    const next = (index + d + options.length) % options.length;
    select(options[next]!.value);
    buttons[next]?.focus();
  }
</script>

<div
  class="seg {size}"
  role="radiogroup"
  aria-label={label}
  tabindex="-1"
  onkeydown={key}
  style:--n={options.length}
  style:--i={index}
  style:--seg-accent={accent}
>
  <span class="thumb" aria-hidden="true"></span>
  {#each options as o, i (o.value)}
    <button
      bind:this={buttons[i]}
      type="button"
      role="radio"
      aria-checked={o.value === value}
      tabindex={o.value === value ? 0 : -1}
      class:on={o.value === value}
      onclick={() => select(o.value)}
    >
      {#if o.icon}<Icon name={o.icon} size={size === 'sm' ? 14 : 15} stroke={2} />{/if}
      <span>{o.label}</span>
    </button>
  {/each}
</div>

<style>
  .seg {
    position: relative;
    display: grid;
    grid-template-columns: repeat(var(--n), 1fr);
    padding: 3px;
    border-radius: 10px;
    background: var(--color-fill);
    isolation: isolate;
  }
  .thumb {
    position: absolute;
    z-index: -1;
    top: 3px;
    bottom: 3px;
    left: 3px;
    width: calc((100% - 6px) / var(--n));
    border-radius: 8px;
    background: var(--color-elevated);
    box-shadow:
      0 1px 3px rgb(0 0 0 / 0.12),
      0 0 0 0.5px rgb(0 0 0 / 0.04);
    transform: translateX(calc(var(--i) * 100%));
    transition: transform var(--dur-slow) var(--ease-spring);
  }
  button {
    display: inline-flex;
    align-items: center;
    justify-content: center;
    gap: 6px;
    height: 28px;
    padding: 0 12px;
    border: none;
    border-radius: 8px;
    background: transparent;
    color: var(--color-text-2);
    font-size: 13px;
    font-weight: 600;
    white-space: nowrap;
    transition: color var(--dur-base);
  }
  .sm button {
    height: 24px;
    padding: 0 9px;
    font-size: 12px;
  }
  button:hover {
    color: var(--color-text);
  }
  button.on {
    color: var(--seg-accent, var(--color-text));
  }
</style>
