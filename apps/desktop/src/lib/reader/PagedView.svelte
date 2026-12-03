<script lang="ts">
  import RotateCw from '@lucide/svelte/icons/rotate-cw';
  import { onMount, untrack } from 'svelte';
  import { clickStep, type Step } from './navigation';
  import { isWarm } from './prefetch';
  import TransitionCard from './TransitionCard.svelte';
  import type { Direction, FitMode, ReaderItem, Size } from './types';
  import {
    canPan,
    clampView,
    fitContent,
    initialView,
    panBy,
    spreadNatural,
    stepZoom,
    toggleZoom,
    wheelZoomFactor,
    zoomAt,
    type View,
  } from './zoom';

  /**
   * The paged viewer: one page, a spread (two pages side by side, screen order) or a chapter card. Pages fit to
   * height, width or their original size; zoom (1–4×) keeps the point under the pointer still and lays the
   * images out at the zoomed size, so they stay sharp. Clicks on the outer sides turn the page, the middle
   * toggles the chrome, double-click toggles 2×, drag pans; the wheel pans overflowing content, then turns.
   */
  let {
    shown,
    spreadKey,
    sizes,
    fit,
    filter,
    direction,
    resetZoom,
    onmeasure,
    onnav,
    ontap,
    onopen,
    onexit,
  }: {
    /** Left to right on screen. */
    shown: ReaderItem[];
    spreadKey: string;
    sizes: Record<number, Size>;
    fit: FitMode;
    filter: string;
    direction: Direction;
    resetZoom: boolean;
    onmeasure?: (pageIndex: number, w: number, h: number) => void;
    onnav?: (step: Step) => void;
    ontap?: () => void;
    onopen?: (dir: 'prev' | 'next') => void;
    onexit?: () => void;
  } = $props();

  const FALLBACK: Size = { w: 1000, h: 1500 };

  let stage = $state<HTMLDivElement>();
  let sw = $state(0);
  let sh = $state(0);
  let view = $state<View>({ s: 1, x: 0, y: 0 });
  let loaded = $state<Record<string, boolean>>({});
  let failed = $state<Record<string, boolean>>({});
  let retry = $state(0);

  const pages = $derived(shown.filter((it) => it.kind === 'page'));
  const card = $derived(shown.find((it) => it.kind === 'transition'));
  const natSizes = $derived(
    pages.map((it) => (it.kind === 'page' ? (sizes[it.page.index] ?? FALLBACK) : FALLBACK)),
  );
  const natural = $derived(spreadNatural(natSizes));
  const stageSize = $derived<Size>({ w: Math.max(1, sw), h: Math.max(1, sh) });
  const content = $derived(fitContent(natural, stageSize, fit));
  const widths = $derived(natSizes.map((s) => ((s.w * (natural.h / s.h)) / natural.w) * 100));
  const zoomed = $derived(view.s > 1.01);

  // A new spread: back to the fit view (or keep the zoom, moved to the page's start).
  let lastKey = '';
  $effect(() => {
    const key = spreadKey;
    const c = content;
    const st = stageSize;
    const rtl = direction === 'rtl';
    const reset = resetZoom;
    untrack(() => {
      if (key !== lastKey) {
        const keep = !reset && view.s > 1.01;
        lastKey = key;
        const start = initialView(c, st, rtl);
        view = keep ? clampView({ s: view.s, x: start.x, y: 0 }, c, st) : start;
      } else {
        view = clampView(view, c, st);
      }
    });
  });

  // ── Public commands (keyboard) ──────────────────────────────────────────────────────────────────────
  export function zoomStep(dir: 1 | -1) {
    const target = stepZoom(view.s, dir);
    view = zoomAt(view, target / view.s, sw / 2, sh / 2, content, stageSize);
  }
  export function zoomReset() {
    view = initialView(content, stageSize, direction === 'rtl');
  }
  /** Pans by a step when there is room; false when the content is already at that edge. */
  export function pan(dx: number, dy: number): boolean {
    if (!canPan(view, dx, dy, content, stageSize)) return false;
    view = panBy(view, dx, dy, content, stageSize);
    return true;
  }
  export function isZoomed() {
    return zoomed;
  }
  export function viewport(): Size {
    return stageSize;
  }

  // ── Pointer: click zones, drag to pan, double-click zoom ────────────────────────────────────────────
  let drag: { id: number; x: number; y: number; moved: boolean } | null = null;
  let tapTimer: ReturnType<typeof setTimeout> | undefined;

  function down(e: PointerEvent) {
    if (e.button !== 0 || (e.target as Element).closest('button')) return;
    drag = { id: e.pointerId, x: e.clientX, y: e.clientY, moved: false };
  }

  function move(e: PointerEvent) {
    if (!drag || drag.id !== e.pointerId) return;
    const dx = e.clientX - drag.x;
    const dy = e.clientY - drag.y;
    if (!drag.moved && Math.hypot(dx, dy) < 5) return;
    if (!drag.moved) {
      drag.moved = true;
      stage?.setPointerCapture(e.pointerId);
    }
    drag.x = e.clientX;
    drag.y = e.clientY;
    view = panBy(view, dx, dy, content, stageSize);
  }

  function up(e: PointerEvent) {
    if (!drag || drag.id !== e.pointerId) return;
    const wasDrag = drag.moved;
    drag = null;
    if (wasDrag || e.detail > 1) return;
    const r = stage!.getBoundingClientRect();
    const step = clickStep((e.clientX - r.left) / r.width, direction);
    // Zoomed in, clicks never turn: the reader is panning and double-clicking.
    if (step !== 0 && !zoomed) {
      onnav?.(step);
      return;
    }
    clearTimeout(tapTimer);
    tapTimer = setTimeout(() => ontap?.(), 230);
  }

  function dblclick(e: MouseEvent) {
    if ((e.target as Element).closest('button')) return;
    const r = stage!.getBoundingClientRect();
    const x = (e.clientX - r.left) / r.width;
    if (!zoomed && clickStep(x, direction) !== 0) return;
    clearTimeout(tapTimer);
    view = toggleZoom(view, e.clientX - r.left, e.clientY - r.top, content, stageSize);
  }

  // ── Wheel: zoom with ⌘/Ctrl (and trackpad pinch), pan overflowing pages, then turn ─────────────────
  let wheelAcc = 0;
  let wheelLock = 0;

  function wheel(e: WheelEvent) {
    e.preventDefault();
    const r = stage!.getBoundingClientRect();
    if (e.ctrlKey || e.metaKey) {
      const f = wheelZoomFactor(e.deltaY, e.deltaMode);
      view = zoomAt(view, f, e.clientX - r.left, e.clientY - r.top, content, stageSize);
      return;
    }
    const k = e.deltaMode === 1 ? 40 : e.deltaMode === 2 ? sh : 1;
    const dx = -e.deltaX * k;
    const dy = -e.deltaY * k;
    if (canPan(view, dx, dy, content, stageSize)) {
      view = panBy(view, dx, dy, content, stageSize);
      wheelAcc = 0;
      return;
    }
    // A momentum tail after a turn keeps the lock until the wheel goes quiet.
    const now = performance.now();
    if (now - wheelLock < 220) {
      wheelLock = now;
      return;
    }
    wheelAcc += Math.abs(e.deltaY) >= Math.abs(e.deltaX) ? e.deltaY * k : e.deltaX * k;
    if (Math.abs(wheelAcc) >= 60) {
      onnav?.(wheelAcc > 0 ? 1 : -1);
      wheelAcc = 0;
      wheelLock = now;
    }
  }

  type GestureEvent = Event & { scale: number; clientX: number; clientY: number };
  let gestureBase = 1;

  onMount(() => {
    const el = stage!;
    el.addEventListener('wheel', wheel, { passive: false });
    // WebKit (Safari, WKWebView) sends pinches as gesture events rather than ctrl+wheel.
    const gStart = (e: Event) => {
      e.preventDefault();
      gestureBase = 1;
    };
    const gChange = (e: Event) => {
      e.preventDefault();
      const g = e as GestureEvent;
      const r = el.getBoundingClientRect();
      view = zoomAt(view, g.scale / gestureBase, g.clientX - r.left, g.clientY - r.top, content, stageSize);
      gestureBase = g.scale;
    };
    el.addEventListener('gesturestart', gStart);
    el.addEventListener('gesturechange', gChange);
    return () => {
      el.removeEventListener('wheel', wheel);
      el.removeEventListener('gesturestart', gStart);
      el.removeEventListener('gesturechange', gChange);
      clearTimeout(tapTimer);
    };
  });

  function onload(index: number, src: string, e: Event) {
    const img = e.currentTarget as HTMLImageElement;
    loaded[src] = true;
    failed[src] = false;
    const known = sizes[index];
    if (!known || known.w !== img.naturalWidth || known.h !== img.naturalHeight) {
      onmeasure?.(index, img.naturalWidth, img.naturalHeight);
    }
  }
