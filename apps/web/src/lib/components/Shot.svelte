<script lang="ts" module>
  import manifest from '$lib/shots.json';

  export type ShotName = keyof typeof manifest;
</script>

<script lang="ts">
  /**
   * An app screenshot from static/shots (built by `pnpm shots`): AVIF and WebP with a JPEG fallback, explicit
   * width and height so nothing shifts, lazy unless `eager`. `sizes` is the rendered width in CSS pixels.
   */
  let {
    name,
    sizes,
    eager = false,
    alt,
  }: { name: ShotName; sizes: string; eager?: boolean; alt?: string } = $props();

  const s = $derived(manifest[name]);
  const set = (ext: string) => s.widths.map((w) => `/shots/${name}-${w}.${ext} ${w}w`).join(', ');
</script>

<picture>
  <source type="image/avif" srcset={set('avif')} {sizes} />
  <source type="image/webp" srcset={set('webp')} {sizes} />
  <img
    src="/shots/{name}-{s.widths[0]}.jpg"
    srcset={set('jpg')}
    {sizes}
    width={s.width}
    height={s.height}
    alt={alt ?? s.alt}
    loading={eager ? 'eager' : 'lazy'}
    fetchpriority={eager ? 'high' : 'auto'}
    decoding="async"
  />
</picture>

<style>
  picture {
    display: contents;
  }
  img {
    display: block;
    width: 100%;
    height: auto;
  }
</style>
