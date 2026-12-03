<script lang="ts">
  import Icon from './Icon.svelte';
  /** The iOS Settings look: a white glyph on a rounded square of its own colour (`SettingsIcon`). */
  let { icon, color = 'blue', size = 28 }: { icon: string; color?: string; size?: number } = $props();
  const bg = $derived(color.startsWith('#') || color.startsWith('var') ? color : `var(--sys-${color})`);
</script>

<span class="sq" style:--bg={bg} style:--s="{size}px" aria-hidden="true">
  <Icon name={icon} size={Math.round(size * 0.56)} stroke={2.1} />
</span>

<style>
  .sq {
    display: inline-grid;
    place-items: center;
    flex: none;
    width: var(--s);
    height: var(--s);
    border-radius: calc(var(--s) * 0.26);
    color: #fff;
    background: linear-gradient(180deg, color-mix(in srgb, var(--bg) 82%, #fff), var(--bg));
    box-shadow: 0 1px 2px rgb(0 0 0 / 0.12);
  }
</style>
