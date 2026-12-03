<script lang="ts">
  import { keys } from '$lib/keys/scopes.svelte';
  import Icon from './Icon.svelte';
  import Kbd from './Kbd.svelte';
  import { menuState, type MenuItem } from './contextmenu.svelte';
  import { pop } from './motion';

  let el = $state<HTMLDivElement>();
  let pos = $state({ x: 0, y: 0 });
  let active = $state(-1);

  const actionable = $derived(
    menuState.items.map((it, i) => ('separator' in it || it.disabled ? -1 : i)).filter((i) => i >= 0),
  );

  $effect(() => {
    if (!menuState.open || !el) return;
    const w = el.offsetWidth;
    const h = el.offsetHeight;
    // Flip up when it doesn't fit below, then shift inside the window; a menu taller than the window scrolls.
    const y = menuState.y + h > window.innerHeight - 8 ? menuState.y - h : menuState.y;
    pos = {
      x: Math.max(8, Math.min(menuState.x, window.innerWidth - w - 8)),
      y: Math.max(8, Math.min(y, window.innerHeight - h - 8)),
    };
    active = -1;
    el.focus();
    const move = (d: number) => {
      const at = actionable.indexOf(active);
      active = actionable[(at + d + actionable.length) % actionable.length] ?? -1;
    };
    const popScope = keys.push(
      'menu',
      [
        { combo: 'Escape', run: () => menuState.close() },
        { combo: 'ArrowDown', run: () => move(1) },
        { combo: 'ArrowUp', run: () => move(-1) },
        { combo: 'Enter', run: () => active >= 0 && run(menuState.items[active]!) },
      ],
      { modal: true },
    );
    const outside = (e: MouseEvent) => !el?.contains(e.target as Node) && menuState.close();
    const blur = () => menuState.close();
    window.addEventListener('mousedown', outside, true);
    window.addEventListener('blur', blur);
    window.addEventListener('resize', blur);
    return () => {
      popScope();
      window.removeEventListener('mousedown', outside, true);
      window.removeEventListener('blur', blur);
      window.removeEventListener('resize', blur);
    };
  });

  function run(item: MenuItem) {
    if ('separator' in item || item.disabled) return;
    menuState.close();
    item.run();
  }
</script>

{#if menuState.open}
  <div
    bind:this={el}
    class="menu"
    role="menu"
    tabindex="-1"
    style:left="{pos.x}px"
    style:top="{pos.y}px"
    transition:pop={{ y: -4, scale: 0.98, duration: 220 }}
  >
    {#each menuState.items as item, i (i)}
      {#if 'separator' in item}
        <div class="sep" role="separator"></div>
      {:else}
        <button
          type="button"
          role="menuitem"
          class:danger={item.danger}
          class:active={active === i}
          disabled={item.disabled}
          onmouseenter={() => (active = i)}
          onclick={() => run(item)}
        >
          <span class="ic">
            {#if item.icon}<Icon name={item.icon} size={15} stroke={1.9} />{/if}
          </span>
          <span class="lbl">{item.label}</span>
          {#if item.shortcut}<Kbd combo={item.shortcut} />{/if}
        </button>
      {/if}
    {/each}
  </div>
{/if}

<style>
  .menu {
    position: fixed;
    z-index: 950;
    min-width: 220px;
    max-width: calc(100vw - 16px);
    max-height: calc(100vh - 16px);
    overflow-y: auto;
    overscroll-behavior: contain;
    padding: 5px;
    border-radius: 12px;
    background: color-mix(in srgb, var(--color-elevated) 88%, transparent);
    backdrop-filter: blur(28px) saturate(1.7);
    -webkit-backdrop-filter: blur(28px) saturate(1.7);
    box-shadow:
      var(--shadow-3),
      0 0 0 0.5px var(--color-separator);
    transform-origin: top left;
  }
  button {
    display: flex;
    align-items: center;
    gap: 8px;
    width: 100%;
    height: 30px;
    padding: 0 8px 0 6px;
    border: none;
    border-radius: 7px;
    background: none;
    font-size: 13px;
    text-align: left;
  }
  button.active {
    background: var(--color-primary);
    color: var(--color-on-primary);
  }
  button.active :global(kbd) {
    background: rgb(255 255 255 / 0.18);
    color: inherit;
    box-shadow: none;
  }
  button.danger {
    color: var(--color-danger);
  }
  button.danger.active {
    background: var(--color-danger);
    color: #fff;
  }
  button:disabled {
    opacity: 0.4;
  }
  .ic {
    width: 18px;
    display: grid;
    place-items: center;
    opacity: 0.85;
  }
  .lbl {
    flex: 1;
  }
  .sep {
    height: 1px;
    margin: 5px 8px;
    background: var(--color-separator);
  }
</style>
