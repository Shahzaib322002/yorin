<script lang="ts">
  let {
    width = '100%',
    height = '14px',
    radius = 'var(--radius-sm)',
    ratio,
  }: { width?: string; height?: string; radius?: string; ratio?: string } = $props();
</script>

<span
  class="sk"
  style:width
  style:height={ratio ? 'auto' : height}
  style:aspect-ratio={ratio}
  style:border-radius={radius}
  aria-hidden="true"
></span>

<style>
  .sk {
    display: block;
    background: linear-gradient(90deg, var(--color-fill) 25%, var(--color-fill-2) 37%, var(--color-fill) 63%);
    background-size: 400% 100%;
    animation: yorin-shimmer 1.6s ease infinite;
    /* Skeletons appear only after 150 ms (plan §1.12). */
    opacity: 0;
    animation:
      yorin-shimmer 1.6s ease infinite,
      sk-in var(--dur-base) 150ms forwards;
  }
  @keyframes sk-in {
    to {
      opacity: 1;
    }
  }
</style>
