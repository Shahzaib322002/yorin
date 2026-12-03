<script lang="ts">
  import Icon from '$lib/ds/components/Icon.svelte';
  import { seedHue } from '$lib/ds/tokens/color';

  /** An extension or source icon: its image, a folder for Local, else a lettered tile. */
  let {
    src,
    name,
    local = false,
    size = 36,
  }: { src: string | null; name: string; local?: boolean; size?: number } = $props();
  let failed = $state(false);
</script>

<span class="icon" style:--s="{size}px" style:--h={Math.round(seedHue(name) * 360)} aria-hidden="true">
  {#if local}
    <span class="tile local"><Icon name="folder" size={size * 0.5} stroke={2} /></span>
  {:else if src && !failed}
    <img {src} alt="" draggable="false" onerror={() => (failed = true)} />
  {:else}
    <span class="tile">{name.slice(0, 1).toUpperCase()}</span>
  {/if}
</span>

<style>
  .icon {
    width: var(--s);
    height: var(--s);
    flex: none;
    border-radius: calc(var(--s) * 0.26);
    overflow: hidden;
    box-shadow: 0 0 0 0.5px var(--color-hairline);
  }
  img {
    width: 100%;
    height: 100%;
    object-fit: cover;
  }
  .tile {
    width: 100%;
    height: 100%;
    display: grid;
    place-items: center;
    background: hsl(var(--h) 50% 45%);
    color: #fff;
    font-weight: 800;
    font-size: calc(var(--s) * 0.46);
  }
  .tile.local {
    background: var(--color-fill-2);
    color: var(--color-text-2);
  }
</style>
