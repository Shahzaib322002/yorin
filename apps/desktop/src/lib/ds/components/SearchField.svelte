<script lang="ts">
  import Icon from './Icon.svelte';
  let {
    value = $bindable(''),
    placeholder = 'Search',
    size = 'md',
    autofocus = false,
    el = $bindable(),
    onkeydown,
  }: {
    value?: string;
    placeholder?: string;
    size?: 'md' | 'lg';
    autofocus?: boolean;
    el?: HTMLInputElement;
    onkeydown?: (e: KeyboardEvent) => void;
  } = $props();

  $effect(() => {
    if (autofocus) el?.focus();
  });
</script>

<div class="search {size}">
  <Icon name="search" size={size === 'lg' ? 20 : 16} stroke={2} />
  <input
    bind:this={el}
    bind:value
    type="search"
    {placeholder}
    aria-label={placeholder}
    spellcheck="false"
    {onkeydown}
  />
  {#if value}
    <button type="button" class="clear" aria-label="Clear search" onclick={() => ((value = ''), el?.focus())}>
      <Icon name="close" size={12} stroke={2.6} />
    </button>
  {/if}
</div>

<style>
  .search {
    display: flex;
    align-items: center;
    gap: 8px;
    height: 34px;
    padding: 0 10px;
    border-radius: 10px;
    background: var(--color-fill);
    color: var(--color-text-3);
    transition:
      background var(--dur-fast),
      box-shadow var(--dur-fast);
  }
  .search:focus-within {
    background: var(--color-card);
    box-shadow:
      inset 0 0 0 1px var(--color-primary),
      0 0 0 3px var(--color-primary-soft);
  }
  .lg {
    height: 52px;
    padding: 0 16px;
    gap: 12px;
    border-radius: 14px;
  }
  input {
    flex: 1;
    min-width: 0;
    height: 100%;
    border: none;
    background: none;
    color: var(--color-text);
  }
  .lg input {
    font-size: 19px;
    font-weight: 500;
  }
  input::placeholder {
    color: var(--color-text-3);
  }
  input::-webkit-search-cancel-button {
    display: none;
  }
  .clear {
    display: grid;
    place-items: center;
    width: 18px;
    height: 18px;
    border-radius: 50%;
    border: none;
    background: var(--color-text-3);
    color: var(--color-bg);
  }
</style>
