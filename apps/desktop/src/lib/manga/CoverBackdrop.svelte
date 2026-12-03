<script lang="ts">
  /**
   * A soft wash of the cover's colours behind a header, without `filter: blur()`: the cover is drawn into a
   * tiny canvas and stretched, so the browser's smoothing does the blurring for free (no WebKit tile flicker).
   */
  let { src }: { src: string | null } = $props();
  let canvas = $state<HTMLCanvasElement>();
  let ready = $state(false);

  $effect(() => {
    const c = canvas;
    if (!c || !src) return;
    ready = false;
    const img = new Image();
    img.decoding = 'async';
    img.onload = () => {
      const ctx = c.getContext('2d');
      if (!ctx) return;
      // Cover-crop the middle of the image into the canvas.
      const r = c.width / c.height;
      const ir = img.width / img.height;
      const sw = ir > r ? img.height * r : img.width;
      const sh = ir > r ? img.height : img.width / r;
      ctx.drawImage(img, (img.width - sw) / 2, (img.height - sh) / 2, sw, sh, 0, 0, c.width, c.height);
      ready = true;
    };
    img.src = src;
    return () => {
      img.onload = null;
    };
  });
</script>

<canvas bind:this={canvas} width="12" height="8" class:ready aria-hidden="true"></canvas>

<style>
  canvas {
    width: 100%;
    height: 100%;
    display: block;
    opacity: 0;
    transition: opacity 0.6s var(--ease-out);
  }
  canvas.ready {
    opacity: 1;
  }
</style>
