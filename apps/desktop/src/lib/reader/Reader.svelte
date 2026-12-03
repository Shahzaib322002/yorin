<script lang="ts">
  import BookOpen from '@lucide/svelte/icons/book-open';
  import Bookmark from '@lucide/svelte/icons/bookmark';
  import Check from '@lucide/svelte/icons/check';
  import ChevronDown from '@lucide/svelte/icons/chevron-down';
  import ChevronLeft from '@lucide/svelte/icons/chevron-left';
  import ChevronRight from '@lucide/svelte/icons/chevron-right';
  import GalleryHorizontalEnd from '@lucide/svelte/icons/gallery-horizontal-end';
  import GalleryVerticalEnd from '@lucide/svelte/icons/gallery-vertical-end';
  import Keyboard from '@lucide/svelte/icons/keyboard';
  import Maximize from '@lucide/svelte/icons/maximize';
  import Minimize from '@lucide/svelte/icons/minimize';
  import Pause from '@lucide/svelte/icons/pause';
  import Play from '@lucide/svelte/icons/play';
  import RectangleVertical from '@lucide/svelte/icons/rectangle-vertical';
  import SlidersHorizontal from '@lucide/svelte/icons/sliders-horizontal';
  import X from '@lucide/svelte/icons/x';
  import { onMount, untrack } from 'svelte';
  import { fade } from 'svelte/transition';
  import { keys } from '$lib/keys/scopes.svelte';
  import { isMac, isTauri } from '$lib/platform';
  import { settings } from '$lib/settings/settings.svelte';
  import { chapterLabel, keyStep, pageLabel, resumeIndex, type Step } from './navigation';
  import PagedView from './PagedView.svelte';
  import PageSlider from './PageSlider.svelte';
  import { prefetch } from './prefetch';
  import {
    autoScrollPxPerSecond,
    cssFilter,
    readerDefaults,
    readerRanges,
    warmthOpacity,
    type ReaderPrefs,
  } from './prefs';
  import { ProgressWriter } from './progress';
  import ReaderPanel from './ReaderPanel.svelte';
  import ShortcutsOverlay from './ShortcutsOverlay.svelte';
  import {
    pairSpreads,
    screenOrder,
    showsSpreads,
    singleSpreads,
    spreadIndexOf,
    spreadTarget,
  } from './spreads';
  import StripView from './StripView.svelte';
  import Thumbnails from './Thumbnails.svelte';
  import { libraryTitle } from '$lib/tracking/titles';
  import type {
    Direction,
    PageLayout,
    ReaderChapterInfo,
    ReaderDataSource,
    ReaderItem,
    ReaderOpenResult,
    ReadingMode,
    Size,
  } from './types';

  /**
   * The manga reader (plan §4.1), full window, a sibling of the player: a fading top bar, the page slider at the
   * bottom, a right-side settings panel. Modes: paged (LTR / RTL / vertical, single or double pages) and the
   * virtualised long strip. Progress is written through the iOS throttle; preferences persist in the settings
   * store's `reader` group.
   */
  let {
    source,
    mangaId,
    chapterId,
    initialMode,
    onchapter,
    onexit,
  }: {
    source: ReaderDataSource;
    mangaId: string;
    chapterId: string;
    /** A session-only mode to open in (not persisted until the reader changes mode). */
    initialMode?: ReadingMode;
    /** The chapter on screen changed (the route mirrors it in the URL). */
    onchapter?: (chapter: ReaderChapterInfo) => void;
    /** Leaves the reader when the data source has no `exit`. */
    onexit?: () => void;
  } = $props();

  // ── Preferences ─────────────────────────────────────────────────────────────────────────────────────
  const prefs = $derived(settings.value.reader);
  function set<K extends keyof ReaderPrefs>(key: K, value: ReaderPrefs[K]) {
    settings.set('reader', { ...$state.snapshot(settings.value.reader), [key]: value });
  }
  function patch(p: Partial<ReaderPrefs>) {
    settings.set('reader', { ...$state.snapshot(settings.value.reader), ...p });
  }
  let modeOverride = $state<ReadingMode | null>(untrack(() => initialMode ?? null));
  const mode = $derived<ReadingMode>(modeOverride ?? prefs.mode);
  const filter = $derived(cssFilter(prefs));

  // ── Chapter data ────────────────────────────────────────────────────────────────────────────────────
  let data = $state.raw<ReaderOpenResult | null>(null);
  let loading = $state(true);
  let error = $state<string | null>(null);
  let sizes = $state<Record<number, Size>>({});
  let bookmarks = $state<number[]>([]);
  /** Paged: the key of an item in the spread on screen (its last item after a turn). */
  let pos = $state('p:0');
  /** Long strip: the item being read, whether its end is in view, and where it (re)starts. */
  let stripIndex = $state(0);
  let stripAtEnd = $state(false);
  let stripStart = $state(0);

  let winW = $state(window.innerWidth);
  let winH = $state(window.innerHeight);

  const items = $derived.by<ReaderItem[]>(() => {
    const d = data;
    if (!d) return [];
    const out: ReaderItem[] = [];
    if (d.prev) out.push({ kind: 'transition', key: 't:prev', dir: 'prev', from: d.chapter, to: d.prev });
    for (const p of d.pages) out.push({ kind: 'page', key: `p:${p.index}`, page: p });
    out.push({ kind: 'transition', key: 't:next', dir: 'next', from: d.chapter, to: d.next ?? null });
    return out;
  });
  const byKey = $derived(new Map(items.map((it) => [it.key, it])));
  const total = $derived(data?.pages.length ?? 0);
  const direction = $derived<Direction>(prefs.direction);
  const rtl = $derived(mode === 'paged' && direction === 'rtl');
  const spreadsOn = $derived(
    mode === 'paged' && direction !== 'vertical' && showsSpreads(prefs.pageLayout, winW, winH),
  );
  const spreads = $derived.by(() => {
    const units = items.map((it) => {
      const s = it.kind === 'page' ? sizes[it.page.index] : undefined;
      return { id: it.key, group: it.kind === 'page' ? 'chapter' : null, wide: !!s && s.w > s.h };
    });
    return spreadsOn ? pairSpreads(units, prefs.shiftDoublePages) : singleSpreads(units);
  });
  const spreadIdx = $derived(Math.max(0, spreadIndexOf(pos, spreads)));
  const spread = $derived(spreads[spreadIdx]);
  const shown = $derived(
    spread
      ? screenOrder(spread, rtl, prefs.invertDoublePages)
          .map((k) => byKey.get(k))
          .filter((it): it is ReaderItem => !!it)
      : [],
  );
  const currentItems = $derived.by<ReaderItem[]>(() => {
    if (mode === 'paged') return (spread?.ids ?? []).map((k) => byKey.get(k)).filter((it) => !!it);
    const it = items[stripIndex];
    return it ? [it] : [];
  });
  const pageIdx = $derived(currentItems.flatMap((it) => (it.kind === 'page' ? [it.page.index] : [])));
  const atNextCard = $derived(currentItems.some((it) => it.key === 't:next'));
  const lastPage = $derived(pageIdx.length ? Math.max(...pageIdx) : atNextCard ? total - 1 : 0);
  const read = $derived(
    total > 0 && (lastPage >= total - 1 || atNextCard || (mode === 'strip' && stripAtEnd)),
  );
  const bookmarked = $derived(pageIdx.some((i) => bookmarks.includes(i)));
  /** The slider and the count on a chapter card: the end (or start) of the chapter. */
  const sliderPages = $derived(pageIdx.length ? pageIdx : atNextCard ? [total - 1] : [0]);
  const srcs = $derived(data?.pages.map((p) => p.src) ?? []);

  // ── Loading chapters (with the next one preloaded at the end of this one) ───────────────────────────
  // eslint-disable-next-line svelte/prefer-svelte-reactivity -- a plain cache, never rendered.
  const preloads = new Map<string, Promise<ReaderOpenResult>>();
  let token = 0;

  function fetchChapter(id: string): Promise<ReaderOpenResult> {
    let p = preloads.get(id);
    if (!p) {
      p = source.open(mangaId, id);
      preloads.set(id, p);
      p.catch(() => preloads.delete(id));
    }
    return p;
  }

  async function openChapter(id: string, at: 'resume' | 'start' | 'end') {
    const mine = ++token;
    writer.flush();
    stopAuto();
    loading = true;
    error = null;
    try {
      const res = await fetchChapter(id);
      preloads.delete(id);
      if (mine !== token) return;
      const n = res.pages.length;
      const start = at === 'start' ? 0 : at === 'end' ? Math.max(0, n - 1) : resumeIndex(res.chapter, n);
      sizes = Object.fromEntries(
        res.pages.filter((p) => p.width && p.height).map((p) => [p.index, { w: p.width!, h: p.height! }]),
      );
      bookmarks = [...res.chapter.bookmarks].sort((a, b) => a - b);
      pos = `p:${start}`;
      stripStart = (res.prev ? 1 : 0) + start;
      stripIndex = stripStart;
      stripAtEnd = false;
      data = res;
      loading = false;
      onchapter?.(res.chapter);
    } catch (e) {
      if (mine !== token) return;
      error = e instanceof Error ? e.message : String(e);
      loading = false;
    }
  }

  function nextChapter() {
    if (data?.next) void openChapter(data.next.id, 'start');
  }
  function prevChapter(atEnd = false) {
    if (data?.prev) void openChapter(data.prev.id, atEnd ? 'end' : 'start');
  }

  // ── Progress ────────────────────────────────────────────────────────────────────────────────────────
  const writer = new ProgressWriter((p) => source.saveProgress(p.chapterId, p.page, p.total, p.read));

  $effect(() => {
    if (!data || loading) return;
    const state = { chapterId: data.chapter.id, page: lastPage, total, read };
    untrack(() => writer.update(state));
  });

  // ── Prefetch: three spreads each way when paged, the next chapter near the end ──────────────────────
  function measured(index: number, w: number, h: number) {
    const s = sizes[index];
    if (!s || s.w !== w || s.h !== h) sizes[index] = { w, h };
  }

  $effect(() => {
    if (mode !== 'paged' || !data) return;
    const sp = spreads;
    const idx = spreadIdx;
    const map = byKey;
    untrack(() => {
      for (let d = -3; d <= 3; d++) {
        for (const id of sp[idx + d]?.ids ?? []) {
          const it = map.get(id);
          if (it?.kind !== 'page') continue;
          const i = it.page.index;
          void prefetch(it.page.src).then((s) => s && !sizes[i] && measured(i, s.w, s.h));
        }
      }
    });
  });

  $effect(() => {
    const next = data?.next;
    if (!next || loading) return;
    const near = mode === 'strip' ? lastPage >= total - 6 : lastPage >= total - 1 || atNextCard;
    if (!near) return;
    untrack(() => {
      void fetchChapter(next.id)
        .then((res) => res.pages.slice(0, 3).forEach((p) => void prefetch(p.src)))
        .catch(() => {});
    });
  });

  // ── Navigation ──────────────────────────────────────────────────────────────────────────────────────
  let paged = $state<ReturnType<typeof PagedView>>();
  let strip = $state<ReturnType<typeof StripView>>();

  function turn(step: Step) {
    if (!step || !data) return;
    const target = spreadTarget(pos, step, spreads);
    if (target) pos = target;
    else if (step > 0) nextChapter();
    else prevChapter(true);
  }

  function goToPage(i: number) {
    if (!data) return;
    const p = Math.max(0, Math.min(total - 1, i));
    if (mode === 'paged') pos = `p:${p}`;
    else strip?.scrollToIndex(strip.indexOfPage(p));
  }

  function navKey(e: KeyboardEvent) {
    const key = e.key;
    if (mode === 'strip') {
      if (key === ' ' || key === 'PageDown' || key === 'PageUp') {
        strip?.page(key === 'PageUp' || (key === ' ' && e.shiftKey) ? -1 : 1);
      } else if (key === 'ArrowDown' || key === 'ArrowUp') {
        strip?.nudge(key === 'ArrowDown' ? 1 : -1);
      } else if (key === 'ArrowRight' || key === 'ArrowLeft') {
        goToPage(lastPage + (key === 'ArrowRight' ? 1 : -1));
      }
      return;
    }
    const step = keyStep(key, direction, e.shiftKey);
    const vp = paged?.viewport();
    if (paged && vp) {
      // Overflowing or zoomed pages scroll first, then turn.
      if (key === ' ' || key === 'ArrowDown' || key === 'ArrowUp') {
        const dy = (key === ' ' ? 0.9 : 0.25) * vp.h;
        if (paged.pan(0, -step * dy)) return;
      } else if ((key === 'ArrowLeft' || key === 'ArrowRight') && paged.isZoomed()) {
        if (paged.pan((key === 'ArrowLeft' ? 1 : -1) * 0.25 * vp.w, 0)) return;
      }
    }
    turn(step);
  }

  // ── Mode, zoom, bookmarks ───────────────────────────────────────────────────────────────────────────
  let hud = $state<string | null>(null);
  let hudTimer: ReturnType<typeof setTimeout> | undefined;
  function flash(text: string) {
    hud = text;
    clearTimeout(hudTimer);
    hudTimer = setTimeout(() => (hud = null), 900);
  }

  const directionNames: Record<Direction, string> = {
    ltr: 'Left to right',
    rtl: 'Right to left',
    vertical: 'Vertical',
  };
  const modeName = $derived(mode === 'strip' ? 'Long strip' : directionNames[direction]);

  function choose(m: ReadingMode, d?: Direction) {
    stopAuto();
    // Switching between paged and the strip keeps the page: the strip remounts at it, and back.
    if (m !== mode && data) {
      const p = lastPage;
      if (m === 'strip') {
        stripStart = (data.prev ? 1 : 0) + p;
        stripIndex = stripStart;
        stripAtEnd = false;
      } else pos = `p:${p}`;
    }
    modeOverride = null;
    patch(d ? { mode: m, direction: d } : { mode: m });
  }

  function cycleMode() {
    if (mode === 'strip') choose('paged', 'ltr');
    else if (direction === 'ltr') choose('paged', 'rtl');
    else if (direction === 'rtl') choose('paged', 'vertical');
    else choose('strip');
    flash(mode === 'strip' ? 'Long strip' : directionNames[direction]);
  }

  function zoom(dir: 1 | -1) {
    if (mode === 'paged') paged?.zoomStep(dir);
    else {
      const [lo, hi] = readerRanges.stripWidth;
      const w = Math.max(lo, Math.min(hi, prefs.stripWidth + dir * 10));
      set('stripWidth', w);
      flash(`Width ${w}%`);
    }
  }
  function zoomReset() {
    if (mode === 'paged') paged?.zoomReset();
    else set('stripWidth', readerDefaults.stripWidth);
  }
  let pinch = 1;
  function stripPinch(factor: number) {
    pinch *= factor;
    if (pinch > 0.94 && pinch < 1.06) return;
    const [lo, hi] = readerRanges.stripWidth;
    const w = Math.max(lo, Math.min(hi, Math.round((prefs.stripWidth * pinch) / 5) * 5));
    pinch = 1;
    if (w !== prefs.stripWidth) set('stripWidth', w);
  }

  function toggleBookmark() {
    if (!data || !pageIdx.length) return;
    const next = bookmarked
      ? bookmarks.filter((b) => !pageIdx.includes(b))
      : [...bookmarks, Math.min(...pageIdx)].sort((a, b) => a - b);
    setBookmarks(next);
    flash(bookmarked ? 'Bookmarked' : 'Bookmark removed');
  }
  function setBookmarks(next: number[]) {
    if (!data) return;
    bookmarks = next;
    void source.setBookmarks(data.chapter.id, next).catch((e) => console.warn('reader: setBookmarks', e));
  }

  // ── Auto-scroll (strip: px/s; paged: a page every few seconds) ───────────────────────────────────────
  let autoOn = $state(false);
  let autoTimer: ReturnType<typeof setTimeout> | undefined;

  function startAuto() {
    autoOn = true;
    if (mode === 'strip') strip?.autoScroll(autoScrollPxPerSecond(prefs.autoScrollSpeed), stopAuto);
    else scheduleTurn();
  }
  function stopAuto() {
    if (!autoOn) return;
    autoOn = false;
    clearTimeout(autoTimer);
    strip?.autoScroll(0);
  }
  function scheduleTurn() {
    clearTimeout(autoTimer);
    autoTimer = setTimeout(() => {
      if (!autoOn) return;
      if (atNextCard) return stopAuto();
      turn(1);
    }, prefs.autoPageInterval * 1000);
  }
  // A page shown (by hand or by the timer) waits a full interval; a new speed applies at once.
  $effect(() => {
    void pos;
    void prefs.autoPageInterval;
    if (untrack(() => autoOn && mode === 'paged')) untrack(scheduleTurn);
  });
  $effect(() => {
    const speed = prefs.autoScrollSpeed;
    if (untrack(() => autoOn && mode === 'strip'))
      untrack(() => strip?.autoScroll(autoScrollPxPerSecond(speed), stopAuto));
  });

  // ── Chrome: fades when idle, edges and panels keep it ───────────────────────────────────────────────
  let chrome = $state(true);
  let cursorIdle = $state(false);
  let overChrome = $state(false);
  let panelOpen = $state(false);
  let modeMenu = $state(false);
  let helpOpen = $state(false);
  let gotoOpen = $state(false);
  let gotoValue = $state('');
  let fullscreen = $state(false);
  let idleTimer: ReturnType<typeof setTimeout> | undefined;
  let cursorTimer: ReturnType<typeof setTimeout> | undefined;

  const keep = $derived(panelOpen || modeMenu || helpOpen || gotoOpen || loading || !!error || overChrome);

  function wake() {
    chrome = true;
    clearTimeout(idleTimer);
    idleTimer = setTimeout(() => {
      if (!keep) chrome = false;
    }, 2500);
  }
  $effect(() => {
    if (keep) {
      clearTimeout(idleTimer);
      chrome = true;
    } else untrack(wake);
  });

  function pointer(e: PointerEvent) {
    cursorIdle = false;
    clearTimeout(cursorTimer);
    cursorTimer = setTimeout(() => (cursorIdle = true), 2500);
    // The chrome comes back at the edges; while it is up, any movement keeps it.
    if (chrome || e.clientY < 90 || e.clientY > winH - 120) wake();
  }

  function toggleChrome() {
    if (chrome && !keep) {
      clearTimeout(idleTimer);
      chrome = false;
    } else wake();
  }

  async function toggleFullscreen() {
    if (!isTauri) {
      if (document.fullscreenElement) await document.exitFullscreen();
      else await document.documentElement.requestFullscreen().catch(() => {});
      fullscreen = !!document.fullscreenElement;
      return;
    }
    const { getCurrentWindow } = await import('@tauri-apps/api/window');
    const w = getCurrentWindow();
    fullscreen = !(await w.isFullscreen());
    await w.setFullscreen(fullscreen);
  }

  function exit() {
    writer.flush();
    stopAuto();
    if (fullscreen) void toggleFullscreen();
    if (source.exit) source.exit();
    else onexit?.();
  }

  function escape() {
    if (modeMenu) modeMenu = false;
    else if (fullscreen) void toggleFullscreen();
    else exit();
  }

  function openGoto() {
    gotoValue = String(lastPage + 1);
    gotoOpen = true;
  }
  function submitGoto(e: SubmitEvent) {
    e.preventDefault();
    const n = Number.parseInt(gotoValue, 10);
    if (Number.isFinite(n)) goToPage(n - 1);
    gotoOpen = false;
  }
  $effect(() => {
    if (!gotoOpen) return;
    return keys.push('reader-goto', [{ combo: 'Escape', run: () => (gotoOpen = false), inInputs: true }], {
      modal: true,
    });
  });
  $effect(() => {
    if (!modeMenu) return;
    return keys.push('reader-menu', [{ combo: 'Escape', run: () => (modeMenu = false) }], { modal: true });
  });

  function focusSelect(node: HTMLInputElement) {
    node.focus();
    node.select();
  }

  onMount(() => {
    void openChapter(chapterId, 'resume');
    const pop = keys.push('reader', [
      { combo: 'ArrowLeft', run: navKey, label: 'Previous / next page' },
      { combo: 'ArrowRight', run: navKey },
      { combo: 'ArrowUp', run: navKey },
      { combo: 'ArrowDown', run: navKey },
      { combo: 'PageUp', run: navKey },
      { combo: 'PageDown', run: navKey },
      { combo: 'Space', run: navKey, label: 'Next page / scroll' },
      { combo: 'Home', run: () => goToPage(0), label: 'First page' },
      { combo: 'End', run: () => goToPage(total - 1), label: 'Last page' },
      { combo: '[', run: () => prevChapter(), label: 'Previous chapter' },
      { combo: ']', run: () => nextChapter(), label: 'Next chapter' },
      { combo: 'F', run: () => void toggleFullscreen(), label: 'Full screen' },
      { combo: 'M', run: cycleMode, label: 'Cycle mode' },
      { combo: 'T', run: () => set('thumbnails', !prefs.thumbnails), label: 'Thumbnails' },
      { combo: 'B', run: toggleBookmark, label: 'Bookmark page' },
      { combo: 'G', run: openGoto, label: 'Go to page' },
      { combo: 'A', run: () => (autoOn ? stopAuto() : startAuto()), label: 'Auto-scroll' },
      { combo: 'S', run: () => (panelOpen = !panelOpen), label: 'Settings' },
      { combo: '?', run: () => (helpOpen = true), label: 'Shortcuts' },
      { combo: 'Mod+=', run: () => zoom(1), label: 'Zoom in' },
      { combo: 'Mod+-', run: () => zoom(-1), label: 'Zoom out' },
      { combo: 'Mod+0', run: zoomReset, label: 'Reset zoom' },
      { combo: 'Escape', run: escape },
    ]);
    const fsChange = () => (fullscreen = !!document.fullscreenElement || (isTauri && fullscreen));
    const hide = () => writer.flush();
    document.addEventListener('fullscreenchange', fsChange);
    window.addEventListener('pagehide', hide);
    return () => {
      pop();
      writer.dispose();
      stopAuto();
      clearTimeout(idleTimer);
      clearTimeout(cursorTimer);
      clearTimeout(hudTimer);
      document.removeEventListener('fullscreenchange', fsChange);
      window.removeEventListener('pagehide', hide);
    };
  });

  const short = (c: ReaderChapterInfo) => (c.number != null ? `Ch. ${c.number}` : c.name);
  const layouts: { value: PageLayout; label: string }[] = [
    { value: 'single', label: 'Single page' },
    { value: 'double', label: 'Double pages' },
    { value: 'auto', label: 'Automatic' },
  ];
