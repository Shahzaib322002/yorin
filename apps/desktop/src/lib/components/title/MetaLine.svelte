<script lang="ts">
  import Icon from '$lib/ds/components/Icon.svelte';
  let { parts, score }: { parts: (string | undefined)[]; score?: number } = $props();
</script>

<p class="meta">
  {#if score}<span class="score"><Icon name="star" size={13} stroke={0} fill />{score.toFixed(1)}</span><span
      class="sep"
    >
      ·
    </span>{/if}
  {#each parts.filter(Boolean) as p, i (i)}
    {#if i > 0}<span class="sep">·</span>{/if}<span>{p}</span>
  {/each}
</p>

<style>
  .meta {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    gap: 7px;
    font-size: 14.5px;
    opacity: 0.9;
  }
  .score {
    display: inline-flex;
    align-items: center;
    gap: 4px;
    font-weight: 700;
    color: #ffd27a;
  }
  .sep {
    opacity: 0.5;
  }
</style>
