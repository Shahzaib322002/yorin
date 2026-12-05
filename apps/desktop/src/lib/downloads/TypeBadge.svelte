<script lang="ts">
  import Icon from '$lib/ds/components/Icon.svelte';
  import { typeAccent, typeInfo, type DownloadType } from './view';

  /** The download's type (Movie, TV show, Anime, Manga) as a small tinted label with its icon. */
  let { type }: { type: DownloadType } = $props();
  const info = $derived(typeInfo(type));
</script>

<span class="type" style:--tint={typeAccent[type]}>
  <Icon name={info.icon} size={12} stroke={2.2} />{info.label}
</span>

<style>
  .type {
    display: inline-flex;
    align-items: center;
    gap: 4px;
    height: 20px;
    padding: 0 7px 0 6px;
    border-radius: var(--radius-pill);
    background: color-mix(in srgb, var(--tint) 14%, transparent);
    color: color-mix(in srgb, var(--tint) 82%, var(--color-text));
    font-size: 11px;
    font-weight: 650;
    letter-spacing: 0.01em;
    white-space: nowrap;
    flex: none;
  }
</style>
