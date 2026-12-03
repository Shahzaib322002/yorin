<script lang="ts">
  import type { Snippet } from 'svelte';

  /** A plain desktop window drawn in CSS (neutral title-bar dots, no OS branding) around a screenshot. */
  let { label = '', children }: { label?: string; children: Snippet } = $props();
</script>

<div class="window">
  <div class="bar" aria-hidden="true">
    <span class="dots"><i></i><i></i><i></i></span>
    {#if label}<span class="label">{label}</span>{/if}
  </div>
  <div class="screen">{@render children()}</div>
</div>

<style>
  .window {
    overflow: hidden;
    border-radius: 12px;
    background: #17182c;
    box-shadow:
      0 0 0 1px rgb(255 255 255 / 0.09),
      0 40px 80px -24px rgb(0 0 0 / 0.55),
      0 14px 30px -14px rgb(0 0 0 / 0.4);
  }
  .bar {
    position: relative;
    display: flex;
    align-items: center;
    height: 26px;
    padding: 0 12px;
    background: linear-gradient(#26273e, #1d1e33);
    border-bottom: 1px solid rgb(255 255 255 / 0.06);
  }
  .dots {
    display: flex;
    gap: 7px;
  }
  .dots i {
    width: 10px;
    height: 10px;
    border-radius: 50%;
    background: rgb(255 255 255 / 0.22);
  }
  .label {
    position: absolute;
    left: 50%;
    transform: translateX(-50%);
    font-size: 11px;
    font-weight: 500;
    color: rgb(255 255 255 / 0.55);
    white-space: nowrap;
  }
  /* Desktop captures are 1440×900 (16:10). */
  .screen {
    aspect-ratio: 16 / 10;
    background: #0f1030;
  }
  .screen :global(img) {
    width: 100%;
    height: 100%;
    object-fit: cover;
  }
</style>
