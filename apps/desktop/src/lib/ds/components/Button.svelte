<script lang="ts">
  import type { Snippet } from 'svelte';
  import type { HTMLButtonAttributes } from 'svelte/elements';
  import Icon from './Icon.svelte';

  type Props = HTMLButtonAttributes & {
    variant?: 'primary' | 'secondary' | 'ghost' | 'glass' | 'danger' | 'mode';
    size?: 'sm' | 'md' | 'lg';
    icon?: string;
    trailingIcon?: string;
    full?: boolean;
    loading?: boolean;
    children?: Snippet;
  };

  let {
    variant = 'secondary',
    size = 'md',
    icon,
    trailingIcon,
    full = false,
    loading = false,
    children,
    class: className = '',
    ...rest
  }: Props = $props();
</script>

<button
  class="btn {variant} {size} {className}"
  class:full
  class:loading
  type="button"
  aria-busy={loading || undefined}
  {...rest}
>
  {#if loading}
    <span class="spinner" aria-hidden="true"></span>
  {:else if icon}
    <Icon name={icon} size={size === 'lg' ? 19 : size === 'sm' ? 15 : 17} stroke={2} fill={icon === 'play'} />
  {/if}
  {#if children}<span class="label">{@render children()}</span>{/if}
  {#if trailingIcon}<Icon name={trailingIcon} size={15} stroke={2} />{/if}
</button>

<style>
  .btn {
    --h: 34px;
    display: inline-flex;
    align-items: center;
    justify-content: center;
    gap: 7px;
    height: var(--h);
    padding: 0 14px;
    border-radius: var(--radius-pill);
    border: none;
    font-weight: 600;
    font-size: 14px;
    letter-spacing: -0.005em;
    white-space: nowrap;
    transition:
      transform var(--dur-fast) var(--ease-out),
      background var(--dur-base) var(--ease-out),
      box-shadow var(--dur-base) var(--ease-out),
      opacity var(--dur-base);
  }
  .btn:active:not(:disabled) {
    transform: scale(0.97);
  }
  .btn:disabled {
    opacity: 0.45;
  }
  .sm {
    --h: 28px;
    padding: 0 11px;
    font-size: 13px;
    gap: 5px;
  }
  .lg {
    --h: 44px;
    padding: 0 22px;
    font-size: 15px;
  }
  .full {
    width: 100%;
  }
  .primary {
    background: var(--color-primary);
    color: var(--color-on-primary);
    box-shadow:
      0 1px 0 rgb(255 255 255 / 0.18) inset,
      0 6px 16px -6px color-mix(in srgb, var(--color-primary) 70%, transparent);
  }
  .primary:hover:not(:disabled) {
    background: color-mix(in srgb, var(--color-primary) 88%, var(--color-text));
  }
  .mode {
    background: var(--mode-accent, var(--color-primary));
    color: var(--mode-on, #fff);
    box-shadow: 0 8px 20px -8px color-mix(in srgb, var(--mode-accent, var(--color-primary)) 80%, transparent);
  }
  .mode:hover:not(:disabled) {
    filter: brightness(1.06);
  }
  .secondary {
    background: var(--color-fill);
    color: var(--color-text);
  }
  .secondary:hover:not(:disabled) {
    background: var(--color-fill-2);
  }
  .ghost {
    background: transparent;
    color: var(--color-text);
  }
  .ghost:hover:not(:disabled) {
    background: var(--color-hover);
  }
  .glass {
    background: rgb(20 20 40 / 0.28);
    color: #fff;
    backdrop-filter: blur(20px) saturate(1.6);
    -webkit-backdrop-filter: blur(20px) saturate(1.6);
    box-shadow: 0 0 0 0.5px rgb(255 255 255 / 0.25) inset;
  }
  .glass:hover:not(:disabled) {
    background: rgb(20 20 40 / 0.4);
  }
  .danger {
    background: color-mix(in srgb, var(--color-danger) 14%, transparent);
    color: var(--color-danger);
  }
  .danger:hover:not(:disabled) {
    background: color-mix(in srgb, var(--color-danger) 22%, transparent);
  }
  .spinner {
    width: 14px;
    height: 14px;
    border-radius: 50%;
    border: 2px solid currentColor;
    border-right-color: transparent;
    animation: yorin-spin 0.7s linear infinite;
  }
</style>
