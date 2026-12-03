<script lang="ts">
  import Icon from '$lib/ds/components/Icon.svelte';
  import { themeFor } from '$lib/ds/tokens/theme.ts';
  import type { PaletteDef } from '$lib/ds/tokens/palettes.ts';

  /** A palette swatch: a tiny window in that theme (background, card, accent), as the iOS theme picker. */
  let {
    def,
    scheme,
    black = false,
    selected,
    onselect,
  }: {
    def: PaletteDef;
    scheme: 'light' | 'dark';
    black?: boolean;
    selected: boolean;
    onselect: () => void;
  } = $props();
  const v = $derived(themeFor(def.id, scheme, black));
  const name = $derived(scheme === 'dark' ? def.darkName : def.lightName);
  const lightOnly = $derived(scheme === 'dark' && !def.dark);
</script>

<button
  type="button"
  class="pc"
  class:selected
  aria-pressed={selected}
  onclick={onselect}
  title={lightOnly ? `${name} (light only)` : name}
>
  <span class="win" style:background={v['color-bg']} style:color={v['color-text']}>
    <span class="side" style:background={v['color-sidebar']}>
      <i style:background={v['color-primary']}></i><i></i><i></i>
    </span>
    <span class="main">
      <span class="card" style:background={v['color-card']}>
        <span class="bar" style:background={v['color-primary']}></span>
        <span class="txt"></span>
        <span class="txt short"></span>
      </span>
      <span class="btn" style:background={v['color-primary']}></span>
    </span>
    {#if selected}<span
        class="check"
        style:background={v['color-primary']}
        style:color={v['color-on-primary']}
      >
        <Icon name="check" size={11} stroke={3.2} />
      </span>{/if}
  </span>
  <span class="name">{name}</span>
</button>

<style>
  .pc {
    display: flex;
    flex-direction: column;
    gap: 7px;
    padding: 0;
    border: none;
    background: none;
    text-align: left;
  }
  .win {
    position: relative;
    display: flex;
    height: 74px;
    border-radius: 12px;
    overflow: hidden;
    box-shadow:
      0 0 0 0.5px var(--color-separator),
      var(--shadow-1);
    transition:
      box-shadow var(--dur-base),
      transform var(--dur-slow) var(--ease-spring);
  }
  .pc:hover .win {
    transform: translateY(-2px);
  }
  .selected .win {
    box-shadow:
      0 0 0 2px var(--color-bg),
      0 0 0 4px var(--color-primary);
  }
  .side {
    width: 28%;
    display: flex;
    flex-direction: column;
    gap: 5px;
    padding: 9px 6px;
  }
  .side i {
    height: 5px;
    border-radius: 3px;
    background: currentColor;
    opacity: 0.18;
  }
  .side i:first-child {
    opacity: 1;
  }
  .main {
    flex: 1;
    padding: 9px;
    display: flex;
    flex-direction: column;
    gap: 6px;
  }
  .card {
    flex: 1;
    border-radius: 6px;
    padding: 6px;
    display: flex;
    flex-direction: column;
    gap: 4px;
  }
  .bar {
    width: 40%;
    height: 4px;
    border-radius: 2px;
  }
  .txt {
    height: 3px;
    border-radius: 2px;
    background: currentColor;
    opacity: 0.25;
  }
  .short {
    width: 60%;
  }
  .btn {
    align-self: flex-end;
    width: 34%;
    height: 9px;
    border-radius: 5px;
  }
  .check {
    position: absolute;
    top: 6px;
    right: 6px;
    display: grid;
    place-items: center;
    width: 18px;
    height: 18px;
    border-radius: 50%;
  }
  .name {
    font-size: 12.5px;
    font-weight: 500;
    color: var(--color-text-2);
    padding-left: 2px;
  }
  .selected .name {
    color: var(--color-text);
    font-weight: 600;
  }
</style>
