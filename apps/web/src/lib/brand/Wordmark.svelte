<script lang="ts">
  /** Copied from apps/desktop/src/lib/ds/brand. The "Yorin" wordmark (brand pack, wordmark.svg): letters in `currentColor`, the star always in the accent. */
  let { height = 28, label = 'Yorin' }: { height?: number; label?: string } = $props();
</script>

<svg viewBox="-1.8 -74 230.4 79" style:height="{height}px" style:width="auto" role="img" aria-label={label}>
  <path
    d="M29.5 -28 2.2 -70H15.5L36.8 -36.5H30.6L51.9 -70H65L37.5 -28ZM27.9 0V-35.2H39.4V0Z"
    fill="currentColor"
  />
  <path
    d="M54.57,-23.47a25.65,25.65 0 1,0 51.31,0a25.65,25.65 0 1,0 -51.31,0ZM65.89,-27.54a18.4,18.4 0 1,0 36.8,0a18.4,18.4 0 1,0 -36.8,0Z"
    fill="currentColor"
    fill-rule="evenodd"
  />
  <path
    d="M115 0V-48H126V0ZM126 -26.7 122.2 -28.6Q122.2 -37.7 126.25 -43.35Q130.3 -49 138.5 -49Q142.1 -49 145 -47.7Q147.9 -46.4 150.4 -43.5L143.2 -36.1Q141.9 -37.5 140.3 -38.1Q138.7 -38.7 136.6 -38.7Q132 -38.7 129 -35.8Q126 -32.9 126 -26.7Z"
    fill="currentColor"
  />
  <path d="M157.5 0V-48H168.5V0Z" fill="currentColor" />
  <path
    d="M163.1,-77.6C165.27,-67.02 165.27,-67.02 175.84,-64.86C165.27,-62.69 165.27,-62.69 163.1,-52.12C160.93,-62.69 160.93,-62.69 150.36,-64.86C160.93,-67.02 160.93,-67.02 163.1,-77.6Z"
    fill="var(--wm-star, #FFC27A)"
  />
  <path
    d="M213.6 0V-27.7Q213.6 -32.5 210.55 -35.6Q207.5 -38.7 202.72 -38.7Q199.47 -38.7 196.99 -37.3Q194.5 -35.9 193.1 -33.4Q191.7 -30.9 191.7 -27.7L187.4 -30.1Q187.4 -35.6 189.8 -39.85Q192.2 -44.1 196.44 -46.55Q200.68 -49 206.04 -49Q211.4 -49 215.6 -46.25Q219.8 -43.5 222.2 -39.15Q224.6 -34.8 224.6 -30.1V0ZM180.7 0V-48H191.7V0Z"
    fill="currentColor"
  />
</svg>

<style>
  svg {
    display: block;
    overflow: visible;
  }
</style>