</script>

<svelte:window bind:innerWidth={winW} bind:innerHeight={winH} />

<div
  class="reader"
  class:hidden={!chrome}
  class:cursor-off={!chrome && cursorIdle}
  class:mac={isMac}
  role="application"
  aria-label="Manga reader"
  style:--mode-accent="var(--mode-manga)"
  style:--mode-on="var(--mode-manga-on, #fff)"
  onpointermove={pointer}
>
  <div class="stage" class:dim={loading && !!data}>
    {#if data}
      {#if mode === 'strip'}
        {#key data.chapter.id}
          <StripView
            bind:this={strip}
            {items}
            widthPct={prefs.stripWidth}
            gap={prefs.stripGap}
            {filter}
            smoothWheel={prefs.smoothWheel}
            startIndex={stripStart}
            onpage={(i, end) => {
              stripIndex = i;
              stripAtEnd = end;
            }}
            onzoom={stripPinch}
            onuser={stopAuto}
            onopen={(d) => (d === 'next' ? nextChapter() : prevChapter(true))}
            onexit={exit}
            ontap={toggleChrome}
          />
        {/key}
      {:else}
        <PagedView
          bind:this={paged}
          {shown}
          spreadKey={spread?.ids.join('|') ?? ''}
          {sizes}
          fit={prefs.fit}
          {filter}
          {direction}
          resetZoom={prefs.resetZoomOnPage}
          onmeasure={measured}
          onnav={(s) => {
            stopAuto();
            turn(s);
          }}
          ontap={toggleChrome}
          onopen={(d) => (d === 'next' ? nextChapter() : prevChapter(true))}
          onexit={exit}
        />
      {/if}
    {/if}
    {#if prefs.warmth > 0}
      <div class="warm" style:opacity={warmthOpacity(prefs.warmth)} aria-hidden="true"></div>
    {/if}
  </div>

  {#if loading}
    <div class="center" transition:fade={{ duration: 150, delay: 150 }}>
      <span class="spinner" aria-label="Loading chapter"></span>
    </div>
  {:else if error}
    <div class="center">
      <div class="message">
        <strong>Couldn't open this chapter</strong>
        <span>{error}</span>
        <div class="actions">
          <button onclick={() => openChapter(data?.chapter.id ?? chapterId, 'resume')}>Try again</button>
          <button class="ghost" onclick={exit}>Back</button>
        </div>
      </div>
    </div>
  {/if}

  {#if hud}
    <div class="hud" transition:fade={{ duration: 120 }}>{hud}</div>
  {/if}

  <div class="scrim" aria-hidden="true"></div>

  <!-- svelte-ignore a11y_no_static_element_interactions -->
  <header
    class="top"
    data-tauri-drag-region
    onpointerenter={() => (overChrome = true)}
    onpointerleave={() => (overChrome = false)}
  >
    <button class="icon" aria-label="Back to the manga" onclick={exit}>
      <ChevronLeft size={20} strokeWidth={2.4} />
    </button>
    <div class="titles" data-tauri-drag-region title={data?.chapter.scanlator ?? undefined}>
      {#if data}
        <strong>{libraryTitle(data.chapter.mangaTitle, 'manga')}</strong>
        <span class="dot">·</span>
        <span class="chapter">{chapterLabel(data.chapter)}</span>
      {/if}
    </div>
    <div class="capsule">
      <button
        class="tool"
        aria-label={bookmarked ? 'Remove bookmark' : 'Bookmark page'}
        aria-pressed={bookmarked}
        onclick={toggleBookmark}
      >
        <Bookmark size={17} strokeWidth={2.2} fill={bookmarked ? 'currentColor' : 'none'} />
      </button>
      <div class="menu-wrap">
        <button
          class="tool wide"
          aria-label="Reading mode"
          aria-haspopup="menu"
          aria-expanded={modeMenu}
          onclick={() => (modeMenu = !modeMenu)}
        >
          {#if mode === 'strip'}
            <GalleryVerticalEnd size={16} strokeWidth={2.2} />
          {:else if spreadsOn}
            <BookOpen size={16} strokeWidth={2.2} />
          {:else}
            <RectangleVertical size={16} strokeWidth={2.2} />
          {/if}
          <span>{modeName}</span>
          <ChevronDown size={14} strokeWidth={2.4} />
        </button>
        {#if modeMenu}
          <button class="menu-scrim" aria-label="Close menu" onclick={() => (modeMenu = false)}></button>
          <div class="menu" role="menu" transition:fade={{ duration: 100 }}>
            <p>Mode</p>
            {#each ['ltr', 'rtl', 'vertical'] as const as d (d)}
              <button
                role="menuitemradio"
                aria-checked={mode === 'paged' && direction === d}
                onclick={() => {
                  choose('paged', d);
                  modeMenu = false;
                }}
              >
                <span>{directionNames[d]}</span>
                {#if mode === 'paged' && direction === d}<Check size={15} strokeWidth={2.6} />{/if}
              </button>
            {/each}
            <button
              role="menuitemradio"
              aria-checked={mode === 'strip'}
              onclick={() => {
                choose('strip');
                modeMenu = false;
              }}
            >
              <span>Long strip</span>
              {#if mode === 'strip'}<Check size={15} strokeWidth={2.6} />{/if}
            </button>
            <p>Pages</p>
            {#each layouts as l (l.value)}
              <button
                role="menuitemradio"
                aria-checked={prefs.pageLayout === l.value}
                disabled={mode === 'strip' || direction === 'vertical'}
                onclick={() => {
                  set('pageLayout', l.value);
                  modeMenu = false;
                }}
              >
                <span>{l.label}</span>
                {#if prefs.pageLayout === l.value}<Check size={15} strokeWidth={2.6} />{/if}
              </button>
            {/each}
          </div>
        {/if}
      </div>
      <button
        class="tool"
        aria-label="Reader settings"
        aria-pressed={panelOpen}
        onclick={() => (panelOpen = !panelOpen)}
      >
        <SlidersHorizontal size={17} strokeWidth={2.2} />
      </button>
      <button class="tool" aria-label="Keyboard shortcuts" onclick={() => (helpOpen = true)}>
        <Keyboard size={17} strokeWidth={2.2} />
      </button>
    </div>
    <button class="icon" aria-label="Close reader" onclick={exit}>
      <X size={18} strokeWidth={2.4} />
    </button>
  </header>

  <footer
    class="bottom"
    onpointerenter={() => (overChrome = true)}
    onpointerleave={() => (overChrome = false)}
  >
    {#if prefs.thumbnails && data}
      <Thumbnails pages={data.pages} current={pageIdx} {bookmarks} {rtl} onseek={(i) => goToPage(i)} />
    {/if}
    <div class="bar" class:rtl>
      <button
        class="chap prev"
        disabled={!data?.prev}
        onclick={() => prevChapter()}
        aria-label="Previous chapter"
      >
        {#if rtl}{#if data?.prev}{short(data.prev)}{/if}<ChevronRight
            size={16}
            strokeWidth={2.4}
          />{:else}<ChevronLeft size={16} strokeWidth={2.4} />{#if data?.prev}{short(data.prev)}{/if}{/if}
      </button>
      {#if data}
        <PageSlider {total} current={sliderPages} {rtl} {srcs} {bookmarks} onseek={goToPage} />
      {:else}
        <div class="slider-placeholder"></div>
      {/if}
      <div class="count-wrap">
        <button class="count" onclick={openGoto} aria-label="Go to page">
          {pageLabel(sliderPages, total)}
        </button>
        {#if gotoOpen}
          <form class="goto" onsubmit={submitGoto} transition:fade={{ duration: 100 }}>
            <label for="reader-goto">Go to page</label>
            <input
              id="reader-goto"
              type="number"
              min="1"
              max={total}
              bind:value={gotoValue}
              use:focusSelect
              onblur={() => (gotoOpen = false)}
            />
            <span>of {total}</span>
          </form>
        {/if}
      </div>
      <button
        class="chap next"
        disabled={!data?.next}
        onclick={() => nextChapter()}
        aria-label="Next chapter"
      >
        {#if rtl}<ChevronLeft size={16} strokeWidth={2.4} />{#if data?.next}{short(
              data.next,
            )}{/if}{:else}{#if data?.next}{short(data.next)}{/if}<ChevronRight
            size={16}
            strokeWidth={2.4}
          />{/if}
      </button>
      <div class="capsule">
        <button
          class="tool"
          aria-label="Thumbnails"
          aria-pressed={prefs.thumbnails}
          onclick={() => set('thumbnails', !prefs.thumbnails)}
        >
          <GalleryHorizontalEnd size={17} strokeWidth={2.2} />
        </button>
        <button
          class="tool"
          aria-label={autoOn ? 'Stop auto-scroll' : 'Auto-scroll'}
          aria-pressed={autoOn}
          onclick={() => (autoOn ? stopAuto() : startAuto())}
        >
          {#if autoOn}<Pause size={16} strokeWidth={2.2} />{:else}<Play size={16} strokeWidth={2.2} />{/if}
        </button>
        <button class="tool" aria-label="Full screen" onclick={toggleFullscreen}>
          {#if fullscreen}<Minimize size={16} strokeWidth={2.2} />{:else}<Maximize
              size={16}
              strokeWidth={2.2}
            />{/if}
        </button>
      </div>
    </div>
  </footer>

  <ReaderPanel
    bind:open={panelOpen}
    {prefs}
    {mode}
    spreadsShown={spreadsOn}
    {bookmarks}
    {total}
    {set}
    setMode={(m) => choose(m)}
    onjump={(p) => {
      goToPage(p);
    }}
    onunbookmark={(p) => setBookmarks(bookmarks.filter((b) => b !== p))}
  />
  <ShortcutsOverlay bind:open={helpOpen} />
</div>

<style>
  .reader {
    position: fixed;
    inset: 0;
    overflow: hidden;
    background: var(--color-bg);
    color: #fff;
    font-family: var(--font-sans);
  }
  :global(:root[data-theme='dark']) .reader {
    background: #0e0e10;
  }
  .reader.cursor-off,
  .reader.cursor-off :global(*) {
    cursor: none !important;
  }
  .stage {
    position: absolute;
    inset: 0;
    transition: opacity var(--dur-base) var(--ease-out);
  }
  .stage.dim {
    opacity: 0.45;
  }
  .warm {
    position: absolute;
    inset: 0;
    background: #ff9b3d;
    mix-blend-mode: multiply;
    pointer-events: none;
  }
  .scrim,
  .top,
  .bottom {
    transition: opacity var(--dur-base) var(--ease-out);
  }
  .hidden .scrim,
  .hidden .top,
  .hidden .bottom {
    opacity: 0;
    pointer-events: none;
  }
  /* Gradients, not blur: dark top 120 px and bottom 150 px behind the bars. */
  .scrim {
    position: absolute;
    inset: 0;
    pointer-events: none;
    background:
      linear-gradient(to bottom, rgb(0 0 0 / 0.62), transparent 120px),
      linear-gradient(to top, rgb(0 0 0 / 0.7), transparent 150px);
  }
  .top {
    position: absolute;
    top: 0;
    left: 0;
    right: 0;
    z-index: 5;
    display: flex;
    align-items: center;
    gap: 10px;
    padding: 14px 24px;
  }
  .mac .top {
    padding-left: 88px; /* clear of the traffic lights */
  }
  .titles {
    flex: 1;
    min-width: 0;
    display: flex;
    align-items: baseline;
    gap: 8px;
    white-space: nowrap;
    overflow: hidden;
  }
  .titles strong {
    font: 650 14.5px/1.2 var(--font-sans);
    overflow: hidden;
    text-overflow: ellipsis;
    flex-shrink: 1;
  }
  .titles .dot {
    color: rgb(255 255 255 / 0.4);
  }
  .titles .chapter {
    font: 500 13.5px/1.2 var(--font-sans);
    color: rgb(255 255 255 / 0.72);
    overflow: hidden;
    text-overflow: ellipsis;
  }
  .capsule {
    display: flex;
    align-items: center;
    gap: 2px;
    padding: 0 4px;
    border-radius: 999px;
    background: rgb(28 28 34 / 0.62);
    border: 1px solid rgb(255 255 255 / 0.12);
  }
  .icon {
    display: grid;
    place-items: center;
    flex: none;
    width: 38px;
    height: 38px;
    border-radius: 50%;
    border: 1px solid rgb(255 255 255 / 0.12);
    background: rgb(28 28 34 / 0.62);
    color: #fff;
    cursor: pointer;
  }
  .icon:hover {
    background: rgb(48 48 56 / 0.8);
  }
  .tool {
    display: inline-flex;
    align-items: center;
    justify-content: center;
    gap: 6px;
    min-width: 36px;
    height: 36px;
    padding: 0 9px;
    border: 0;
    border-radius: 999px;
    background: transparent;
    color: #fff;
    font: 600 12.5px/1 var(--font-sans);
    cursor: pointer;
  }
  .tool:hover,
  .tool[aria-pressed='true'],
  .tool[aria-expanded='true'] {
    background: rgb(255 255 255 / 0.12);
  }
  .tool[aria-pressed='true'] :global(svg) {
    color: var(--mode-accent);
  }
  .tool.wide {
    padding: 0 10px 0 12px;
  }
  .menu-wrap {
    position: relative;
  }
  .menu-scrim {
    position: fixed;
    inset: 0;
    z-index: 6;
    border: 0;
    background: transparent;
    cursor: default;
  }
  .menu {
    position: absolute;
    top: 44px;
    right: -6px;
    z-index: 7;
    width: 220px;
    padding: 6px;
    border-radius: 14px;
    background: rgb(16 16 20 / 0.96);
    border: 1px solid rgb(255 255 255 / 0.12);
    box-shadow: 0 18px 50px rgb(0 0 0 / 0.5);
  }
  .menu p {
    margin: 8px 10px 4px;
    font: 600 11px/1 var(--font-sans);
    letter-spacing: 0.05em;
    text-transform: uppercase;
    color: rgb(255 255 255 / 0.45);
  }
  .menu button {
    display: flex;
    align-items: center;
    justify-content: space-between;
    width: 100%;
    height: 34px;
    padding: 0 10px;
    border: 0;
    border-radius: 9px;
    background: transparent;
    color: #fff;
    font: 500 13.5px/1 var(--font-sans);
    text-align: left;
    cursor: pointer;
  }
  .menu button:hover:not(:disabled) {
    background: rgb(255 255 255 / 0.1);
  }
  .menu button:disabled {
    opacity: 0.4;
    cursor: default;
  }
  .menu button :global(svg) {
    color: var(--mode-accent);
  }
  .bottom {
    position: absolute;
    left: 0;
    right: 0;
    bottom: 0;
    z-index: 5;
    display: grid;
    gap: 6px;
    padding: 0 24px 14px;
  }
  .bar {
    display: flex;
    align-items: center;
    gap: 14px;
  }
  .bar.rtl .prev {
    order: 3;
  }
  .bar.rtl .next {
    order: -1;
  }
  .bar.rtl :global(.track) {
    order: 1;
  }
  .bar.rtl .count-wrap {
    order: 2;
  }
  .bar.rtl .capsule {
    order: 4;
  }
  .chap {
    display: inline-flex;
    align-items: center;
    gap: 2px;
    height: 32px;
    padding: 0 8px;
    border: 0;
    border-radius: 999px;
    background: transparent;
    color: rgb(255 255 255 / 0.75);
    font: 600 12.5px/1 var(--font-sans);
    white-space: nowrap;
    cursor: pointer;
  }
  .chap:hover:not(:disabled) {
    background: rgb(255 255 255 / 0.1);
    color: #fff;
  }
  .chap:disabled {
    opacity: 0.3;
    cursor: default;
  }
  .slider-placeholder {
    flex: 1;
  }
  .count-wrap {
    position: relative;
  }
  .count {
    min-width: 76px;
    height: 30px;
    padding: 0 8px;
    border: 0;
    border-radius: 8px;
    background: transparent;
    color: #fff;
    font: 650 12.5px/1 var(--font-sans);
    font-variant-numeric: tabular-nums;
    cursor: pointer;
  }
  .count:hover {
    background: rgb(255 255 255 / 0.1);
  }
  .goto {
    position: absolute;
    bottom: 40px;
    left: 50%;
    display: flex;
    align-items: center;
    gap: 8px;
    padding: 8px 12px;
    transform: translateX(-50%);
    border-radius: 12px;
    background: rgb(16 16 20 / 0.96);
    border: 1px solid rgb(255 255 255 / 0.12);
    box-shadow: 0 12px 34px rgb(0 0 0 / 0.45);
    white-space: nowrap;
    font: 500 12.5px/1 var(--font-sans);
    color: rgb(255 255 255 / 0.7);
  }
  .goto input {
    width: 64px;
    height: 28px;
    padding: 0 8px;
    border: 1px solid rgb(255 255 255 / 0.16);
    border-radius: 8px;
    background: rgb(255 255 255 / 0.08);
    color: #fff;
    font: 600 13px/1 var(--font-sans);
    font-variant-numeric: tabular-nums;
    outline: none;
  }
  .goto input:focus {
    border-color: var(--mode-accent);
  }
  .center {
    position: absolute;
    inset: 0;
    z-index: 3;
    display: grid;
    place-items: center;
    pointer-events: none;
  }
  .center .message {
    pointer-events: auto;
  }
  .spinner {
    width: 30px;
    height: 30px;
    border-radius: 50%;
    border: 3px solid rgb(255 255 255 / 0.2);
    border-top-color: #fff;
    animation: spin 0.8s linear infinite;
  }
  @keyframes spin {
    to {
      transform: rotate(360deg);
    }
  }
  .message {
    display: grid;
    gap: 8px;
    max-width: 420px;
    padding: 20px 24px;
    border-radius: 18px;
    background: rgb(16 16 20 / 0.92);
    border: 1px solid rgb(255 255 255 / 0.12);
    text-align: center;
    font-size: 14px;
  }
  .message span {
    color: rgb(255 255 255 / 0.7);
  }
  .actions {
    display: flex;
    justify-content: center;
    gap: 8px;
    margin-top: 6px;
  }
  .actions button {
    height: 32px;
    padding: 0 14px;
    border: 0;
    border-radius: 999px;
    background: var(--mode-accent);
    color: var(--mode-on, #fff);
    font: 600 13px/1 var(--font-sans);
    cursor: pointer;
  }
  .actions .ghost {
    background: rgb(255 255 255 / 0.1);
  }
  .hud {
    position: absolute;
    top: 50%;
    left: 50%;
    z-index: 4;
    padding: 10px 16px;
    transform: translate(-50%, -50%);
    border-radius: 14px;
    background: rgb(16 16 20 / 0.88);
    border: 1px solid rgb(255 255 255 / 0.12);
    font: 650 14px/1 var(--font-sans);
    pointer-events: none;
  }
</style>
