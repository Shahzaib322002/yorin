<script lang="ts">
  import Icon from '$lib/ds/components/Icon.svelte';
  import { globalSearch } from './store.svelte';

  /** Recent searches as chips: click to search again, × to forget one, "Clear all" for every one. */
  let { onpick }: { onpick: (q: string) => void } = $props();
</script>

{#if globalSearch.history.length}
  <section class="recent">
    <header>
      <h2 class="t-overline">Recent searches</h2>
      <button type="button" class="clear" onclick={() => globalSearch.clearHistory()}>Clear all</button>
    </header>
    <ul>
      {#each globalSearch.history as q (q)}
        <li class="chip">
          <button type="button" class="q" onclick={() => onpick(q)}>
            <Icon name="history" size={13} stroke={2} />
            <span>{q}</span>
          </button>
          <button
            type="button"
            class="x"
            aria-label="Remove “{q}” from recent searches"
            onclick={() => globalSearch.forget(q)}
          >
            <Icon name="close" size={12} stroke={2.4} />
          </button>
        </li>
      {/each}
    </ul>
  </section>
{/if}

<style>
  .recent {
    display: flex;
    flex-direction: column;
    gap: 10px;
  }
  header {
    display: flex;
    align-items: baseline;
    justify-content: space-between;
  }
  .clear {
    border: none;
    background: none;
    font-size: 12.5px;
    font-weight: 600;
    color: var(--color-accent-text);
    padding: 2px 4px;
  }
  .clear:hover {
    text-decoration: underline;
  }
  ul {
    display: flex;
    flex-wrap: wrap;
    gap: 8px;
    margin: 0;
    padding: 0;
    list-style: none;
  }
  .chip {
    display: inline-flex;
    align-items: center;
    height: 30px;
    border-radius: 999px;
    background: var(--color-fill);
    color: var(--color-text);
    font-size: 13px;
    overflow: hidden;
    transition: background var(--dur-fast, 120ms);
  }
  .chip:hover {
    background: var(--color-fill-2);
  }
  .q {
    display: inline-flex;
    align-items: center;
    gap: 6px;
    height: 100%;
    padding: 0 2px 0 12px;
    border: none;
    background: none;
    color: inherit;
    max-width: 260px;
  }
  .q span {
    white-space: nowrap;
    overflow: hidden;
    text-overflow: ellipsis;
  }
  .q :global(svg) {
    color: var(--color-text-3);
    flex: none;
  }
  .x {
    display: grid;
    place-items: center;
    width: 28px;
    height: 100%;
    padding-right: 4px;
    border: none;
    background: none;
    color: var(--color-text-3);
  }
  .x:hover {
    color: var(--color-text);
  }
</style>
