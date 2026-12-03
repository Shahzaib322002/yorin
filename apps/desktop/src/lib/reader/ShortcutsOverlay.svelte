<script lang="ts">
  import { fade } from 'svelte/transition';
  import { formatCombo } from '$lib/keys/combo';
  import { keys } from '$lib/keys/scopes.svelte';
  import { isMac } from '$lib/platform';

  /** The reader's shortcuts (?), grouped. Esc or any click closes it. */
  let { open = $bindable(false) }: { open?: boolean } = $props();

  const groups: { title: string; items: [string[], string][] }[] = [
    {
      title: 'Pages',
      items: [
        [['ArrowLeft', 'ArrowRight'], 'Previous / next page (follows the direction)'],
        [['PageUp', 'PageDown'], 'Previous / next page'],
        [['Space', 'Shift+Space'], 'Next / previous (long strip: scroll 90%)'],
        [['Home', 'End'], 'First / last page'],
        [['[', ']'], 'Previous / next chapter'],
        [['G'], 'Go to page'],
        [['B'], 'Bookmark this page'],
      ],
    },
    {
      title: 'View',
      items: [
        [['M'], 'Cycle mode (LTR, RTL, vertical, long strip)'],
        [['Mod+=', 'Mod+-'], 'Zoom in / out (long strip: width)'],
        [['Mod+0'], 'Reset zoom'],
        [['T'], 'Thumbnails'],
        [['A'], 'Auto-scroll'],
        [['F'], 'Full screen'],
        [['S'], 'Settings'],
        [['Escape'], 'Close a panel, then the reader'],
      ],
    },
  ];

  $effect(() => {
    if (!open) return;
    return keys.push(
      'reader-help',
      [
        { combo: 'Escape', run: () => (open = false) },
        { combo: '?', run: () => (open = false) },
      ],
      { modal: true },
    );
  });
</script>

{#if open}
  <div class="scrim" role="presentation" onclick={() => (open = false)} transition:fade={{ duration: 140 }}>
    <div class="card" role="dialog" aria-label="Keyboard shortcuts">
      {#each groups as g (g.title)}
        <section>
          <h3>{g.title}</h3>
          {#each g.items as [combos, label] (label)}
            <div class="row">
              <span class="keys">
                {#each combos as c (c)}<kbd>{formatCombo(c, isMac)}</kbd>{/each}
              </span>
              <span class="label">{label}</span>
            </div>
          {/each}
        </section>
      {/each}
    </div>
  </div>
{/if}

<style>
  .scrim {
    position: absolute;
    inset: 0;
    z-index: 12;
    display: grid;
    place-items: center;
    padding: 24px;
    border: 0;
    background: rgb(0 0 0 / 0.5);
    cursor: default;
  }
  .card {
    display: grid;
    grid-template-columns: repeat(auto-fit, minmax(340px, 1fr));
    gap: 8px 36px;
    width: min(860px, 100%);
    padding: 22px 26px;
    border-radius: 22px;
    background: rgb(16 16 20 / 0.96);
    border: 1px solid rgb(255 255 255 / 0.12);
    box-shadow: 0 24px 70px rgb(0 0 0 / 0.5);
    color: #fff;
    text-align: left;
  }
  h3 {
    margin: 4px 0 10px;
    font: 600 11.5px/1 var(--font-sans);
    letter-spacing: 0.05em;
    text-transform: uppercase;
    color: rgb(255 255 255 / 0.5);
  }
  .row {
    display: grid;
    grid-template-columns: 150px 1fr;
    align-items: center;
    gap: 12px;
    min-height: 30px;
  }
  .keys {
    display: flex;
    gap: 4px;
  }
  kbd {
    min-width: 22px;
    padding: 3px 6px;
    border-radius: 6px;
    background: rgb(255 255 255 / 0.1);
    box-shadow: inset 0 -1px 0 rgb(255 255 255 / 0.12);
    font: 600 11.5px/1.2 var(--font-sans);
    text-align: center;
    color: rgb(255 255 255 / 0.9);
  }
  .label {
    font: 500 13px/1.3 var(--font-sans);
    color: rgb(255 255 255 / 0.8);
  }
</style>
