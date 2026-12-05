<script lang="ts">
  import Group from '$lib/ds/components/Group.svelte';
  import ListRow from '$lib/ds/components/ListRow.svelte';
  import Segmented from '$lib/ds/components/Segmented.svelte';
  import Toggle from '$lib/ds/components/Toggle.svelte';
  import { downloads } from '$lib/downloads/store.svelte';
  import { commands, type VpnStatus } from '$lib/ipc/bindings';
  import { isTauri } from '$lib/platform';
  import TorrentExplainSheet from './TorrentExplainSheet.svelte';

  /**
   * Settings › Anime, Movies & TV › Torrent streaming. On by default, but no torrent starts before the plain
   * explanation was accepted once (here, or from the stream list on the first torrent picked). "Only when a VPN is
   * connected" starts off, upload is off, nothing is seeded after playback, and the data is deleted when it ends.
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
  <ListRow
    title="Torrent streaming"
    subtitle="Peer-to-peer, plays your add-ons' torrent streams"
    icon="share"
    color="orange"
  >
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

<TorrentExplainSheet bind:open={explain} onaccept={accept} />

<style>
  .note {
    margin: -8px 4px 0;
    max-width: 62ch;
  }
</style>
