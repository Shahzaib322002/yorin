<script lang="ts">
  import { api } from '$lib/api';
  import Button from '$lib/ds/components/Button.svelte';
  import Icon from '$lib/ds/components/Icon.svelte';
  import { ui } from '$lib/stores/ui.svelte';

  /**
   * The calm inline banner for a Cloudflare-style check: "<host> wants you to confirm you're human · Open".
   * Opens the visible challenge window and calls `onresolved` (a retry) when it comes back solved.
   */
  let { host, url, onresolved }: { host: string; url: string; onresolved: () => void } = $props();
  let busy = $state(false);

  async function open() {
    busy = true;
    try {
      if (await api.openChallenge(url)) onresolved();
      else ui.toast({ title: 'Still waiting on the check', detail: `Try ${host} again when you're ready.` });
    } catch (e) {
      ui.toast({ title: 'The check window could not open', detail: String(e), tone: 'danger' });
    } finally {
      busy = false;
    }
  }
</script>

<div class="banner" role="status">
  <span class="ic"><Icon name="shield" size={18} stroke={2} /></span>
  <p><strong>{host}</strong> wants you to confirm you're human</p>
  <Button size="sm" variant="secondary" loading={busy} onclick={open}>Open</Button>
</div>

<style>
  .banner {
    display: flex;
    align-items: center;
    gap: 12px;
    padding: 10px 10px 10px 14px;
    border-radius: var(--radius-lg);
    background: color-mix(in srgb, var(--sys-orange) 12%, var(--color-card));
    box-shadow: 0 0 0 0.5px color-mix(in srgb, var(--sys-orange) 35%, transparent);
  }
  .ic {
    color: var(--sys-orange);
    display: grid;
  }
  p {
    flex: 1;
    font-size: 14px;
  }
</style>
