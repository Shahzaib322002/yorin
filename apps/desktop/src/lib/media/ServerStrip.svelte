<script lang="ts">
  import Icon from '$lib/ds/components/Icon.svelte';
  import IconSquare from '$lib/ds/components/IconSquare.svelte';
  import Shelf from '$lib/components/Shelf.svelte';
  import { serverLook, serverStatus, type LibraryServer, type ServerType } from './library-sources';
  import { serverHealth } from './server-health.svelte';
  import { serverHref } from './servers';
  import { shareHref } from './shares';

  /**
   * "Your servers" above the Library grid (only when there are any): one compact card per server and shared
   * folder (type icon, name, status) that opens its page, and "+ Add server" last. A signed-out one opens the
   * sign-in sheet instead, filled in.
   */
  let {
    list,
    onadd,
    onsignin,
  }: {
    list: LibraryServer[];
    onadd: () => void;
    onsignin: (s: LibraryServer) => void;
  } = $props();

  // Counts and reachability: one cheap request per media server, at most every few minutes.
  $effect(() => {
    for (const s of list) void serverHealth.refresh(s);
  });

  const hrefOf = (s: LibraryServer) => (s.share ? shareHref(s) : serverHref(s));
</script>

{#snippet inner(
  s: LibraryServer,
  look: (typeof serverLook)[ServerType],
  status: ReturnType<typeof serverStatus>,
)}
  <IconSquare icon={look.icon} color={look.color} size={36} />
  <span class="text">
    <span class="name">{s.name}</span>
    <span class="status {status.tone}">{status.text}</span>
  </span>
{/snippet}

<Shelf title="Your servers" gap={12}>
  {#each list as s (s.sourceId)}
    {@const look = serverLook[s.type]}
    {@const status = serverStatus(s, serverHealth.get(s.sourceId))}
    {#if s.signedIn}
      <a class="srv" href={hrefOf(s)} data-grid-item title="{s.name} · {look.name}">
        {@render inner(s, look, status)}
      </a>
    {:else}
      <button
        type="button"
        class="srv"
        data-grid-item
        title="Sign in to {s.name}"
        onclick={() => onsignin(s)}
      >
        {@render inner(s, look, status)}
      </button>
    {/if}
  {/each}
  <button type="button" class="srv add" data-grid-item onclick={onadd}>
    <span class="plus"><Icon name="plus" size={18} stroke={2.2} /></span>
    <span class="text"><span class="name">Add server</span></span>
  </button>
</Shelf>

<style>
  .srv {
    display: flex;
    flex: none;
    align-items: center;
    gap: 12px;
    width: 250px;
    height: 64px;
    padding: 0 14px;
    border: none;
    border-radius: var(--radius-lg);
    background: var(--color-card);
    box-shadow: 0 0 0 0.5px var(--color-hairline);
    color: var(--color-text);
    font: inherit;
    text-align: left;
    text-decoration: none;
    cursor: pointer;
    transition:
      background var(--dur-fast),
      transform var(--dur-fast) var(--ease-out);
  }
  .srv:hover {
    background: var(--color-hover);
  }
  .srv:active {
    transform: scale(0.98);
  }
  .srv:focus-visible {
    outline: 2px solid var(--mode-accent);
    outline-offset: 2px;
  }
  .text {
    display: flex;
    flex-direction: column;
    gap: 2px;
    min-width: 0;
  }
  .name {
    font-size: 14px;
    font-weight: 600;
    white-space: nowrap;
    overflow: hidden;
    text-overflow: ellipsis;
  }
  .status {
    font-size: 12px;
    color: var(--color-text-2);
    white-space: nowrap;
    overflow: hidden;
    text-overflow: ellipsis;
  }
  .status.warn {
    color: var(--sys-orange, #ff9500);
  }
  .status.error {
    color: var(--sys-red, #ff3b30);
  }
  .add {
    width: 170px;
    background: transparent;
    box-shadow: inset 0 0 0 1px var(--color-separator);
  }
  .plus {
    display: grid;
    place-items: center;
    width: 36px;
    height: 36px;
    border-radius: 10px;
    background: var(--color-fill);
    color: var(--color-text-2);
  }
</style>
