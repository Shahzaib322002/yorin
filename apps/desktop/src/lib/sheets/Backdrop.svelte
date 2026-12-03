<script lang="ts">
  /**
   * Soft colour glows that drift and take the page's tint (the iOS `ShowcaseBackdrop`). Drawn as radial
   * gradients, not `filter: blur()`: WebKit renders big blurred layers in tiles, which showed as flickering
   * rectangles with hard edges behind the welcome screens.
   */
  let { tint, tick = 0, intensity = 1 }: { tint: string; tick?: number; intensity?: number } = $props();
  const even = $derived(tick % 2 === 0);
</script>

<div class="bd" aria-hidden="true" style:--tint={tint} style:--k={intensity}>
  <span class="b1" class:even></span>
  <span class="b2" class:even></span>
  <span class="b3" class:even></span>
</div>

<style>
  .bd {
    --glow: var(--tint);
    position: absolute;
    inset: 0;
    overflow: hidden;
    pointer-events: none;
  }
  span {
    position: absolute;
    border-radius: 50%;
    background: radial-gradient(closest-side, var(--glow), transparent);
    transition:
      transform 1.6s var(--ease-in-out),
      --glow 0.9s var(--ease-in-out);
  }
  .b1 {
    width: 620px;
    height: 620px;
    top: -290px;
    left: 4%;
    opacity: calc(0.38 * var(--k));
    transform: translateX(-30px);
  }
  .b1.even {
    transform: translateX(40px);
  }
  .b2 {
    width: 520px;
    height: 520px;
    top: 34%;
    right: -200px;
    opacity: calc(0.24 * var(--k));
  }
  .b2.even {
    transform: translate(-50px, 20px);
  }
  .b3 {
    width: 440px;
    height: 440px;
    bottom: -220px;
    left: 30%;
    opacity: calc(0.16 * var(--k));
  }
  .b3.even {
    transform: translateX(60px);
  }
</style>
