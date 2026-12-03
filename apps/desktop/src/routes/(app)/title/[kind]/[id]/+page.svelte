<script lang="ts">
  import { page } from '$app/state';
  import Button from '$lib/ds/components/Button.svelte';
  import EmptyState from '$lib/ds/components/EmptyState.svelte';
  import Page from '$lib/components/Page.svelte';
  import MediaTitle from '$lib/media/MediaTitle.svelte';
  import { isTauri } from '$lib/platform';

  /**
   * Numeric ids of anime / tv / movie are library rows from the media core (`MediaTitle`). Anything else is
   * "Not found" in the desktop app; only the browser build (Vite dev, screenshots) still serves the M0 mock
   * catalogue's string ids, loaded lazily so the catalogue stays out of the app.
   */
  const kind = $derived(page.params.kind ?? '');
  const mediaId = $derived(
    ['anime', 'tv', 'movie'].includes(kind) && /^\d+$/.test(page.params.id ?? '')
      ? Number(page.params.id)
      : null,
  );
  const mock = isTauri ? null : import('$lib/mock/title/MockTitle.svelte');
</script>

{#snippet notFound()}
  <Page title="Not found">
    <EmptyState
      icon="search"
      title="This title isn't here"
      message="It may have been removed from your library."
    >
      {#snippet actions()}<Button variant="primary" onclick={() => history.back()}>Go back</Button>{/snippet}
    </EmptyState>
  </Page>
{/snippet}

{#if mediaId != null}
  {#key mediaId}<MediaTitle id={mediaId} />{/key}
{:else if mock}
  {#await mock then { default: MockTitle }}
    <MockTitle id={page.params.id ?? ''} missing={notFound} />
  {/await}
{:else}
  {@render notFound()}
{/if}
