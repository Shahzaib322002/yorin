<script lang="ts">
  /**
   * The cold-launch intro (docs/brand-launch-animation.md): the Crescent O's crescent sweeps around the ring,
   * the star lights with a soft bloom, then the logo eases out over the app. It never holds the app back: the
   * app renders underneath from the start and the intro leaves at max(ready, 640 ms); if the app is still
   * loading after the entrance, the glow breathes until it is. Once per launch (not on a webview reload), never
   * on /dev routes. Reduce Motion (system or Settings) shows the finished logo and only fades.
   */
  import { page } from '$app/state';
  import { settings } from '$lib/settings/settings.svelte';

  let { ready }: { ready: boolean } = $props();

  const MIN_EXIT = 640;
  const ENTRANCE = 860;
  const REDUCED_MIN = 200;
  const KEY = 'yorin.launchIntro';

  const started = performance.now();
  const reduced =
    settings.value.reduceMotion === 'on' || window.matchMedia('(prefers-reduced-motion: reduce)').matches;
  const light = settings.scheme === 'light';

  function firstShowing(): boolean {
    if (page.url.pathname.startsWith('/dev')) return false;
    try {
      if (sessionStorage.getItem(KEY)) return false;
      sessionStorage.setItem(KEY, '1');
    } catch {
      // No storage: show it; a reload replaying it is harmless.
    }
    return true;
  }

  let visible = $state(firstShowing());
  let hold = $state(false);
  let out = $state(false);

  $effect(() => {
    if (!visible || reduced) return;
    const t = setTimeout(() => (hold = !out), ENTRANCE);
    return () => clearTimeout(t);
  });

  $effect(() => {
    if (!visible || !ready || out) return;
    const wait = Math.max(0, (reduced ? REDUCED_MIN : MIN_EXIT) - (performance.now() - started));
    const t = setTimeout(() => (out = true), wait);
    return () => clearTimeout(t);
  });

  const RING =
    'M19.2,51.8a29,29 0 1,0 58,0a29,29 0 1,0 -58,0ZM32,47.2a20.8,20.8 0 1,0 41.6,0a20.8,20.8 0 1,0 -41.6,0Z';
  const STAR =
    'M75.42,16.38C76.74,23.26 76.74,23.26 83.62,24.58C76.74,25.89 76.74,25.89 75.42,32.78C74.11,25.89 74.11,25.89 67.22,24.58C74.11,23.26 74.11,23.26 75.42,16.38Z';
</script>

