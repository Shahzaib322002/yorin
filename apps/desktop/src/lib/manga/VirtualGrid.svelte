<script lang="ts" generics="T">
  import { untrack, type Snippet } from 'svelte';

  /**
   * A windowed grid: only the rows near the viewport are in the DOM, so long lists (a 900-chapter series, a
   * source browsed for pages) stay light. Rows have a fixed height worked out from the column width; the
   * scroll container is the nearest scrolling ancestor (the app's `main`). `onend` fires near the bottom,
   * for infinite scroll.
   */
  let {
    items,
    key,
    minWidth,
    rowHeight,
    gap = [24, 20],
    overscan = 3,
    columns,
    onend,
    item,
  }: {
    items: T[];
    key: (t: T) => string | number;
    minWidth: number;
    rowHeight: (colWidth: number) => number;
    /** [row gap, column gap] in px. */
    gap?: [number, number];
    overscan?: number;
    /** A fixed column count (else as many as fit `minWidth`). */
    columns?: number;
    onend?: () => void;
    item: Snippet<[T, number]>;
  } = $props();

  let el = $state<HTMLDivElement>();
  let width = $state(0);
  let offset = $state(0);
  let viewport = $state(900);

  const cols = $derived(columns ?? Math.max(1, Math.floor((width + gap[1]) / (minWidth + gap[1]))));
  const colWidth = $derived(width ? (width - (cols - 1) * gap[1]) / cols : minWidth);
  const rh = $derived(Math.round(rowHeight(colWidth)));
  const stride = $derived(rh + gap[0]);
  const rows = $derived(Math.ceil(items.length / cols));
  const first = $derived(Math.max(0, Math.floor(offset / stride) - overscan));
  const last = $derived(Math.min(rows, Math.ceil((offset + viewport) / stride) + overscan));
  const visible = $derived(items.slice(first * cols, last * cols));
  const total = $derived(rows ? rows * stride - gap[0] : 0);

  function scrollParent(node: HTMLElement): HTMLElement | null {
    let p = node.parentElement;
    while (p) {
      const oy = getComputedStyle(p).overflowY;
      if (oy === 'auto' || oy === 'scroll') return p;
      p = p.parentElement;
    }
    return null;
  }

  $effect(() => {
    const node = el;
    if (!node) return;
    const scroller = scrollParent(node);
    const measure = () => {
      const top = scroller ? scroller.getBoundingClientRect().top : 0;
      offset = top - node.getBoundingClientRect().top;
      viewport = scroller ? scroller.clientHeight : window.innerHeight;
    };
    const ro = new ResizeObserver(() => {
      width = node.clientWidth;
      measure();
    });
    ro.observe(node);
    const target: HTMLElement | Window = scroller ?? window;
    target.addEventListener('scroll', measure, { passive: true });
    window.addEventListener('resize', measure);
    width = node.clientWidth;
    measure();
    return () => {
      ro.disconnect();
      target.removeEventListener('scroll', measure);
      window.removeEventListener('resize', measure);
    };
  });

  $effect(() => {
    if (onend && rows > 0 && last >= rows - 1) untrack(() => onend());
  });
</script>

<div bind:this={el} class="vgrid" style:height="{total}px">
  <div
    class="win"
    style:top="{first * stride}px"
    style:grid-template-columns="repeat({cols}, minmax(0, 1fr))"
    style:grid-auto-rows="{rh}px"
    style:gap="{gap[0]}px {gap[1]}px"
  >
    {#each visible as it, i (key(it))}
      {@render item(it, first * cols + i)}
    {/each}
  </div>
</div>

<style>
  .vgrid {
    position: relative;
    width: 100%;
  }
  .win {
    position: absolute;
    left: 0;
    right: 0;
    display: grid;
  }
</style>
