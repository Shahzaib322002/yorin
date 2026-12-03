<script lang="ts">
  import { onMount, untrack } from 'svelte';
  import { reducedMotion } from '$lib/ds/components/motion';
  import { prefetch } from './prefetch';
  import TransitionCard from './TransitionCard.svelte';
  import type { ReaderItem } from './types';
  import { StripLayout, anchorScroll, isNotchedWheel, lerpFactor } from './virtual';

  /**
   * The long strip (webtoon), virtualised (plan §4.1). Only items within about two screens of the viewport are
   * mounted, positioned with transforms in a container as tall as the whole strip. Heights come from the page
   * sizes when known, an estimate otherwise, and the real size on load; a change above the viewport moves the
   * scroll position with it so nothing jumps. Scroll work is batched per animation frame: one `scrollTop` read,
   * state written only when the mounted range or the current page changes. Mouse wheels are eased (a per-frame
   * lerp); trackpads keep their native momentum.
   */
  let {
    items,
    widthPct,
    gap,
    filter,
    smoothWheel,
    startIndex = 0,
    onpage,
    onzoom,
    onuser,
    onopen,
    onexit,
    ontap,
  }: {
    items: ReaderItem[];
    widthPct: number;
    gap: number;
    filter: string;
    smoothWheel: boolean;
    startIndex?: number;
    /** The item being read changed; `atEnd` when the strip's bottom is in view. */
    onpage?: (index: number, atEnd: boolean) => void;
    /** ⌘/Ctrl+wheel or a pinch: a zoom factor (the reader maps it to the strip width). */
    onzoom?: (factor: number) => void;
    /** The reader took over (wheel, drag, click): stops auto-scroll. */
    onuser?: () => void;
    onopen?: (dir: 'prev' | 'next') => void;
    onexit?: () => void;
    /** A plain click on the strip (not on a control): toggles the chrome. */
    ontap?: () => void;
  } = $props();

  const PREV_CARD = 120;
  const NEXT_CARD = 420;

  let scroller = $state<HTMLDivElement>();
  let track = $state<HTMLDivElement>();
  let vw = $state(0);
  let vh = $state(0);
  /** Bumped whenever the layout's heights or offsets change. */
  let version = $state(0);
  let range = $state({ start: 0, end: -1 });
  let loaded = $state<Record<string, boolean>>({});

  const contentWidth = $derived(Math.max(1, Math.round((vw * widthPct) / 100)));
  // Built once per item list; width and gap changes resize it in place (keeping measurements).
  const layout = $derived(
    new StripLayout(
      items.map((it) =>
        it.kind === 'page'
          ? {
              aspect: it.page.width && it.page.height ? it.page.height / it.page.width : null,
            }
          : { fixed: it.dir === 'prev' ? PREV_CARD : NEXT_CARD },
      ),
      untrack(() => contentWidth),
      untrack(() => gap),
    ),
  );

  const mounted = $derived.by(() => {
    void version;
    const out: { i: number; item: ReaderItem; top: number; h: number }[] = [];
    for (let i = Math.max(0, range.start); i <= range.end && i < items.length; i++) {
      out.push({ i, item: items[i]!, top: layout.offsets[i]!, h: layout.heights[i]! });
    }
    return out;
  });
  const total = $derived.by(() => {
    void version;
    return layout.total;
  });
  const left = $derived(Math.max(0, (vw - contentWidth) / 2));

  // ── Frame-batched scroll bookkeeping ──────────────────────────────────────────────────────────────
  let frame = 0;
  let current = -1;
  let atEnd = false;
  let pendingMeasures: { i: number; aspect: number }[] = [];

  /** Bumps the layout version and sizes the track now, so a scroll position written next is not clamped. */
  function relayout() {
    version++;
    if (track) track.style.height = `${layout.total}px`;
  }

  function schedule() {
    if (!frame) frame = requestAnimationFrame(update);
  }

  function update() {
    frame = 0;
    const el = scroller;
    if (!el || !vh) return;
    let top = el.scrollTop;
    // Apply image measurements first, anchoring the scroll position, then write it once.
    if (pendingMeasures.length) {
      let next = top;
      for (const m of pendingMeasures) {
        const itemTop = layout.offsets[m.i] ?? 0;
        const { before, after } = layout.measure(m.i, m.aspect);
        if (before !== after) next = anchorScroll(next, itemTop, before, after);
      }
      pendingMeasures = [];
      relayout();
      if (Math.abs(next - top) >= 0.5) {
        el.scrollTop = next;
        if (easing) {
          easePos += next - top;
          easeTarget += next - top;
        }
        top = next;
      }
    }
    // Remount only when the comfort zone (−1…+2 screens) leaves the mounted range (−2…+3 screens).
    const need = layout.range(top - vh, top + vh * 2);
    if (need.start < range.start || need.end > range.end || range.end < 0) {
      const r = layout.range(top - vh * 2, top + vh * 3);
      if (r.start !== range.start || r.end !== range.end) range = r;
      prefetchAhead(r.end, top + vh * 5);
    }
    const idx = layout.indexAt(top + vh * 0.4);
    const end = top + vh >= layout.total - 2;
    if (idx !== current || end !== atEnd) {
      current = idx;
      atEnd = end;
      onpage?.(idx, end);
    }
  }

  /** Decodes the next screenfuls beyond the mounted range so they appear ready. */
  function prefetchAhead(from: number, until: number) {
    for (let i = from + 1; i < items.length && (layout.offsets[i] ?? Infinity) < until; i++) {
      const it = items[i]!;
      if (it.kind !== 'page') continue;
      void prefetch(it.page.src).then((size) => {
        if (size && !layout.known(i)) measure(i, size.w, size.h);
      });
    }
  }

  function measure(i: number, w: number, h: number) {
    if (!(w > 0 && h > 0)) return;
    pendingMeasures.push({ i, aspect: h / w });
    schedule();
  }

  function onload(i: number, key: string, e: Event) {
    const img = e.currentTarget as HTMLImageElement;
    loaded[key] = true;
    if (!layout.known(i)) measure(i, img.naturalWidth, img.naturalHeight);
  }

  let started = false;

  // Width/gap changes: keep the same point of the same page at the top.
  $effect(() => {
    const w = contentWidth;
    const g = gap;
    const el = untrack(() => scroller);
    if (!el || !vw) return;
    untrack(() => {
      const top = el.scrollTop;
      const i = layout.indexAt(top);
      const frac = (top - layout.offsets[i]!) / Math.max(1, layout.heights[i]!);
      layout.resize(w, g);
      relayout();
      if (!started) {
        // First real size: start where the reader left off.
        started = true;
        el.scrollTop = layout.offsets[Math.max(0, Math.min(items.length - 1, startIndex))] ?? 0;
      } else {
        el.scrollTop = layout.offsets[i]! + frac * layout.heights[i]!;
      }
      range = { start: 0, end: -1 };
      schedule();
    });
  });

  // ── Eased wheel, Space paging, auto-scroll ────────────────────────────────────────────────────────
  let easing = false;
  let easePos = 0;
  let easeTarget = 0;
  let easeLast = 0;
  let easeRaf = 0;

  function maxTop() {
    return Math.max(0, layout.total - vh);
  }

  function easeTo(target: number) {
    const el = scroller;
    if (!el) return;
    const t = Math.max(0, Math.min(maxTop(), target));
    if (reducedMotion()) {
      stopEase();
      el.scrollTop = t;
      return;
    }
    if (!easing) {
      easePos = el.scrollTop;
      easeLast = performance.now();
      easing = true;
      easeRaf = requestAnimationFrame(easeTick);
    }
    easeTarget = t;
  }

  function easeTick(now: number) {
    const el = scroller;
    if (!el || !easing) return;
    const dt = Math.min(64, now - easeLast);
    easeLast = now;
    easePos += (easeTarget - easePos) * lerpFactor(0.16, dt);
    if (Math.abs(easeTarget - easePos) < 0.5) {
      easePos = easeTarget;
      easing = false;
    }
    el.scrollTop = easePos;
    if (easing) easeRaf = requestAnimationFrame(easeTick);
  }

  function stopEase() {
    easing = false;
    cancelAnimationFrame(easeRaf);
  }

  function wheel(e: WheelEvent) {
    if (e.ctrlKey || e.metaKey) {
      e.preventDefault();
      onzoom?.(Math.exp(-Math.max(-60, Math.min(60, e.deltaY)) * 0.01));
      return;
    }
    onuser?.();
    if (!smoothWheel || reducedMotion() || !isNotchedWheel(e)) {
      stopEase();
      return;
    }
    e.preventDefault();
    const d = e.deltaMode === 1 ? e.deltaY * 40 : e.deltaMode === 2 ? e.deltaY * vh : e.deltaY;
    easeTo((easing ? easeTarget : scroller!.scrollTop) + d);
  }

  /** Space / Shift+Space / Page keys: 90% of the viewport. */
  export function page(dir: 1 | -1) {
    const base = easing ? easeTarget : (scroller?.scrollTop ?? 0);
    easeTo(base + dir * vh * 0.9);
  }

  /** Arrow keys: a short eased step. */
  export function nudge(dir: 1 | -1) {
    const base = easing ? easeTarget : (scroller?.scrollTop ?? 0);
    easeTo(base + dir * Math.max(80, vh * 0.15));
  }

  export function scrollToIndex(i: number) {
    const el = scroller;
    if (!el) return;
    stopEase();
    const idx = Math.max(0, Math.min(items.length - 1, i));
    el.scrollTop = layout.offsets[idx] ?? 0;
    schedule();
  }

  /** The item index for a page index (pages sit after an optional "previous chapter" card). */
  export function indexOfPage(pageIndex: number): number {
    return items.findIndex((it) => it.kind === 'page' && it.page.index === pageIndex);
  }

  let autoRaf = 0;
  let autoLast = 0;
  let autoPending = 0;

  /** Auto-scroll at `pxPerSecond` (iOS `ReaderAutoScroll`); `onend` fires at the bottom. 0 stops. */
  export function autoScroll(pxPerSecond: number, onend?: () => void) {
    cancelAnimationFrame(autoRaf);
    autoPending = 0;
    if (!(pxPerSecond > 0)) return;
    stopEase();
    autoLast = performance.now();
    const dpr = window.devicePixelRatio || 1;
    const tick = (now: number) => {
      const el = scroller;
      if (!el) return;
      const dt = Math.min(100, now - autoLast) / 1000;
      autoLast = now;
      autoPending += pxPerSecond * dt;
      const step = Math.floor(autoPending * dpr) / dpr;
      if (step > 0) {
        autoPending -= step;
        if (el.scrollTop >= maxTop() - 0.5) {
          onend?.();
          return;
        }
        el.scrollTop = Math.min(maxTop(), el.scrollTop + step);
      }
      autoRaf = requestAnimationFrame(tick);
    };
    autoRaf = requestAnimationFrame(tick);
  }

  onMount(() => {
    const el = scroller!;
    el.addEventListener('wheel', wheel, { passive: false });
    return () => {
      el.removeEventListener('wheel', wheel);
      cancelAnimationFrame(frame);
      cancelAnimationFrame(autoRaf);
      stopEase();
    };
  });

  $effect(() => {
    void vh;
    void vw;
    schedule();
  });
