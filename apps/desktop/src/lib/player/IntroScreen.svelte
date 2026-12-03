<script lang="ts">
  import { fade } from 'svelte/transition';

  /**
   * The screen while a stream is found and opened, after Stremio's: the title's logo breathing and filling with its
   * colour, left to right, over its dimmed, blurred backdrop. Without a logo (anime, a 404) the title stands in, set
   * large and filled the same way. It fades out on the first frame.
   */
  let {
    title,
    logoUrl = null,
    backdropUrl = null,
    status = null,
  }: {
    title: string;
    logoUrl?: string | null;
    backdropUrl?: string | null;
    /** A quiet line under the mark ("P2P · Finding peers…"). */
    status?: string | null;
  } = $props();

  // The logo shows once it has loaded (the title until then); one that fails to load is dropped for good.
  let loaded = $state<string | null>(null);
  let failed = $state<string | null>(null);
  const logo = $derived(logoUrl && logoUrl !== failed ? logoUrl : null);
  const showLogo = $derived(logo !== null && loaded === logo);
</script>

<div class="intro" out:fade={{ duration: 420 }} role="status" aria-label="Loading {title}">
  {#if backdropUrl}<img class="backdrop" src={backdropUrl} alt="" />{/if}
  <div class="veil"></div>

  <div class="mark">
    {#if logo}
      <!-- Loads hidden; the pair below takes over once it has. -->
      <img class="probe" src={logo} alt="" onload={() => (loaded = logo)} onerror={() => (failed = logo)} />
    {/if}
    {#if showLogo}
      <div class="art" in:fade={{ duration: 260 }}>
        <img class="base" src={logo} alt="" />
        <img class="fill" src={logo} alt={title} />
      </div>
    {:else if title}
      <div class="art word">
        <span class="base">{title}</span>
        <span class="fill" aria-hidden="true">{title}</span>
      </div>
    {/if}
    {#if status}<p class="status">{status}</p>{/if}
  </div>
</div>

<style>
  .intro {
    position: absolute;
    inset: 0;
    display: grid;
    place-items: center;
    overflow: hidden;
    background: #000;
  }
  .backdrop {
    position: absolute;
    inset: -48px;
    width: calc(100% + 96px);
    height: calc(100% + 96px);
    object-fit: cover;
    filter: blur(30px) saturate(1.15) brightness(0.42);
    animation: drift 22s var(--ease-in-out) infinite alternate;
  }
  .veil {
    position: absolute;
    inset: 0;
    background: radial-gradient(ellipse at center, rgb(0 0 0 / 0.1) 0%, rgb(0 0 0 / 0.72) 100%);
  }
  .mark {
    position: relative;
    display: grid;
    justify-items: center;
    gap: 26px;
    animation: breathe 2.8s var(--ease-in-out) infinite;
  }
  .probe {
    position: absolute;
    width: 1px;
    height: 1px;
    opacity: 0;
  }
  .art {
    position: relative;
    display: grid;
  }
  /* Both layers in one cell: the grey one under, the coloured one revealed over it. */
  .art > * {
    grid-area: 1 / 1;
  }
  .art img {
    display: block;
    width: min(44vw, 520px);
    max-height: 24vh;
    object-fit: contain;
  }
  .word {
    max-width: min(72vw, 900px);
    font: 800 clamp(34px, 6vw, 76px) / 1.04 var(--font-sans);
    letter-spacing: -0.025em;
    text-align: center;
    text-wrap: balance;
  }
  .base {
    filter: grayscale(1) brightness(1.7);
    opacity: 0.26;
    animation: glow 2.8s var(--ease-in-out) infinite;
  }
  .word .base {
    color: #fff;
    filter: none;
  }
  /* The colour sweeps in left to right behind a soft edge, holds, fades, and starts again. */
  .fill {
    -webkit-mask-image: linear-gradient(100deg, #000 0 42%, transparent 58%);
    mask-image: linear-gradient(100deg, #000 0 42%, transparent 58%);
    -webkit-mask-size: 260% 100%;
    mask-size: 260% 100%;
    -webkit-mask-repeat: no-repeat;
    mask-repeat: no-repeat;
    filter: drop-shadow(0 0 22px rgb(255 255 255 / 0.16));
    animation: fill 2.8s cubic-bezier(0.65, 0, 0.35, 1) infinite;
  }
  .word .fill {
    color: #fff;
  }
  .status {
    margin: 0;
    font: 600 13px/1.3 var(--font-sans);
    letter-spacing: 0.02em;
    color: rgb(255 255 255 / 0.6);
  }
  @keyframes fill {
    0% {
      -webkit-mask-position: 100% 0;
      mask-position: 100% 0;
      opacity: 1;
    }
    62%,
    84% {
      -webkit-mask-position: 0% 0;
      mask-position: 0% 0;
      opacity: 1;
    }
    100% {
      -webkit-mask-position: 0% 0;
      mask-position: 0% 0;
      opacity: 0;
    }
  }
  @keyframes breathe {
    0%,
    100% {
      transform: scale(0.985);
    }
    50% {
      transform: scale(1.015);
    }
  }
  @keyframes glow {
    0%,
    100% {
      opacity: 0.2;
    }
    50% {
      opacity: 0.34;
    }
  }
  @keyframes drift {
    from {
      transform: scale(1.04) translate3d(-1%, 0, 0);
    }
    to {
      transform: scale(1.1) translate3d(1%, -1%, 0);
    }
  }
  @media (prefers-reduced-motion: reduce) {
    .mark,
    .base,
    .backdrop {
      animation: none;
    }
    .fill {
      animation: none;
      -webkit-mask-image: none;
      mask-image: none;
      opacity: 0.85;
    }
  }
</style>
