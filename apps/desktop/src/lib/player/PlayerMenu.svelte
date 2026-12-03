<script lang="ts" module>
  import type Speaker from '@lucide/svelte/icons/speaker';

  export type MenuItem = {
    key: string;
    label: string;
    /** A second line (the adapter of an output). */
    detail?: string | null;
    /** A short tag on the right ("1×"). */
    tag?: string | null;
    icon?: typeof Speaker;
    selected: boolean;
    /** Shown but not pickable (an unplugged output that's still the choice). */
    inert?: boolean;
  };
</script>

<script lang="ts">
  import Check from '@lucide/svelte/icons/check';
  import { fly } from 'svelte/transition';
  import { keys } from '$lib/keys/scopes.svelte';

  /**
   * A small glass menu that opens above a button of the player's control bar (playback speed, sound output), in the
   * look of Audio & Subtitles. A pick closes it; so do Esc and a click anywhere else.
   */
  let {
    open = $bindable(false),
    title,
    items,
    onpick,
    note,
    wide = false,
  }: {
    open?: boolean;
    title: string;
    items: MenuItem[];
    onpick: (key: string) => void;
    /** A line under the list. */
    note?: string | null;
    /** Long labels (output names): the menu grows to fit them and wraps rather than cutting them off. */
    wide?: boolean;
  } = $props();

  $effect(() => {
    if (!open) return;
    return keys.push('player-menu', [{ combo: 'Escape', run: () => (open = false), inInputs: true }], {
      modal: true,
    });
  });

  function pick(item: MenuItem) {
    if (item.inert) return;
    onpick(item.key);
    open = false;
  }
</script>

{#if open}
  <button class="away" aria-label="Close menu" tabindex="-1" onclick={() => (open = false)}></button>
  <div class="menu" class:wide role="menu" aria-label={title} transition:fly={{ y: 8, duration: 160 }}>
    <h3>{title}</h3>
    {#each items as item (item.key)}
      <button
        class="row"
        class:on={item.selected}
        class:inert={item.inert}
        role="menuitemradio"
        aria-checked={item.selected}
        aria-disabled={item.inert}
        onclick={() => pick(item)}
      >
        {#if item.icon}<span class="glyph"><item.icon size={17} strokeWidth={2.2} /></span>{/if}
        <span class="text">
          <span class="label">{item.label}</span>
          {#if item.detail}<span class="detail">{item.detail}</span>{/if}
        </span>
        {#if item.tag}<span class="tag">{item.tag}</span>{/if}
        <span class="check">
          {#if item.selected}<Check size={16} strokeWidth={2.6} />{/if}
        </span>
      </button>
    {/each}
    {#if note}<p class="note">{note}</p>{/if}
  </div>
{/if}

<style>
  .away {
    position: fixed;
    inset: 0;
    border: 0;
    background: transparent;
    cursor: default;
  }
  .menu {
    position: absolute;
    bottom: calc(100% + 10px);
    left: -4px;
    min-width: 210px;
    max-width: 340px;
    padding: 8px 6px;
    border-radius: 18px;
    /* The Audio & Subtitles glass: the video is a native layer the page can't blur. */
    background: rgb(16 16 20 / 0.9);
    border: 1px solid rgb(255 255 255 / 0.12);
    box-shadow: 0 18px 50px rgb(0 0 0 / 0.5);
    color: #fff;
  }
  .menu.wide {
    width: max-content;
    min-width: 320px;
    max-width: min(480px, calc(100vw - 56px));
  }
  .menu.wide .label,
  .menu.wide .detail {
    overflow: visible;
    white-space: normal;
    overflow-wrap: anywhere;
  }
  h3 {
    margin: 4px 10px 8px;
    font: 600 12px/1 var(--font-sans);
    letter-spacing: 0.04em;
    text-transform: uppercase;
    color: rgb(255 255 255 / 0.55);
    white-space: nowrap;
  }
  .row {
    display: flex;
    align-items: center;
    gap: 10px;
    width: 100%;
    min-height: 40px;
    padding: 6px 10px;
    border: 0;
    border-radius: 12px;
    background: transparent;
    color: #fff;
    font: 500 14px/1.2 var(--font-sans);
    text-align: left;
    cursor: pointer;
    transition: background var(--dur-fast) var(--ease-out);
  }
  .row:hover,
  .row:focus-visible {
    background: rgb(255 255 255 / 0.08);
    outline: none;
  }
  .row.on {
    background: rgb(255 255 255 / 0.12);
    font-weight: 650;
  }
  .row.inert {
    cursor: default;
    opacity: 0.55;
  }
  .glyph {
    display: grid;
    place-items: center;
    flex: none;
    width: 28px;
    height: 28px;
    border-radius: 8px;
    background: rgb(255 255 255 / 0.1);
  }
  .text {
    display: grid;
    flex: 1;
    min-width: 0;
    gap: 2px;
  }
  .label,
  .detail {
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
  }
  .detail {
    font: 500 12px/1.2 var(--font-sans);
    color: rgb(255 255 255 / 0.55);
  }
  .tag {
    padding: 3px 7px;
    border-radius: 6px;
    background: rgb(255 255 255 / 0.1);
    font: 600 11px/1 var(--font-sans);
    font-variant-numeric: tabular-nums;
    color: rgb(255 255 255 / 0.7);
  }
  .check {
    display: grid;
    place-items: center;
    width: 18px;
  }
  .note {
    margin: 8px 10px 2px;
    font: 500 12px/1.35 var(--font-sans);
    color: rgb(255 255 255 / 0.55);
  }
</style>
