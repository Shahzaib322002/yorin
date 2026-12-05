<script lang="ts">
  import Icon from '$lib/ds/components/Icon.svelte';
  import { contextMenu, type MenuItem } from '$lib/ds/components/contextmenu.svelte';
  import Cover from './Cover.svelte';

  /**
   * A manga cover in a grid (library, browse, relations). Comfortable puts the title under the cover; compact
   * sets it on the cover. Selection shows a ring and a check; info sits in quiet badges.
   */
  let {
    id,
    title,
    thumbnailUrl,
    href,
    subtitle,
    unread = 0,
    source,
    serverBadge,
    downloaded = false,
    language,
    inLibrary = false,
    compact = false,
    selected = false,
    selecting = false,
    menu,
    onselect,
  }: {
    id: number | string;
    title: string;
    thumbnailUrl: string | null;
    href: string;
    subtitle?: string;
    unread?: number;
    source?: string;
    /** A title from one of your servers: the server type's icon in the top right corner, its name as the label. */
    serverBadge?: { icon: string; label: string };
    /** A download mark (bottom left): something of it is downloaded. */
    downloaded?: boolean;
    /** A short language tag beside it (EN, SUB, DUB). */
    language?: string;
    inLibrary?: boolean;
    compact?: boolean;
    selected?: boolean;
    /** In selection mode a plain click toggles instead of opening. */
    selecting?: boolean;
    menu?: () => MenuItem[];
    /** Called for modifier clicks (and every click while selecting); return true when handled. */
    onselect?: (e: MouseEvent) => boolean;
  } = $props();

  function click(e: MouseEvent) {
    if (!onselect) return;
    if (selecting || e.metaKey || e.ctrlKey || e.shiftKey) {
      if (onselect(e)) e.preventDefault();
    }
  }
</script>

<a
  class="card"
  class:compact
  class:selected
  {href}
  data-grid-item
  aria-current={selected ? 'true' : undefined}
  onclick={click}
  use:contextMenu={menu ?? []}
>
  <div class="cover">
    <Cover src={thumbnailUrl} seed={String(id)} {title} />
    <div class="badges">
      {#if unread > 0}<span class="b unread tabular">{unread}</span>{/if}
      {#if inLibrary}<span class="b lib" title="In your library">
          <Icon name="check" size={11} stroke={3} />
        </span>{/if}
    </div>
    {#if source}<span class="b src">{source}</span>{:else if serverBadge}<span
        class="b srv"
        role="img"
        title={serverBadge.label}
        aria-label={serverBadge.label}
      >
        <Icon name={serverBadge.icon} size={12} stroke={2.2} />
      </span>{/if}
    {#if downloaded || language}
      <div class="foot" class:raised={compact}>
        {#if downloaded}<span class="b dl" role="img" title="Downloaded" aria-label="Downloaded">
            <Icon name="download" size={11} stroke={2.6} />
          </span>{/if}
        {#if language}<span class="b lang">{language}</span>{/if}
      </div>
    {/if}
    {#if compact}
      <span class="overlay"><span class="name clamp-2">{title}</span></span>
    {/if}
    {#if selecting}
      <span class="tick" class:on={selected}><Icon name="check" size={13} stroke={3} /></span>
    {/if}
  </div>
  {#if !compact}
    <span class="name clamp-2">{title}</span>
    {#if subtitle}<span class="sub">{subtitle}</span>{/if}
  {/if}
</a>

<style>
  .card {
    display: flex;
    flex-direction: column;
    gap: 3px;
    min-width: 0;
    border-radius: var(--radius-md);
    outline-offset: 4px;
  }
  .cover {
    position: relative;
    border-radius: var(--radius-md);
    box-shadow:
      0 0 0 0.5px var(--color-hairline),
      var(--shadow-1);
    transition:
      transform var(--dur-slow) var(--ease-spring),
      box-shadow var(--dur-slow) var(--ease-out);
    margin-bottom: 6px;
  }
  .card:hover .cover,
  .card:focus-visible .cover {
    transform: translateY(-3px) scale(1.015);
    box-shadow:
      0 0 0 0.5px var(--color-hairline),
      var(--shadow-poster);
  }
  .card:active .cover {
    transform: scale(0.98);
  }
  .selected .cover,
  .selected:hover .cover {
    transform: scale(0.96);
    box-shadow:
      0 0 0 2.5px var(--mode-accent, var(--color-primary)),
      var(--shadow-1);
  }
  .badges {
    position: absolute;
    top: 7px;
    left: 7px;
    display: flex;
    gap: 4px;
  }
  .b {
    height: 20px;
    min-width: 20px;
    padding: 0 6px;
    border-radius: 10px;
    display: inline-grid;
    place-items: center;
    font-size: 11px;
    font-weight: 700;
    line-height: 1;
  }
  .foot {
    position: absolute;
    left: 7px;
    bottom: 7px;
    z-index: 1;
    display: flex;
    gap: 4px;
  }
  .foot.raised {
    bottom: auto;
    top: 31px;
  }
  .dl {
    padding: 0;
    background: rgb(0 0 0 / 0.55);
    color: #fff;
  }
  .lang {
    background: rgb(0 0 0 / 0.55);
    color: #fff;
    font-size: 10px;
    letter-spacing: 0.04em;
    text-transform: uppercase;
  }
  .unread {
    background: var(--mode-accent, var(--color-primary));
    color: var(--mode-on, #fff);
  }
  .lib {
    padding: 0;
    background: rgb(0 0 0 / 0.55);
    color: #fff;
  }
  .src {
    position: absolute;
    top: 7px;
    right: 7px;
    max-width: calc(100% - 50px);
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
    display: block;
    line-height: 20px;
    background: rgb(0 0 0 / 0.55);
    color: #fff;
    font-weight: 600;
  }
  .srv {
    position: absolute;
    top: 7px;
    right: 7px;
    width: 22px;
    height: 22px;
    padding: 0;
    border-radius: 7px;
    background: rgb(0 0 0 / 0.55);
    color: #fff;
    box-shadow: 0 0 0 0.5px rgb(255 255 255 / 0.18);
    backdrop-filter: blur(6px);
  }
  .overlay {
    position: absolute;
    inset: auto 0 0 0;
    padding: 28px 9px 8px;
    border-radius: 0 0 var(--radius-md) var(--radius-md);
    background: linear-gradient(180deg, transparent, rgb(0 0 0 / 0.78));
    color: #fff;
  }
  .overlay .name {
    font-size: 12.5px;
    text-shadow: 0 1px 6px rgb(0 0 0 / 0.4);
  }
  .tick {
    position: absolute;
    right: 7px;
    bottom: 7px;
    width: 22px;
    height: 22px;
    border-radius: 50%;
    display: grid;
    place-items: center;
    color: transparent;
    background: rgb(0 0 0 / 0.35);
    box-shadow: inset 0 0 0 1.5px rgb(255 255 255 / 0.85);
  }
  .tick.on {
    background: var(--mode-accent, var(--color-primary));
    color: var(--mode-on, #fff);
    box-shadow: none;
  }
  .name {
    font-size: 13.5px;
    font-weight: 600;
    line-height: 1.3;
  }
  .sub {
    font-size: 12px;
    color: var(--color-text-2);
    white-space: nowrap;
    overflow: hidden;
    text-overflow: ellipsis;
  }
</style>
