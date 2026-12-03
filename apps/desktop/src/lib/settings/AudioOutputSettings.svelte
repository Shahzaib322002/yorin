<script lang="ts">
  import Group from '$lib/ds/components/Group.svelte';
  import Icon from '$lib/ds/components/Icon.svelte';
  import ListRow from '$lib/ds/components/ListRow.svelte';
  import { audioOutputs as out, type OutputRow } from '$lib/player/output.svelte';

  /**
   * Settings › Anime, Movies & TV › Audio output: where movies, shows and anime play their sound. The player's
   * output menu and Audio & Subtitles show the same choice. The list follows the system: re-read on open, when the
   * window comes back to the front, and every few seconds while this page is visible (a TV switched on).
   */
  $effect(() => {
    void out.refresh();
    const again = () => void out.refresh();
    const tick = setInterval(() => document.visibilityState === 'visible' && again(), 5000);
    window.addEventListener('focus', again);
    return () => {
      clearInterval(tick);
      window.removeEventListener('focus', again);
    };
  });

  const looks: Record<OutputRow['kind'], { icon: string; color: string }> = {
    default: { icon: 'volume', color: 'gray' },
    tv: { icon: 'tv', color: 'purple' },
    headphones: { icon: 'headphones', color: 'blue' },
    speaker: { icon: 'speaker', color: 'orange' },
  };
  const footer = $derived(
    out.supported
      ? 'Movies, shows and anime play their sound here. Pick a TV or second monitor to keep the sound with the picture; the speaker button in the player switches it while you watch.'
      : 'This build plays through the web player, which always uses the system sound output.',
  );
</script>

{#snippet row(r: OutputRow)}
  <ListRow
    title={r.title}
    subtitle={r.detail ?? undefined}
    icon={looks[r.kind].icon}
    color={r.missing ? 'gray' : looks[r.kind].color}
    onclick={out.supported && !r.missing ? () => out.pick(r.key) : undefined}
  >
    {#snippet trailing()}
      {#if r.selected}<span class="tick"><Icon name="check" size={18} stroke={2.6} /></span>{/if}
    {/snippet}
  </ListRow>
{/snippet}

<Group header="Audio output" {footer}>
  {#each out.rows as r (r.key)}
    <!-- The unplugged output is always last, so its wrapper keeps the other rows' hairlines. -->
    {#if r.missing}<div class="missing">{@render row(r)}</div>{:else}{@render row(r)}{/if}
  {/each}
</Group>

<style>
  .missing {
    opacity: 0.6;
  }
  .tick {
    display: grid;
    place-items: center;
    color: var(--color-accent-text);
  }
</style>
