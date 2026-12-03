<script lang="ts">
  import type { Snippet } from 'svelte';

  /**
   * A plain phone drawn in CSS (no maker's frame or logo) around a screenshot. `landscape` turns it sideways;
   * `peek` crops it to its top part with a fade, for small cards.
   */
  let {
    landscape = false,
    peek = false,
    children,
  }: { landscape?: boolean; peek?: boolean; children: Snippet } = $props();
</script>

<div class="phone" class:landscape class:peek>
  <div class="screen">{@render children()}</div>
</div>

<style>
  .phone {
    --bezel: 8px;
    position: relative;
    padding: var(--bezel);
    border-radius: calc(var(--bezel) * 5.4);
    background: linear-gradient(145deg, #3a3b52, #15162a 55%, #2b2c44);
    box-shadow:
      0 0 0 1px rgb(255 255 255 / 0.08) inset,
      0 30px 60px -20px rgb(0 0 0 / 0.55),
      0 12px 24px -12px rgb(0 0 0 / 0.4);
  }
  .screen {
    position: relative;
    overflow: hidden;
    border-radius: calc(var(--bezel) * 4.4);
    background: #000;
    /* Phone screens are 1080×2400 (9:20), sideways for the player. */
    aspect-ratio: 9 / 20;
  }
  .landscape .screen {
    aspect-ratio: 20 / 9;
  }
  .peek .screen {
    aspect-ratio: 9 / 11;
  }
  .peek {
    border-bottom-left-radius: 0;
    border-bottom-right-radius: 0;
    padding-bottom: 0;
  }
  .peek .screen {
    border-bottom-left-radius: 0;
    border-bottom-right-radius: 0;
  }
  .screen :global(img) {
    width: 100%;
    height: 100%;
    object-fit: cover;
    object-position: top;
  }
</style>
