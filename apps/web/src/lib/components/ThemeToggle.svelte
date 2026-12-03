<script lang="ts">
  import Icon from './Icon.svelte';

  /** Flips light/dark and remembers the choice in this browser (static/theme-init.js applies it on load). */
  function toggle() {
    const root = document.documentElement;
    const current =
      root.dataset.theme ?? (matchMedia('(prefers-color-scheme: light)').matches ? 'light' : 'dark');
    const next = current === 'dark' ? 'light' : 'dark';
    root.dataset.theme = next;
    try {
      localStorage.setItem('yorin-theme', next);
    } catch {
      /* storage blocked: the choice lasts for this page only */
    }
  }
</script>

<button class="toggle" type="button" onclick={toggle} aria-label="Switch between light and dark">
  <span class="i sun"><Icon name="sun" size={19} /></span>
  <span class="i moon"><Icon name="moon" size={18} /></span>
</button>

<style>
  .toggle {
    position: relative;
    display: grid;
    place-items: center;
    width: 38px;
    height: 38px;
    border-radius: var(--radius-pill);
    border: 1px solid var(--color-hairline);
    background: var(--color-fill);
    color: var(--color-text-2);
    cursor: pointer;
    transition:
      color var(--dur-base),
      background-color var(--dur-base);
  }
  .toggle:hover {
    color: var(--color-text);
    background: var(--color-fill-2);
  }
  .i {
    grid-area: 1 / 1;
    display: grid;
    transition:
      opacity var(--dur-slow) var(--ease-out),
      transform var(--dur-slow) var(--ease-out);
  }
  /* Dark (default): offer the sun. */
  .moon {
    opacity: 0;
    transform: rotate(-60deg) scale(0.6);
  }
  :global(:root[data-theme='light']) .sun {
    opacity: 0;
    transform: rotate(60deg) scale(0.6);
  }
  :global(:root[data-theme='light']) .moon {
    opacity: 1;
    transform: none;
  }
  @media (prefers-color-scheme: light) {
    :global(:root:not([data-theme='dark'])) .sun {
      opacity: 0;
      transform: rotate(60deg) scale(0.6);
    }
    :global(:root:not([data-theme='dark'])) .moon {
      opacity: 1;
      transform: none;
    }
  }
  @media (prefers-reduced-motion: reduce) {
    .i {
      transition: none;
    }
  }
</style>
