<script lang="ts">
  import { artFor } from './art';

  /**
   * Generated artwork for covers, stills and backdrops: a seeded dusk gradient, a sun or moon and layered
   * ridges, like the iOS `MediaPlaceholder` but with more character. Replaced by `yorin://cover/…` images later.
   */
  let {
    seed,
    ratio = '2 / 3',
    title,
    caption,
    rounded = true,
    class: className = '',
  }: {
    seed: string;
    ratio?: string;
    title?: string;
    caption?: string;
    rounded?: boolean;
    class?: string;
  } = $props();

  const [rw, rh] = $derived(ratio.split('/').map((n) => parseFloat(n)) as [number, number]);
  const W = 200;
  const H = $derived(Math.round((W * rh) / rw));
  const a = $derived(artFor(seed, W, H));
  const pid = $props.id();
  const id = 'art' + pid.replace(/[^a-z0-9]/gi, '');
</script>

<div class="art {className}" class:rounded style:aspect-ratio={ratio}>
  <svg viewBox="0 0 {W} {H}" preserveAspectRatio="xMidYMid slice" aria-hidden="true">
    <defs>
      <linearGradient id="{id}-sky" x1="0" y1="0" x2="0.4" y2="1">
        <stop offset="0" stop-color="hsl({a.hue} {a.sat}% 58%)" />
        <stop offset="0.55" stop-color="hsl({a.hue2} {a.sat + 10}% 36%)" />
        <stop offset="1" stop-color="hsl({a.hue2} {a.sat}% 14%)" />
      </linearGradient>
      <radialGradient id="{id}-glow">
        <stop offset="0" stop-color="hsl({(a.hue + 40) % 360} 100% 86%)" stop-opacity="0.95" />
        <stop offset="0.5" stop-color="hsl({(a.hue + 30) % 360} 90% 72%)" stop-opacity="0.35" />
        <stop offset="1" stop-color="hsl({a.hue} 80% 60%)" stop-opacity="0" />
      </radialGradient>
      <clipPath id="{id}-sun"><circle cx={a.sunX} cy={a.sunY} r={a.sunR} /></clipPath>
    </defs>
    <rect width={W} height={H} fill="url(#{id}-sky)" />
    <circle cx={a.sunX} cy={a.sunY} r={a.sunR * 2.4} fill="url(#{id}-glow)" />
    {#if a.motif === 'moon'}
      <circle cx={a.sunX} cy={a.sunY} r={a.sunR} fill="hsl({(a.hue + 40) % 360} 60% 92%)" />
      <circle
        cx={a.sunX + a.sunR * 0.42}
        cy={a.sunY - a.sunR * 0.28}
        r={a.sunR * 0.86}
        fill="hsl({a.hue} {a.sat}% 52%)"
      />
    {:else if a.motif === 'rings'}
      <circle
        cx={a.sunX}
        cy={a.sunY}
        r={a.sunR}
        fill="none"
        stroke="hsl({(a.hue + 40) % 360} 80% 90%)"
        stroke-width="3"
      />
      <circle
        cx={a.sunX}
        cy={a.sunY}
        r={a.sunR * 0.62}
        fill="hsl({(a.hue + 40) % 360} 80% 90%)"
        opacity="0.85"
      />
    {:else if a.motif === 'stripes'}
      <g clip-path="url(#{id}-sun)">
        <circle cx={a.sunX} cy={a.sunY} r={a.sunR} fill="hsl({(a.hue + 50) % 360} 90% 82%)" />
        {#each [0.35, 0.55, 0.72, 0.86] as f (f)}
          <rect
            x={a.sunX - a.sunR}
            y={a.sunY - a.sunR + a.sunR * 2 * f}
            width={a.sunR * 2}
            height={a.sunR * 0.09}
            fill="hsl({a.hue2} {a.sat}% 38%)"
          />
        {/each}
      </g>
    {:else}
      <circle cx={a.sunX} cy={a.sunY} r={a.sunR} fill="hsl({(a.hue + 45) % 360} 95% 84%)" />
    {/if}
    {#each a.ridges as d, i (i)}
      <path {d} fill="hsl({a.hue2} {a.sat - 5}% {30 - i * 8}%)" opacity={0.75 + i * 0.12} />
    {/each}
  </svg>
  {#if title}
    <div class="title">
      {#if caption}<span class="cap">{caption}</span>{/if}
      <span class="name">{title}</span>
    </div>
  {/if}
</div>

<style>
  .art {
    position: relative;
    overflow: hidden;
    width: 100%;
    background: #222;
    isolation: isolate;
  }
  .rounded {
    border-radius: var(--art-radius, var(--radius-md));
  }
  svg {
    position: absolute;
    inset: 0;
    width: 100%;
    height: 100%;
  }
  /* A whisper of grain so the gradients don't band. */
  .art::after {
    content: '';
    position: absolute;
    inset: 0;
    background-image: url("data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' width='120' height='120'%3E%3Cfilter id='n'%3E%3CfeTurbulence type='fractalNoise' baseFrequency='.9' numOctaves='2' stitchTiles='stitch'/%3E%3C/filter%3E%3Crect width='120' height='120' filter='url(%23n)' opacity='.5'/%3E%3C/svg%3E");
    mix-blend-mode: overlay;
    opacity: 0.22;
    pointer-events: none;
  }
  .title {
    position: absolute;
    inset: auto 0 0 0;
    padding: 28% 10% 9%;
    display: flex;
    flex-direction: column;
    gap: 2px;
    color: #fff;
    background: linear-gradient(transparent, rgb(0 0 0 / 0.45));
    z-index: 1;
  }
  .name {
    font-weight: 700;
    font-size: clamp(11px, 9cqw, 22px);
    line-height: 1.05;
    letter-spacing: -0.01em;
    text-wrap: balance;
    text-shadow: 0 1px 8px rgb(0 0 0 / 0.3);
  }
  .art {
    container-type: inline-size;
  }
  .cap {
    font-size: clamp(8px, 5cqw, 11px);
    font-weight: 700;
    letter-spacing: 0.12em;
    text-transform: uppercase;
    opacity: 0.8;
  }
</style>
