<script lang="ts">
  import { goto } from '$app/navigation';
  import Icon from '$lib/ds/components/Icon.svelte';
  import ProgressBar from '$lib/ds/components/ProgressBar.svelte';
  import { contextMenu, type MenuItem } from '$lib/ds/components/contextmenu.svelte';
  import { tooltip } from '$lib/ds/components/tooltip.svelte';
  import Cover from '$lib/manga/Cover.svelte';
  import { accentStyle, formatLeft, kindStyle, mediaHref, pressHref, watchHref } from './format';
  import type { ContinueItem } from './types';
  import { libraryTitle } from '$lib/tracking/titles';
  import { removeFromContinue } from './continue';

  /**
   * A Continue watching card: 16:9 still, kind label, progress along the foot, "E5 · 12 min left". An × on hover
   * (and "Remove from Continue watching" in the menu) hides the title there, with Undo.
   */
  let { item, width = 300, menu }: { item: ContinueItem; width?: number; menu?: () => MenuItem[] } = $props();
  const remove: MenuItem = {
    label: 'Remove from Continue watching',
    icon: 'close',
    run: () => void removeFromContinue(item),
  };
  const fraction = $derived(item.durationMs > 0 ? item.positionMs / item.durationMs : 0);
</script>

<div class="cw" style:width="{width}px">
  <a
    class="cc"
    href={pressHref(item.episodeId, item.mediaId)}
    style={accentStyle(item.kind)}
    data-grid-item
    use:contextMenu={() => [
      ...(menu?.() ?? [
        { label: 'Open title page', icon: 'info', run: () => void goto(mediaHref(item.kind, item.mediaId)) },
        {
          label: 'Where to watch…',
          icon: 'layers',
          run: () => void goto(watchHref(item.episodeId, { press: 'ask', media: item.mediaId })),
        },
      ]),
      { separator: true },
      remove,
    ]}
  >
    <div class="still">
      <Cover
        src={item.stillUrl ?? item.thumbnailUrl}
        seed="{item.mediaId}-still"
        ratio="16 / 9"
        title={libraryTitle(item.title, item.kind)}
        kind={item.kind}
      />
      <span class="play" aria-hidden="true"><Icon name="play" size={18} fill /></span>
      <span class="kind">{kindStyle[item.kind].label}</span>
      <span class="bar"><ProgressBar value={fraction} height={3} track="rgb(255 255 255 / 0.28)" /></span>
    </div>
    <div class="meta">
      <!-- The name opens the title page; the rest of the card plays. -->
      <span
        class="name link"
        role="link"
        tabindex="-1"
        onclick={(e) => {
          e.preventDefault();
          e.stopPropagation();
          void goto(mediaHref(item.kind, item.mediaId));
        }}
        onkeydown={() => {}}
      >
        {libraryTitle(item.title, item.kind)}
      </span>
      <span class="sub">
        {item.episodeLabel ? `${item.episodeLabel.split(' · ')[0]} · ` : ''}{formatLeft(
          item.durationMs - item.positionMs,
        )}
      </span>
    </div>
  </a>
  <button
    type="button"
    class="x"
    aria-label="Remove {libraryTitle(item.title, item.kind)} from Continue watching"
    use:tooltip={{ text: 'Remove from Continue watching' }}
    onclick={() => void removeFromContinue(item)}
  >
    <Icon name="close" size={13} stroke={2.6} />
  </button>
</div>

<style>
  .cw {
    position: relative;
    flex: none;
  }
  .x {
    position: absolute;
    top: 8px;
    right: 8px;
    display: grid;
    place-items: center;
    width: 26px;
    height: 26px;
    border: none;
    border-radius: 50%;
    background: rgb(0 0 0 / 0.55);
    backdrop-filter: blur(12px);
    -webkit-backdrop-filter: blur(12px);
    color: #fff;
    opacity: 0;
    transform: scale(0.85);
    transition:
      opacity var(--dur-base),
      transform var(--dur-slow) var(--ease-spring),
      background var(--dur-fast);
  }
  .cw:hover .x,
  .cw:focus-within .x {
    opacity: 1;
    transform: translateY(-3px);
  }
  .x:hover {
    background: rgb(0 0 0 / 0.8);
  }
  .cc {
    display: flex;
    flex-direction: column;
    gap: 10px;
    flex: none;
    border-radius: var(--radius-lg);
    outline-offset: 4px;
  }
  .still {
    position: relative;
    border-radius: var(--radius-lg);
    overflow: hidden;
    --art-radius: var(--radius-lg);
    box-shadow:
      0 0 0 0.5px var(--color-hairline),
      var(--shadow-1);
    transition:
      transform var(--dur-slow) var(--ease-spring),
      box-shadow var(--dur-slow);
  }
  .cc:hover .still,
  .cc:focus-visible .still {
    transform: translateY(-3px);
    box-shadow: var(--shadow-poster);
  }
  .play {
    position: absolute;
    right: 12px;
    bottom: 18px;
    display: grid;
    place-items: center;
    width: 38px;
    height: 38px;
    border-radius: 50%;
    color: var(--mode-on);
    background: var(--mode-accent);
    opacity: 0;
    transform: scale(0.85);
    transition:
      opacity var(--dur-base),
      transform var(--dur-slow) var(--ease-spring);
  }
  .cc:hover .play,
  .cc:focus-visible .play {
    opacity: 1;
    transform: none;
  }
  .kind {
    position: absolute;
    top: 10px;
    left: 10px;
    height: 20px;
    padding: 0 8px;
    border-radius: 10px;
    background: rgb(0 0 0 / 0.5);
    color: #fff;
    font-size: 10.5px;
    font-weight: 700;
    letter-spacing: 0.06em;
    text-transform: uppercase;
    line-height: 20px;
  }
  .bar {
    position: absolute;
    left: 12px;
    right: 12px;
    bottom: 8px;
  }
  .meta {
    display: flex;
    flex-direction: column;
    padding: 0 2px;
  }
  .name {
    font-weight: 600;
    font-size: 14px;
    white-space: nowrap;
    overflow: hidden;
    text-overflow: ellipsis;
  }
  .sub {
    font-size: 12.5px;
    color: var(--color-text-2);
  }
  .name.link:hover {
    text-decoration: underline;
    cursor: pointer;
  }
</style>
