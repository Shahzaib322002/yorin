<script lang="ts" module>
  /** The logo tiles of iOS `TrackerLogo` (J2K's logos and tile colours); Trakt and Simkl have no bitmap. */
  const logos: Record<string, { src?: string; tile: string; pad?: number }> = {
    anilist: { src: '/trackers/anilist.png', tile: '#121923', pad: 0.14 },
    myanimelist: { src: '/trackers/myanimelist.png', tile: '#2E52A2', pad: 0.1 },
    kitsu: { src: '/trackers/kitsu.png', tile: '#332532', pad: 0.14 },
    mangaupdates: { src: '/trackers/mangaupdates.png', tile: 'transparent', pad: 0 },
    trakt: { tile: '#ED1C24' },
    simkl: { tile: '#1C1C1E' },
  };
</script>

<script lang="ts">
  /** A tracker's logo tile (iOS `TrackerLogo`): the logo on its tile, or the monogram on the brand colour. */
  let {
    tracker,
    short,
    color,
    size = 20,
  }: { tracker?: string; short: string; color: string; size?: number } = $props();

  const logo = $derived(tracker ? logos[tracker] : undefined);
  let broken = $state(false);
</script>

<span
  class="mark"
  class:clear={logo?.tile === 'transparent'}
  style:background={logo?.tile ?? color}
  style:width="{size}px"
  style:height="{size}px"
  style:padding={logo?.src && !broken ? `${Math.round(size * (logo.pad ?? 0))}px` : undefined}
  style:font-size="{Math.round(size * (short.length > 2 ? 0.34 : 0.42))}px"
  aria-hidden="true"
>
  {#if logo?.src && !broken}
    <img src={logo.src} alt="" draggable="false" onerror={() => (broken = true)} />
  {:else}
    {short}
  {/if}
</span>

<style>
  .mark {
    flex: none;
    display: inline-grid;
    place-items: center;
    box-sizing: border-box;
    border-radius: 24%;
    overflow: hidden;
    color: #fff;
    font-weight: 800;
    letter-spacing: -0.02em;
    box-shadow: inset 0 0 0 0.5px rgb(255 255 255 / 0.14);
  }
  .mark.clear {
    box-shadow: none;
  }
  img {
    width: 100%;
    height: 100%;
    object-fit: contain;
    display: block;
  }
</style>