{#if visible}
  <div
    class="intro"
    class:light
    class:reduced
    class:hold
    class:out
    aria-hidden="true"
    onanimationend={(e) => e.target === e.currentTarget && out && (visible = false)}
  >
    <svg viewBox="0 0 100 100">
      <defs>
        <radialGradient id="yorin-intro-glow" cx="48.2" cy="51.8" r="46" gradientUnits="userSpaceOnUse">
          <stop offset="0.4" class="g0" />
          <stop offset="0.62" class="g1" />
          <stop offset="0.8" class="g2" />
          <stop offset="1" class="g0" />
        </radialGradient>
        <radialGradient id="yorin-intro-flare" cx="75.42" cy="24.58" r="16" gradientUnits="userSpaceOnUse">
          <stop offset="0" class="f1" />
          <stop offset="1" class="f0" />
        </radialGradient>
        <mask id="yorin-intro-sweep" maskUnits="userSpaceOnUse" x="0" y="0" width="100" height="100">
          <circle
            class="sweep"
            cx="48.2"
            cy="51.8"
            r="21.5"
            fill="none"
            stroke="#fff"
            stroke-width="17"
            pathLength="100"
            stroke-dasharray="100 120"
            transform="rotate(-45 48.2 51.8)"
          />
        </mask>
      </defs>
      <g class="logo">
        <circle class="glow" cx="48.2" cy="51.8" r="46" fill="url(#yorin-intro-glow)" />
        <g class="mark">
          <path class="moon ghost" fill-rule="evenodd" d={RING} />
          <path class="moon" fill-rule="evenodd" mask="url(#yorin-intro-sweep)" d={RING} />
        </g>
        <circle class="flare" cx="75.42" cy="24.58" r="16" fill="url(#yorin-intro-flare)" />
        <path class="star" d={STAR} />
      </g>
    </svg>
  </div>
{/if}

<style>
  .intro {
    --intro-bg: #0f1030;
    --intro-moon: #f3ead3;
    --intro-star: #ffc27a;
    --intro-glow: 243 234 211;
    --intro-flare: 255 194 122;
    --intro-ghost: 0.14;
    position: fixed;
    inset: 0;
    z-index: 10000;
    display: grid;
    place-items: center;
    background: var(--intro-bg);
    pointer-events: none;
  }
  .intro.light {
    --intro-bg: #f6f1e6;
    --intro-moon: #1e1f55;
    --intro-star: #f2a54e;
    --intro-glow: 52 54 160;
    --intro-flare: 242 165 78;
    --intro-ghost: 0.1;
  }
  svg {
    width: 168px;
    height: 168px;
    overflow: visible;
  }
  .g0 {
    stop-color: rgb(var(--intro-glow));
    stop-opacity: 0;
  }
  .g1 {
    stop-color: rgb(var(--intro-glow));
    stop-opacity: 0.2;
  }
  .g2 {
    stop-color: rgb(var(--intro-glow));
    stop-opacity: 0.06;
  }
  .f1 {
    stop-color: rgb(var(--intro-flare));
    stop-opacity: 0.55;
  }
  .f0 {
    stop-color: rgb(var(--intro-flare));
    stop-opacity: 0;
  }
  .moon {
    fill: var(--intro-moon);
  }
  .ghost {
    opacity: var(--intro-ghost);
  }
  .star {
    fill: var(--intro-star);
  }
  .logo,
  .mark,
  .glow,
  .star,
  .flare {
    transform-box: view-box;
  }
  .logo,
  .mark,
  .glow {
    transform-origin: 48.2px 51.8px;
  }
  .star,
  .flare {
    transform-origin: 75.42px 24.58px;
  }
  .mark {
    animation: intro-turn 700ms cubic-bezier(0.2, 0.8, 0.2, 1) both;
  }
  .sweep {
    animation: intro-sweep 520ms cubic-bezier(0.55, 0, 0.25, 1) 60ms both;
  }
  .glow {
    animation: intro-glow 480ms ease-out 360ms both;
  }
  .star {
    animation: intro-star 380ms cubic-bezier(0.3, 0.9, 0.3, 1.2) 440ms both;
  }
  .flare {
    animation: intro-flare 420ms ease-out 480ms both;
  }
  .hold .glow {
    animation: intro-breathe 1600ms ease-in-out infinite alternate;
  }
  .out {
    animation: intro-fade 300ms cubic-bezier(0.2, 0, 0.2, 1) 40ms both;
  }
  .out .logo {
    animation: intro-logo-out 260ms cubic-bezier(0.4, 0, 0.7, 0.2) both;
  }

  /* Reduce Motion: the finished logo, no sweep or turn; the exit is a plain fade. */
  .reduced .mark,
  .reduced .sweep,
  .reduced .glow,
  .reduced .star,
  .reduced .flare {
    animation: none;
  }
  .reduced .glow {
    opacity: 0.6;
  }
  .reduced .flare {
    opacity: 0;
  }
  .reduced .sweep {
    stroke-dashoffset: 0;
  }
  .reduced.out {
    animation-duration: 180ms;
    animation-delay: 0ms;
  }
  .reduced.out .logo {
    animation: intro-fade 180ms ease-out both;
  }

  @keyframes intro-turn {
    from {
      transform: rotate(-28deg) scale(0.94);
    }
  }
  @keyframes intro-sweep {
    from {
      stroke-dashoffset: 100;
    }
    to {
      stroke-dashoffset: 0;
    }
  }
  @keyframes intro-glow {
    0% {
      opacity: 0;
      transform: scale(0.75);
    }
    55% {
      opacity: 1;
      transform: scale(1);
    }
    100% {
      opacity: 0.6;
      transform: scale(1.04);
    }
  }
  @keyframes intro-star {
    0% {
      opacity: 0;
      transform: scale(0) rotate(-90deg);
    }
    60% {
      opacity: 1;
      transform: scale(1.2) rotate(-8deg);
    }
    100% {
      opacity: 1;
      transform: scale(1) rotate(0);
    }
  }
  @keyframes intro-flare {
    0% {
      opacity: 0;
      transform: scale(0.4);
    }
    35% {
      opacity: 1;
    }
    100% {
      opacity: 0;
      transform: scale(1.6);
    }
  }
  @keyframes intro-breathe {
    from {
      opacity: 0.6;
    }
    to {
      opacity: 0.85;
    }
  }
  @keyframes intro-fade {
    to {
      opacity: 0;
    }
  }
  @keyframes intro-logo-out {
    to {
      opacity: 0;
      transform: scale(1.14);
    }
  }
</style>
