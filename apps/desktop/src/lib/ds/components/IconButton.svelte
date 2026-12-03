<script lang="ts">
  import type { HTMLButtonAttributes } from 'svelte/elements';
  import Icon from './Icon.svelte';
  import { tooltip } from './tooltip.svelte';

  type Props = HTMLButtonAttributes & {
    icon: string;
    label: string;
    shortcut?: string;
    size?: 'sm' | 'md' | 'lg';
    variant?: 'ghost' | 'filled' | 'glass';
    active?: boolean;
    badge?: number | boolean;
  };
  let {
    icon,
    label,
    shortcut,
    size = 'md',
    variant = 'ghost',
    active = false,
    badge,
    class: className = '',
    ...rest
  }: Props = $props();
  const px = $derived(size === 'sm' ? 28 : size === 'lg' ? 40 : 32);
</script>

<button
  type="button"
  class="ib {variant} {className}"
  class:active
  style:--s="{px}px"
  aria-label={label}
  use:tooltip={{ text: label, shortcut }}
  {...rest}
>
  <Icon name={icon} size={size === 'lg' ? 20 : size === 'sm' ? 15 : 17} stroke={1.9} />
  {#if badge}
    <span class="badge" class:dot={badge === true}>{badge === true ? '' : badge}</span>
  {/if}
</button>

<style>
  .ib {
    position: relative;
    display: inline-grid;
    place-items: center;
    width: var(--s);
    height: var(--s);
    border-radius: var(--radius-sm);
    border: none;
    background: transparent;
    color: var(--color-text-2);
    flex: none;
    transition:
      background var(--dur-fast),
      color var(--dur-fast),
      transform var(--dur-fast) var(--ease-out);
  }
  .ib:hover:not(:disabled) {
    background: var(--color-hover);
    color: var(--color-text);
  }
  .ib:active:not(:disabled) {
    transform: scale(0.94);
  }
  .ib:disabled {
    opacity: 0.35;
  }
  .ib.active {
    color: var(--color-accent-text);
    background: var(--color-primary-soft);
  }
  .filled {
    background: var(--color-fill);
    border-radius: var(--radius-pill);
    color: var(--color-text);
  }
  .glass {
    border-radius: var(--radius-pill);
    background: rgb(20 20 40 / 0.28);
    color: #fff;
    backdrop-filter: blur(20px) saturate(1.6);
    -webkit-backdrop-filter: blur(20px) saturate(1.6);
  }
  .glass:hover:not(:disabled) {
    background: rgb(20 20 40 / 0.4);
    color: #fff;
  }
  .badge {
    position: absolute;
    top: 1px;
    right: 0;
    min-width: 15px;
    height: 15px;
    padding: 0 4px;
    border-radius: 8px;
    background: var(--color-primary);
    color: var(--color-on-primary);
    font-size: 10px;
    font-weight: 700;
    line-height: 15px;
    text-align: center;
    box-shadow: 0 0 0 2px var(--color-bg);
  }
  .badge.dot {
    min-width: 8px;
    width: 8px;
    height: 8px;
    top: 5px;
    right: 5px;
    padding: 0;
  }
</style>