</script>

<div
  class="stage"
  class:zoomed
  class:grab={zoomed || content.w > sw + 1 || content.h > sh + 1}
  bind:this={stage}
  bind:clientWidth={sw}
  bind:clientHeight={sh}
  onpointerdown={down}
  onpointermove={move}
  onpointerup={up}
  onpointercancel={() => (drag = null)}
  ondblclick={dblclick}
  role="presentation"
>
  {#if card && card.kind === 'transition'}
    <div class="card-wrap">
      <TransitionCard
        dir={card.dir}
        from={card.from}
        to={card.to}
        onopen={() => onopen?.(card.dir)}
        {onexit}
      />
    </div>
  {:else}
    <div
      class="content"
      style:width="{content.w * view.s}px"
      style:height="{content.h * view.s}px"
      style:transform="translate3d({view.x}px, {view.y}px, 0)"
    >
      {#each pages as it, n (it.key)}
        {#if it.kind === 'page'}
          {@const src = it.page.src}
          <div class="page" style:width="{widths[n]}%">
            {#if failed[src]}
              <div class="failed">
                <span>Couldn't load page {it.page.index + 1}</span>
                <button
                  onclick={() => {
                    failed[src] = false;
                    retry++;
                  }}
                >
                  <RotateCw size={14} strokeWidth={2.4} /> Retry
                </button>
              </div>
            {:else}
              {#key retry}
                <img
                  {src}
                  alt="Page {it.page.index + 1}"
                  draggable="false"
                  decoding="async"
                  class:in={loaded[src]}
                  class:instant={isWarm(src)}
                  style:filter={filter === 'none' ? null : filter}
                  onload={(e) => onload(it.page.index, src, e)}
                  onerror={() => (failed[src] = true)}
                />
              {/key}
              {#if !loaded[src]}<span class="spinner" aria-label="Loading"></span>{/if}
            {/if}
          </div>
        {/if}
      {/each}
    </div>
  {/if}
</div>

<style>
  .stage {
    position: absolute;
    inset: 0;
    overflow: hidden;
    touch-action: none;
    user-select: none;
  }
  .stage.grab {
    cursor: grab;
  }
  .stage.grab:active {
    cursor: grabbing;
  }
  .content {
    position: absolute;
    top: 0;
    left: 0;
    display: flex;
    transform-origin: 0 0;
  }
  .page {
    position: relative;
    height: 100%;
    flex: none;
  }
  img {
    display: block;
    width: 100%;
    height: 100%;
    opacity: 0;
    transition: opacity 120ms var(--ease-out);
  }
  img.in {
    opacity: 1;
  }
  img.instant {
    transition: none;
  }
  .spinner {
    position: absolute;
    top: 50%;
    left: 50%;
    width: 26px;
    height: 26px;
    margin: -13px 0 0 -13px;
    border-radius: 50%;
    border: 2.5px solid color-mix(in srgb, var(--color-text) 18%, transparent);
    border-top-color: var(--color-text-2);
    animation: spin 0.8s linear infinite;
    animation-delay: 150ms;
    opacity: 0;
    animation-fill-mode: forwards;
  }
  @keyframes spin {
    from {
      opacity: 1;
      transform: rotate(0deg);
    }
    to {
      opacity: 1;
      transform: rotate(360deg);
    }
  }
  .failed {
    position: absolute;
    inset: 0;
    display: grid;
    place-content: center;
    justify-items: center;
    gap: 10px;
    color: var(--color-text-2);
    font: 500 13px/1.3 var(--font-sans);
    background: color-mix(in srgb, var(--color-text) 5%, transparent);
  }
  .failed button {
    display: inline-flex;
    align-items: center;
    gap: 6px;
    height: 30px;
    padding: 0 12px;
    border: 0;
    border-radius: 999px;
    background: var(--color-fill-2);
    color: var(--color-text);
    font: 600 12.5px/1 var(--font-sans);
    cursor: pointer;
  }
  .card-wrap {
    position: absolute;
    inset: 0;
    display: grid;
    place-items: center;
  }
  @media (prefers-reduced-motion: reduce) {
    img {
      transition: none;
    }
  }
</style>
