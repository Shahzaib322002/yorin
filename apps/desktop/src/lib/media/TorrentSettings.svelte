<script lang="ts">
  import Button from '$lib/ds/components/Button.svelte';
  import Group from '$lib/ds/components/Group.svelte';
  import ListRow from '$lib/ds/components/ListRow.svelte';
  import Segmented from '$lib/ds/components/Segmented.svelte';
  import Sheet from '$lib/ds/components/Sheet.svelte';
  import Toggle from '$lib/ds/components/Toggle.svelte';
  import { downloads } from '$lib/downloads/store.svelte';
  import { commands, type VpnStatus } from '$lib/ipc/bindings';
  import { isTauri } from '$lib/platform';

  /**
   * Settings › Anime, Movies & TV › Torrent streaming. Off by default; turning it on first shows a plain explanation
   * (once) with "Turn on" / "Cancel". "Only when a VPN is connected" starts on, upload is off, nothing is seeded after
   * playback, and the data is deleted when playback ends.
   */
  const t = $derived(downloads.prefs.torrent);
  let explain = $state(false);
  let vpn = $state<VpnStatus | null>(null);

  $effect(() => {
    downloads.start();
  });

  $effect(() => {
    if (!t.enabled || !t.requireVpn || !isTauri) return;
    let gone = false;
    const check = () =>
      void commands.torrentVpnStatus().then((v) => {
        if (!gone) vpn = v;
      });
    check();
    const timer = setInterval(check, 5000);
    return () => {
      gone = true;
      clearInterval(timer);
    };
  });

  function toggle(on: boolean) {
    if (!on) return void downloads.setPrefs((p) => (p.torrent.enabled = false));
    if (!t.acknowledged) explain = true;
    else void downloads.setPrefs((p) => (p.torrent.enabled = true));
  }

  function accept() {
    explain = false;
    void downloads.setPrefs((p) => {
      p.torrent.acknowledged = true;
      p.torrent.enabled = true;
      p.torrent.requireVpn = true;
    });
  }

  const vpnLine = $derived(
    !t.requireVpn
      ? 'Torrents start without a VPN'
      : vpn == null
        ? 'Checking…'
        : vpn.active
          ? `VPN detected${vpn.interface ? ` (${vpn.interface})` : ''}`
          : 'No VPN detected: torrent streams show “Needs a VPN”',
  );
</script>

<div id="torrents"></div>
<Group
  header="Torrent streaming"
  footer="Plays the torrent streams your Stremio add-ons already return (no torrent search, never automatic downloads). Debrid and other web streams always come first."
>
  <ListRow title="Torrent streaming" subtitle="Peer-to-peer, off by default" icon="share" color="orange">
    {#snippet trailing()}<Toggle label="Torrent streaming" checked={t.enabled} onchange={toggle} />{/snippet}
  </ListRow>
  {#if t.enabled}
    <ListRow title="Only when a VPN is connected" subtitle={vpnLine} icon="shield" color="green">
      {#snippet trailing()}<Toggle
          label="Only when a VPN is connected"
          checked={t.requireVpn}
          onchange={(v) => downloads.setPrefs((p) => (p.torrent.requireVpn = v))}
        />{/snippet}
    </ListRow>
    <ListRow title="Upload" subtitle="Sharing back while you watch; never after" icon="upload" color="blue">
      {#snippet trailing()}
        <Segmented
          label="Upload limit"
          size="sm"
          value={String(t.uploadKbps)}
          onchange={(v) => downloads.setPrefs((p) => (p.torrent.uploadKbps = Number(v)))}
          options={[
            { value: '0', label: 'Off' },
            { value: '1', label: '1 KB/s' },
            { value: '5', label: '5' },
            { value: '10', label: '10' },
            { value: '20', label: '20' },
          ]}
        />
      {/snippet}
    </ListRow>
    <ListRow title="Cache size" subtitle="Older torrents' data goes first" icon="storage" color="purple">
      {#snippet trailing()}
        <Segmented
          label="Cache size"
          size="sm"
          value={String(t.cacheGb)}
          onchange={(v) => downloads.setPrefs((p) => (p.torrent.cacheGb = Number(v)))}
          options={[
            { value: '1', label: '1 GB' },
            { value: '2', label: '2 GB' },
            { value: '5', label: '5 GB' },
            { value: '10', label: '10 GB' },
          ]}
        />
      {/snippet}
    </ListRow>
    <ListRow
      title="Keep data until Yorin quits"
      subtitle="Off: deleted as soon as the player closes"
      icon="trash"
      color="gray"
    >
      {#snippet trailing()}<Toggle
          label="Keep data until Yorin quits"
          checked={t.keepUntilQuit}
          onchange={(v) => downloads.setPrefs((p) => (p.torrent.keepUntilQuit = v))}
        />{/snippet}
    </ListRow>
  {/if}
</Group>
{#if t.enabled}
  <p class="note t-footnote t-3">
    The VPN check is best effort: it looks for a VPN carrying your internet traffic (WireGuard, OpenVPN, IKEv2
    and the usual VPN apps). If the VPN drops while a torrent plays, the torrent pauses. Upload stops and the
    torrent is removed as soon as the player closes.
  </p>
{/if}

<Sheet bind:open={explain} label="Torrent streaming" width={460}>
  <div class="explain">
    <h2 class="t-title3">Before you turn on torrent streaming</h2>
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
        A debrid service or a VPN avoids that. Yorin starts torrents only while a VPN is connected unless you
        change it.
      </li>
    </ul>
    <div class="actions">
      <Button variant="secondary" onclick={() => (explain = false)}>Cancel</Button>
      <Button variant="primary" onclick={accept}>Turn on</Button>
    </div>
  </div>
</Sheet>

<style>
  .note {
    margin: -8px 4px 0;
    max-width: 62ch;
  }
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
