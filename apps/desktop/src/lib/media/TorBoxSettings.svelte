<script lang="ts">
  import { errorText } from '$lib/api';
  import Button from '$lib/ds/components/Button.svelte';
  import Group from '$lib/ds/components/Group.svelte';
  import ListRow from '$lib/ds/components/ListRow.svelte';
  import { ui } from '$lib/stores/ui.svelte';
  import { accountLine, torboxApi, type TorBoxAccount } from './torbox';

  /**
   * Settings › Anime, Movies & TV › Debrid › TorBox (`docs/TORBOX.md`): paste the API key, it is checked with TorBox
   * and kept in the keychain; the row then shows the plan. With a key, the add-ons' torrents TorBox has cached play
   * as "TB ⚡" web streams, before every P2P torrent.
   */
  let connected = $state(false);
  let account = $state<TorBoxAccount | null>(null);
  let accountError = $state<string | null>(null);
  let key = $state('');
  let busy = $state(false);
  let error = $state<string | null>(null);

  async function refresh() {
    connected = await torboxApi.connected().catch(() => false);
    account = null;
    accountError = null;
    if (!connected) return;
    try {
      account = await torboxApi.account();
    } catch (e) {
      accountError = errorText(e);
    }
  }

  $effect(() => {
    void refresh();
  });

  async function connect(e: SubmitEvent) {
    e.preventDefault();
    if (!key.trim() || busy) return;
    busy = true;
    error = null;
    try {
      account = await torboxApi.connect(key);
      connected = true;
      accountError = null;
      key = '';
      ui.toast({ title: 'TorBox connected', detail: accountLine(account), tone: 'success' });
    } catch (err) {
      error = errorText(err);
    } finally {
      busy = false;
    }
  }

  async function disconnect() {
    await torboxApi.disconnect();
    connected = false;
    account = null;
    accountError = null;
  }
</script>

<div id="torbox"></div>
<Group
  header="Debrid"
  footer="TorBox streams the torrents your add-ons return from its own servers when it has them cached: fast, and no peer to peer. Your API key stays in the system keychain and is only sent to TorBox."
>
  {#if connected}
    <ListRow
      title="TorBox"
      subtitle={accountError ?? accountLine(account)}
      icon="cloud"
      color={accountError ? 'orange' : 'green'}
    >
      {#snippet trailing()}<Button variant="ghost" size="sm" onclick={disconnect}>Remove</Button>{/snippet}
    </ListRow>
  {:else}
    <ListRow
      title="TorBox"
      subtitle="Paste your API key from torbox.app › Settings"
      icon="cloud"
      color="gray"
    />
    <form class="key" onsubmit={connect}>
      <input
        type="password"
        bind:value={key}
        placeholder="API key"
        aria-label="TorBox API key"
        autocomplete="off"
        spellcheck="false"
      />
      <Button type="submit" variant="primary" size="sm" loading={busy} disabled={!key.trim() || busy}>
        Connect
      </Button>
    </form>
    {#if error}<p class="error t-footnote" role="alert">{error}</p>{/if}
  {/if}
</Group>

<style>
  .key {
    display: flex;
    gap: 8px;
    align-items: center;
    padding: 8px 12px 12px;
  }
  .key input {
    flex: 1;
    min-width: 0;
    height: 32px;
    padding: 0 10px;
    border-radius: var(--radius-sm);
    border: none;
    background: var(--color-fill);
    color: inherit;
    font: inherit;
  }
  .error {
    margin: 0;
    padding: 0 12px 12px;
    color: var(--color-danger, #d33);
  }
</style>
