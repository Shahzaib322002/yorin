<script lang="ts">
  import Icon from './Icon.svelte';
  import { initials, posterAccent, posterIcon, usableSrc, type PosterKind } from './poster';

  /**
   * Every cover, poster, still, backdrop and avatar in the app. A tinted gradient with the title's initials (or the
   * kind's icon) sits underneath; the real image fades in on top once it has decoded and simply disappears when it
   * fails (404, refused, empty URL), so there is never a broken-image icon or alt text.
   */
  let {
    src,
    title = '',
    kind = 'manga',
    ratio = '2 / 3',
    fit = 'cover',
    icon,
    rounded = true,
    bare = false,
    class: className = '',
  }: {
    src: string | null | undefined;
    title?: string | null;
    kind?: PosterKind;
    ratio?: string | null;
    fit?: 'cover' | 'contain';
    /** Show the kind's icon instead of initials (stills, backdrops). */
    icon?: boolean;
    rounded?: boolean;
    /** No placeholder at all (hero backdrops): transparent until the image arrives. */
    bare?: boolean;
    class?: string;
  } = $props();

  let failed = $state<string | null>(null);
  let loaded = $state<string | null>(null);
  const live = $derived(usableSrc(src) && failed !== src ? src : null);
  const text = $derived(icon ? '' : initials(title));
  const shown = $derived(live !== null && loaded === live);

  /** A cached image can finish before the listeners exist: check once on mount. */
  function settle(img: HTMLImageElement) {
    const s = img.getAttribute('src');
    if (img.complete) {
      if (img.naturalWidth > 0) loaded = s;
      else if (s) failed = s;
    }
  }
</script>

<div
  class="poster {className}"
  class:rounded
  class:shown
  class:bare
  style:aspect-ratio={ratio ?? undefined}
  style:height={ratio ? undefined : '100%'}
  style:--ph={posterAccent[kind]}
>
  {#if !bare}
    <div class="ph" aria-hidden="true">
      {#if text}
        <span class="ini">{text}</span>
      {:else}
        <span class="ico"><Icon name={posterIcon[kind]} size={22} stroke={1.6} /></span>
      {/if}
    </div>
  {/if}
  {#if live}
    {#key live}
      <img
        src={live}
        alt=""
        loading="lazy"
        decoding="async"
        draggable="false"
        style:object-fit={fit}
        class:in={loaded === live}
        onload={() => (loaded = live)}
        onerror={() => (failed = live)}
        use:settle
      />
    {/key}
  {/if}
</div>

<style>
  .poster {
    position: relative;
    width: 100%;
    overflow: hidden;
    isolation: isolate;
    container-type: inline-size;
    background: color-mix(in srgb, var(--ph) 22%, var(--color-fill, #222));
  }
  .bare {
    background: none;
  }
  .rounded {
    border-radius: var(--art-radius, var(--radius-md));
  }
  .ph {
    position: absolute;
    inset: 0;
    display: grid;
    place-items: center;
    color: rgb(255 255 255 / 0.92);
    background:
      radial-gradient(120% 80% at 20% 0%, color-mix(in srgb, var(--ph) 70%, white 12%) 0%, transparent 60%),
      radial-gradient(90% 70% at 100% 100%, color-mix(in srgb, var(--ph) 55%, black 45%) 0%, transparent 70%),
      linear-gradient(
        160deg,
        color-mix(in srgb, var(--ph) 82%, #1b1b2a),
        color-mix(in srgb, var(--ph) 38%, #0c0c14)
      );
    transition: opacity 0.4s var(--ease-out, ease);
  }
  .shown .ph {
    opacity: 0;
  }
  .ini {
    font-weight: 800;
    font-size: clamp(11px, 24cqw, 56px);
    letter-spacing: -0.02em;
    line-height: 1;
    text-shadow: 0 1px 12px rgb(0 0 0 / 0.25);
    user-select: none;
  }
  .ico {
    display: grid;
    place-items: center;
    width: clamp(18px, 26cqw, 44px);
    height: clamp(18px, 26cqw, 44px);
    opacity: 0.85;
  }
  .ico :global(svg) {
    width: 100%;
    height: 100%;
  }
  img {
    position: absolute;
    inset: 0;
    width: 100%;
    height: 100%;
    display: block;
    opacity: 0;
    transition: opacity 0.35s var(--ease-out, ease);
  }
  img.in {
    opacity: 1;
  }
</style>
