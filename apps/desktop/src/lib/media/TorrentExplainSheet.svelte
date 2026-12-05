<script lang="ts">
  import Button from '$lib/ds/components/Button.svelte';
  import Sheet from '$lib/ds/components/Sheet.svelte';

  /**
   * The one-time torrent explanation (your IP is visible to the swarm). Shown from Settings when torrents are turned
   * on and from the stream list the first time a torrent is picked; no torrent starts before it was accepted.
   */
  let {
    open = $bindable(false),
    acceptLabel = 'Turn on',
    onaccept,
  }: { open?: boolean; acceptLabel?: string; onaccept: () => void } = $props();
</script>

<Sheet bind:open label="Torrent streaming" width={460}>
  <div class="explain">
    <h2 class="t-title3">Before your first torrent stream</h2>
    <ul>
      <li>The video is downloaded from other people while you watch.</li>
      <li>
        BitTorrent shares pieces back, and <strong>
          your IP address is visible to everyone else in the swarm
        </strong>.
      </li>
      <li>
        Depending on where you live, this can get you notices from your internet provider or fines for
        copyrighted content.
      </li>
      <li>
        A debrid service or a VPN avoids that. To play torrents only while a VPN is connected, turn on “Only
        when a VPN is connected” in Settings.
      </li>
    </ul>
    <div class="actions">
      <Button variant="secondary" onclick={() => (open = false)}>Cancel</Button>
      <Button variant="primary" onclick={onaccept}>{acceptLabel}</Button>
    </div>
  </div>
</Sheet>

<style>
  .explain {
    display: flex;
    flex-direction: column;
    gap: 14px;
  }
  ul {
    margin: 0;
    padding-left: 20px;
    display: flex;
    flex-direction: column;
    gap: 8px;
    font-size: 14px;
    line-height: 1.45;
    color: var(--color-text);
  }
  .actions {
    display: flex;
    justify-content: flex-end;
    gap: 8px;
  }
</style>
