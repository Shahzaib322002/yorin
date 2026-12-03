<script lang="ts">
  /**
   * Copied from apps/desktop/src/lib/ds/brand. The Crescent O mark (brand pack, icon.svg): a ring cut into a crescent and a four-point star.
   * `tile` draws the app-icon tile behind it; without it the mark sits on whatever is underneath.
   */
  let {
    size = 64,
    tile = true,
    glow = false,
    moon = '#F3EAD3',
    star = '#FFC27A',
    label = 'Yorin',
  }: {
    size?: number;
    tile?: boolean;
    glow?: boolean;
    moon?: string;
    star?: string;
    label?: string;
  } = $props();
  const pid = $props.id();
  const uid = 'co' + pid.replace(/[^a-z0-9]/gi, '');
</script>

<svg
  width={size}
  height={size}
  viewBox="0 0 100 100"
  class:glow
  role={label ? 'img' : undefined}
  aria-label={label || undefined}
  aria-hidden={label ? undefined : 'true'}
>
  {#if tile}
    <defs>
      <linearGradient id="{uid}-g" x1="0" y1="0" x2="1" y2="1">
        <stop offset="0" stop-color="#2A2B6E" />
        <stop offset="1" stop-color="#121338" />
      </linearGradient>
    </defs>
    <rect width="100" height="100" rx="22.5" fill="url(#{uid}-g)" />
    <rect
      x="0.3"
      y="0.3"
      width="99.4"
      height="99.4"
      rx="22.3"
      fill="none"
      stroke="#fff"
      stroke-opacity=".08"
      stroke-width=".6"
    />
  {/if}
  <path
    d="M19.2,51.8a29,29 0 1,0 58,0a29,29 0 1,0 -58,0ZM32,47.2a20.8,20.8 0 1,0 41.6,0a20.8,20.8 0 1,0 -41.6,0Z"
    fill={moon}
    fill-rule="evenodd"
  />
  <path
    class="star"
    d="M75.42,16.38C76.74,23.26 76.74,23.26 83.62,24.58C76.74,25.89 76.74,25.89 75.42,32.78C74.11,25.89 74.11,25.89 67.22,24.58C74.11,23.26 74.11,23.26 75.42,16.38Z"
    fill={star}
  />
</svg>

<style>
  svg {
    display: block;
    flex: none;
  }
  .glow {
    filter: drop-shadow(0 18px 40px rgb(10 10 40 / 0.45));
  }
  .star {
    transform-origin: 75.4px 24.6px;
  }
  @media (prefers-reduced-motion: no-preference) {
    .star {
      animation: twinkle 4.8s ease-in-out infinite;
    }
  }
  @keyframes twinkle {
    0%,
    86%,
    100% {
      transform: scale(1) rotate(0);
    }
    92% {
      transform: scale(1.25) rotate(45deg);
    }
  }
</style>
