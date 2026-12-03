<script lang="ts">
  import Icon from '$lib/ds/components/Icon.svelte';
  import IconSquare from '$lib/ds/components/IconSquare.svelte';

  /** A card choice with an icon, a title, a line of detail and a trailing state (iOS `OnboardingChoice`). */
  let {
    title,
    detail,
    icon,
    color,
    accessory = 'chevron',
    onclick,
  }: {
    title: string;
    detail: string;
    icon: string;
    color?: string;
    accessory?: 'chevron' | 'checked' | 'unchecked' | 'none';
    onclick: () => void;
  } = $props();
</script>

<button
  type="button"
  class="choice"
  class:checked={accessory === 'checked'}
  aria-pressed={accessory === 'checked' || accessory === 'unchecked' ? accessory === 'checked' : undefined}
  style:--c={color ?? 'var(--color-primary)'}
  {onclick}
>
  <IconSquare {icon} color={color ?? 'var(--color-primary)'} size={42} />
  <span class="text">
    <strong>{title}</strong>
    <span>{detail}</span>
  </span>
  <span class="acc" aria-hidden="true">
    {#if accessory === 'chevron'}<Icon name="forward" size={16} stroke={2.4} />
    {:else if accessory === 'checked'}<span class="ck"><Icon name="check" size={14} stroke={3.2} /></span>
    {:else if accessory === 'unchecked'}<span class="unck"></span>{/if}
  </span>
</button>

<style>
  .choice {
    display: flex;
    align-items: center;
    gap: 14px;
    width: 100%;
    padding: 16px;
    border: none;
    border-radius: 18px;
    background: var(--color-card);
    text-align: left;
    box-shadow: 0 0 0 0.5px var(--color-hairline);
    transition:
      transform var(--dur-fast) var(--ease-out),
      box-shadow var(--dur-base),
      background var(--dur-base);
  }
  .choice:hover {
    background: var(--color-elevated);
  }
  .choice:active {
    transform: scale(0.985);
  }
  .checked {
    box-shadow:
      0 0 0 2px var(--c),
      0 10px 24px -14px var(--c);
  }
  .text {
    flex: 1;
    display: flex;
    flex-direction: column;
    gap: 2px;
  }
  strong {
    font-size: 16px;
  }
  .text span {
    font-size: 13.5px;
    color: var(--color-text-2);
  }
  .acc {
    color: var(--color-text-3);
  }
  .ck {
    display: grid;
    place-items: center;
    width: 24px;
    height: 24px;
    border-radius: 50%;
    background: var(--c);
    color: #fff;
    animation: pop-in var(--dur-slow) var(--ease-spring);
  }
  .unck {
    display: block;
    width: 24px;
    height: 24px;
    border-radius: 50%;
    box-shadow: inset 0 0 0 2px var(--color-fill-2);
  }
  @keyframes pop-in {
    from {
      transform: scale(0.4);
      opacity: 0;
    }
  }
</style>