</script>

<!-- svelte-ignore a11y_no_noninteractive_element_interactions, a11y_click_events_have_key_events -->
<div
  class="strip"
  bind:this={scroller}
  bind:clientWidth={vw}
  bind:clientHeight={vh}
  onscroll={schedule}
  onpointerdown={() => {
    stopEase();
    onuser?.();
  }}
  onclick={(e) => {
    if (!(e.target as Element).closest('button')) ontap?.();
  }}
  role="feed"
  aria-label="Long strip"
  aria-busy="false"
  tabindex="-1"
>
  <div class="track" bind:this={track} style:height="{total}px">
    {#each mounted as m (m.item.key)}
      <div
        class="item"
        class:card={m.item.kind === 'transition'}
        style:width="{contentWidth}px"
        style:height="{m.h}px"
        style:transform="translate3d({left}px, {m.top}px, 0)"
        role="article"
        aria-label={m.item.kind === 'page' ? `Page ${m.item.page.index + 1}` : 'Chapter'}
      >
        {#if m.item.kind === 'page'}
          {@const key = m.item.key}
          {#if !loaded[key]}<span class="num" aria-hidden="true">{m.item.page.index + 1}</span>{/if}
          <img
            src={m.item.page.src}
            alt=""
            draggable="false"
            decoding="async"
            class:in={loaded[key]}
            style:filter={filter === 'none' ? null : filter}
            onload={(e) => onload(m.i, key, e)}
          />
        {:else}
          {@const t = m.item}
          <TransitionCard
            dir={t.dir}
            from={t.from}
            to={t.to}
            compact={t.dir === 'prev'}
            onopen={() => onopen?.(t.dir)}
            {onexit}
          />
        {/if}
      </div>
    {/each}
  </div>
</div>

<style>
  .strip {
    position: absolute;
    inset: 0;
    overflow-x: hidden;
    overflow-y: auto;
    overscroll-behavior: contain;
    outline: none;
  }
  .track {
    position: relative;
    width: 100%;
  }
  .item {
    position: absolute;
    top: 0;
    left: 0;
    contain: strict;
    background: color-mix(in srgb, var(--color-text) 5%, transparent);
  }
  .item.card {
    display: grid;
    place-items: center;
    background: transparent;
    contain: layout size;
  }
  img {
    display: block;
    width: 100%;
    height: 100%;
    opacity: 0;
    transition: opacity 120ms var(--ease-out);
    user-select: none;
  }
  img.in {
    opacity: 1;
  }
  .num {
    position: absolute;
    inset: 0;
    display: grid;
    place-items: center;
    font: 600 15px/1 var(--font-sans);
    color: var(--color-text-3);
  }
  @media (prefers-reduced-motion: reduce) {
    img {
      transition: none;
    }
  }
</style>
