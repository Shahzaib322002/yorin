<script lang="ts">
  import Icon from '$lib/ds/components/Icon.svelte';
  import { tooltip } from '$lib/ds/components/tooltip.svelte';
  import { setMode } from '$lib/commands';
  import { modes } from '$lib/nav';
  import { settings } from '$lib/settings/settings.svelte';

  /** Manga · Anime · Movies & TV. Each tile glows in its mode's colour; the highlight slides between them. */
  let { collapsed = false }: { collapsed?: boolean } = $props();
  const visible = $derived(modes.filter((m) => settings.value.enabledModes[m.id]));
  const index = $derived(
    Math.max(
      0,
      visible.findIndex((m) => m.id === settings.value.mode),
    ),
  );
</script>

{#if visible.length > 1}
  <div
    class="modes"
    class:collapsed
    role="radiogroup"
    aria-label="Mode"
    style:--n={visible.length}
    style:--i={index}
    style:--c="var(--mode-{settings.value.mode})"
  >
    <span class="hl" aria-hidden="true"></span>
    {#each visible as m, i (m.id)}
      <button
        type="button"
        role="radio"
        aria-checked={m.id === settings.value.mode}
        class:on={m.id === settings.value.mode}
        style:--mc="var(--mode-{m.id})"
        use:tooltip={{ text: m.label, shortcut: `Alt+${i + 1}`, side: collapsed ? 'right' : 'bottom' }}
        onclick={() => setMode(m.id)}
      >
        <Icon name={m.id} size={collapsed ? 18 : 17} stroke={2} />
        {#if !collapsed}<span>{m.short}</span>{/if}
      </button>
    {/each}
  </div>
{/if}

<style>
  .modes {
    position: relative;
    display: grid;
    grid-template-columns: repeat(var(--n), 1fr);
    gap: 2px;
    padding: 3px;
    border-radius: 13px;
    background: var(--color-fill);
    isolation: isolate;
  }
  .hl {
    position: absolute;
    z-index: -1;
    top: 3px;
    bottom: 3px;
    left: 3px;
    width: calc((100% - 6px - (var(--n) - 1) * 2px) / var(--n));
    border-radius: 10px;
    background: var(--color-elevated);
    box-shadow:
      0 1px 3px rgb(0 0 0 / 0.1),
      0 0 0 0.5px color-mix(in srgb, var(--c) 30%, transparent),
      0 6px 18px -8px color-mix(in srgb, var(--c) 70%, transparent);
    transform: translateX(calc(var(--i) * (100% + 2px)));
    transition:
      transform var(--dur-page) var(--ease-spring),
      box-shadow var(--dur-slow);
  }
  button {
    display: flex;
    flex-direction: column;
    align-items: center;
    justify-content: center;
    gap: 3px;
    height: 50px;
    padding: 0 2px;
    border: none;
    border-radius: 10px;
    background: none;
    color: var(--color-text-2);
    font-size: 11px;
    font-weight: 600;
    white-space: nowrap;
    transition: color var(--dur-base);
  }
  button:hover {
    color: var(--color-text);
  }
  button.on {
    color: var(--mc);
  }
  button.on span {
    color: var(--color-text);
  }
  .collapsed {
    grid-template-columns: 1fr;
    grid-template-rows: repeat(var(--n), 1fr);
  }
  .collapsed .hl {
    width: auto;
    right: 3px;
    height: calc((100% - 6px - (var(--n) - 1) * 2px) / var(--n));
    bottom: auto;
    transform: translateY(calc(var(--i) * (100% + 2px)));
  }
  .collapsed button {
    height: 40px;
  }
</style>
