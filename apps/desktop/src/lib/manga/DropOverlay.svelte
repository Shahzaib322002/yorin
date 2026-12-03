<script lang="ts">
  import Icon from '$lib/ds/components/Icon.svelte';
  import { fadeFast } from '$lib/ds/components/motion';

  /** Shown while files are dragged over the window. Flat colour, no blur (WebKit tiles flicker under blur). */
  let { active }: { active: boolean } = $props();
</script>

{#if active}
  <div class="drop" transition:fadeFast aria-hidden="true">
    <div class="frame">
      <span class="ic"><Icon name="upload" size={30} stroke={1.8} /></span>
      <strong>Drop to bring it in</strong>
      <span>A backup (.tachibk) restores your library · comics (.cbz, .zip, folders) go to Local</span>
    </div>
  </div>
{/if}

<style>
  .drop {
    position: fixed;
    inset: 0;
    z-index: 800;
    padding: 18px;
    background: color-mix(in srgb, var(--color-bg) 78%, transparent);
    pointer-events: none;
  }
  .frame {
    height: 100%;
    display: flex;
    flex-direction: column;
    align-items: center;
    justify-content: center;
    gap: 8px;
    border-radius: var(--radius-xl);
    border: 2px dashed color-mix(in srgb, var(--mode-accent, var(--color-primary)) 70%, transparent);
    background: color-mix(in srgb, var(--mode-accent, var(--color-primary)) 7%, transparent);
    text-align: center;
  }
  .ic {
    width: 64px;
    height: 64px;
    border-radius: 50%;
    display: grid;
    place-items: center;
    margin-bottom: 6px;
    background: color-mix(in srgb, var(--mode-accent, var(--color-primary)) 18%, transparent);
    color: var(--mode-accent, var(--color-primary));
  }
  strong {
    font-size: 20px;
    font-weight: 700;
  }
  span {
    font-size: 13.5px;
    color: var(--color-text-2);
  }
</style>
