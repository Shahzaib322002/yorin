<script lang="ts">
  /**
   * The bottom page slider, a sibling of the player's seek bar: a thin rail that thickens on hover, a knob,
   * bookmark ticks, and a bubble with the page number and its thumbnail. Right-to-left reading runs the rail
   * from the right. Dragging seeks live; the wheel steps a page.
   */
  let {
    total,
    current,
    rtl = false,
    srcs,
    bookmarks = [],
    onseek,
  }: {
    total: number;
    /** 0-based page indices on screen (two in a spread). */
    current: number[];
    rtl?: boolean;
    srcs: string[];
    bookmarks?: number[];
    onseek: (index: number) => void;
  } = $props();

  let track = $state<HTMLDivElement>();
  let hover = $state<number | null>(null);
  let dragging = $state(false);

  const last = $derived(current.length ? Math.max(...current) : 0);
  const fraction = $derived(total > 1 ? last / (total - 1) : 1);
  const pos = (i: number) => (total > 1 ? (i / (total - 1)) * 100 : 0);

  function at(e: PointerEvent | WheelEvent): number {
    const r = track!.getBoundingClientRect();
    let f = Math.max(0, Math.min(1, (e.clientX - r.left) / r.width));
    if (rtl) f = 1 - f;
    return Math.round(f * (total - 1));
  }

  function down(e: PointerEvent) {
    if (total < 2) return;
    track!.setPointerCapture(e.pointerId);
    dragging = true;
    onseek(at(e));
  }

  function move(e: PointerEvent) {
    hover = total > 1 ? at(e) : null;
    if (dragging) {
      const i = at(e);
      if (i !== last) onseek(i);
    }
  }

  function wheel(e: WheelEvent) {
    const d = Math.sign(e.deltaY || e.deltaX);
    if (d) onseek(Math.max(0, Math.min(total - 1, last + d)));
  }

  function key(e: KeyboardEvent) {
    const d = { ArrowRight: rtl ? -1 : 1, ArrowLeft: rtl ? 1 : -1 }[e.key as 'ArrowRight' | 'ArrowLeft'];
    if (!d) return;
    e.preventDefault();
    e.stopPropagation();
    onseek(Math.max(0, Math.min(total - 1, last + d)));
  }
</script>

<div
  class="track"
  class:rtl
  class:active={dragging}
  bind:this={track}
  role="slider"
  tabindex="0"
  aria-label="Page"
  aria-valuemin={1}
  aria-valuemax={total}
  aria-valuenow={last + 1}
  onpointerdown={down}
  onpointermove={move}
  onpointerup={() => (dragging = false)}
  onpointercancel={() => (dragging = false)}
  onpointerleave={() => (hover = null)}
  onwheel={wheel}
  onkeydown={key}
>
  <div class="rail">
    <div class="fill" style:transform="scaleX({fraction})"></div>
  </div>
  {#each bookmarks as b (b)}
    <span class="tick" style:left="{rtl ? 100 - pos(b) : pos(b)}%" aria-hidden="true"></span>
  {/each}
  <div class="knob" style:left="{rtl ? 100 - fraction * 100 : fraction * 100}%"></div>
  {#if hover != null}
    {@const src = srcs[hover]}
    <div class="bubble" style:left="{rtl ? 100 - pos(hover) : pos(hover)}%">
      {#if src}<img {src} alt="" loading="lazy" decoding="async" />{/if}
      <span>{hover + 1}</span>
    </div>
  {/if}
</div>

<style>
  .track {
    position: relative;
    flex: 1;
    height: 26px;
    display: flex;
    align-items: center;
    cursor: pointer;
    touch-action: none;
    outline: none;
  }
  .track:focus-visible .rail {
    box-shadow: 0 0 0 3px var(--color-focus);
  }
  .rail {
    position: relative;
    width: 100%;
    height: 4px;
    border-radius: 2px;
    background: rgb(255 255 255 / 0.2);
    overflow: hidden;
    transition: height var(--dur-fast) var(--ease-out);
  }
  .track:hover .rail,
  .track.active .rail {
    height: 6px;
  }
  .fill {
    position: absolute;
    inset: 0;
    background: #fff;
    transform-origin: left;
  }
  .rtl .fill {
    transform-origin: right;
  }
  .tick {
    position: absolute;
    top: 50%;
    width: 4px;
    height: 4px;
    margin: -10px 0 0 -2px;
    border-radius: 50%;
    background: var(--mode-accent, var(--color-primary));
    pointer-events: none;
  }
  .knob {
    position: absolute;
    top: 50%;
    width: 14px;
    height: 14px;
    margin: -7px 0 0 -7px;
    border-radius: 50%;
    background: #fff;
    box-shadow: 0 1px 6px rgb(0 0 0 / 0.45);
    transform: scale(0.6);
    opacity: 0;
    transition:
      transform var(--dur-fast) var(--ease-out),
      opacity var(--dur-fast) var(--ease-out);
  }
  .track:hover .knob,
  .track.active .knob,
  .track:focus-visible .knob {
    transform: scale(1);
    opacity: 1;
  }
  .bubble {
    position: absolute;
    bottom: 30px;
    display: grid;
    justify-items: center;
    gap: 6px;
    padding: 6px;
    transform: translateX(-50%);
    border-radius: 12px;
    background: rgb(18 18 22 / 0.94);
    border: 1px solid rgb(255 255 255 / 0.12);
    box-shadow: 0 10px 30px rgb(0 0 0 / 0.4);
    pointer-events: none;
  }
  .bubble img {
    display: block;
    width: 88px;
    max-height: 132px;
    object-fit: contain;
    border-radius: 6px;
    background: rgb(255 255 255 / 0.06);
  }
  .bubble span {
    padding: 0 4px 2px;
    font: 650 12px/1 var(--font-sans);
    font-variant-numeric: tabular-nums;
    color: #fff;
  }
</style>
