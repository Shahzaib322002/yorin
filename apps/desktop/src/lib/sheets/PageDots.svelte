<script lang="ts">
  /** Capsule page dots, the current one stretched (iOS showcase style). Click to jump. */
  let { count, index, onselect }: { count: number; index: number; onselect?: (i: number) => void } = $props();
</script>

<div class="dots" role="tablist" aria-label="Page {index + 1} of {count}">
  {#each Array.from({ length: count }, (_, i) => i) as i (i)}
    <button
      type="button"
      role="tab"
      aria-selected={i === index}
      aria-label="Page {i + 1}"
      class:on={i === index}
      tabindex="-1"
      onclick={() => onselect?.(i)}
    ></button>
  {/each}
</div>

<style>
  .dots {
    display: flex;
    gap: 7px;
    justify-content: center;
  }
  button {
    width: 7px;
    height: 7px;
    padding: 0;
    border: none;
    border-radius: 4px;
    background: var(--color-fill-2);
    transition:
      width var(--dur-slow) var(--ease-spring),
      background var(--dur-base);
  }
  button.on {
    width: 22px;
    background: var(--dots-on, var(--color-primary));
  }
</style>
