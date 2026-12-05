<script lang="ts">
  import { errorText } from '$lib/api';
  import Button from '$lib/ds/components/Button.svelte';
  import Segmented from '$lib/ds/components/Segmented.svelte';
  import Sheet from '$lib/ds/components/Sheet.svelte';
  import { ui } from '$lib/stores/ui.svelte';
  import { serversApi, type MediaServer } from './servers';
  import { sharesApi, type MediaShare } from './shares';
  import { openLink, SUWAYOMI_GUIDE, SUWAYOMI_WHY, suwayomiApi, type SuwayomiServer } from './suwayomi';

  /**
   * Add server (Sources › Servers, the manga Sources page and the Library's "Your servers" strip): Jellyfin / Emby
   * sign-in, a WebDAV shared folder, a Suwayomi server (Android extensions; `docs/SUWAYOMI.md`), and why SMB isn't
   * here on desktop. `prefill` signs in to a server again (its address and username); `kind` picks the first kind.
   */
  let {
    open = $bindable(false),
    prefill = null,
    kind = 'jellyfin',
    onadded,
  }: {
    open?: boolean;
    prefill?: MediaServer | MediaShare | SuwayomiServer | null;
    kind?: ServerKind;
    onadded?: (s: MediaServer | MediaShare | SuwayomiServer) => void;
  } = $props();

  type ServerKind = 'jellyfin' | 'webdav' | 'suwayomi' | 'smb';
  let serverKind = $state<ServerKind>('jellyfin');
  let name = $state('');
  let address = $state('');
  let username = $state('');
  let password = $state('');
  let signingIn = $state(false);
  let testing = $state(false);
  let tested = $state<string | null>(null);
  let serverError = $state<string | null>(null);

  // Each opening starts from the prefill (or empty).
  let wasOpen = false;
  $effect(() => {
    if (open && !wasOpen) {
      serverKind = !prefill
        ? kind
        : 'serverId' in prefill
          ? 'suwayomi'
          : prefill.kind === 'webdav'
            ? 'webdav'
            : 'jellyfin';
      name = prefill && 'serverId' in prefill ? prefill.name : '';
      address = prefill?.url ?? '';
      username = prefill?.userName ?? '';
      password = '';
      serverError = null;
      tested = null;
    }
    wasOpen = open;
  });

  // A changed field or kind makes the last test result stale.
  $effect(() => {
    void [serverKind, address, username, password];
    tested = null;
  });

  const canAdd = $derived(
    serverKind === 'jellyfin'
      ? !!address.trim() && !!username.trim()
      : (serverKind === 'webdav' || serverKind === 'suwayomi') && !!address.trim(),
  );

  async function test() {
    if (!canAdd) return;
    testing = true;
    serverError = null;
    try {
      const about = await suwayomiApi.test(address, username, password);
      tested = `Connected to ${about.name} ${about.version}`.trim();
    } catch (e) {
      tested = null;
      serverError = errorText(e);
    } finally {
      testing = false;
    }
  }

  async function signIn() {
    if (!canAdd) return;
    signingIn = true;
    serverError = null;
    try {
      const s =
        serverKind === 'suwayomi'
          ? await suwayomiApi.add(name, address, username, password)
          : serverKind === 'webdav'
            ? await sharesApi.add(address, username, password)
            : await serversApi.add(address, username, password);
      password = '';
      open = false;
      onadded?.(s);
      ui.toast({
        title: `${s.name} added`,
        detail:
          'serverId' in s
            ? `Suwayomi · ${s.sources.length} ${s.sources.length === 1 ? 'source' : 'sources'}`
            : [s.kindName, s.userName].filter(Boolean).join(' · '),
        tone: 'success',
      });
    } catch (e) {
      serverError = errorText(e);
    } finally {
      signingIn = false;
    }
  }
</script>

<Sheet bind:open label="Add server" width={460}>
  <form
    class="sheet"
    onsubmit={(e) => {
      e.preventDefault();
      void signIn();
    }}
  >
    <h2 class="t-title3">Add server</h2>
    <Segmented
      label="Kind"
      bind:value={serverKind}
      options={[
        { value: 'jellyfin', label: 'Jellyfin / Emby' },
        { value: 'webdav', label: 'WebDAV' },
        { value: 'suwayomi', label: 'Suwayomi' },
        { value: 'smb', label: 'SMB' },
      ]}
    />
    {#if serverKind === 'suwayomi'}
      <p class="t-2">
        {SUWAYOMI_WHY}
        <button type="button" class="guide" onclick={() => void openLink(SUWAYOMI_GUIDE)}>
          How to set it up
        </button>
      </p>
      <label class="field">
        <span>Name (optional)</span>
        <input bind:value={name} placeholder="Home server" spellcheck="false" />
      </label>
      <label class="field">
        <span>Server address</span>
        <input
          bind:value={address}
          placeholder="http://192.168.1.20:4567"
          autocomplete="url"
          spellcheck="false"
          data-autofocus
        />
      </label>
      <label class="field">
        <span>Username (optional)</span>
        <input bind:value={username} autocomplete="username" spellcheck="false" />
      </label>
      <label class="field">
        <span>Password (optional)</span>
        <input type="password" bind:value={password} autocomplete="current-password" />
      </label>
      {#if serverError}<p class="err">{serverError}</p>{/if}
      {#if tested}<p class="ok">{tested}</p>{/if}
      <div class="buttons">
        <Button full loading={testing} disabled={!canAdd} onclick={() => void test()}>Test connection</Button>
        <Button type="submit" variant="mode" full loading={signingIn} disabled={!canAdd}>Add server</Button>
      </div>
      <p class="foot">
        Use the server's basic authentication, or keep it private (on your home network or Tailscale) without
        one. The password stays in the system keychain.
      </p>
    {:else if serverKind === 'smb'}
      <p class="t-2">
        Yorin for desktop doesn't open SMB (Windows file sharing) shares itself. Turn on WebDAV on your NAS or
        PC (Synology, QNAP, TrueNAS, Nextcloud and Windows IIS all offer it) and add it here as WebDAV, or
        open the share in your system's file manager and play the files from there. Yorin for iPhone and
        Android can add SMB shares directly.
      </p>
    {:else}
      <p class="t-2">
        {serverKind === 'webdav'
          ? "Your shared folder's WebDAV address, and your account on it if it has one."
          : "Your Jellyfin or Emby server's address and your account on it."}
      </p>
      <label class="field">
        <span>{serverKind === 'webdav' ? 'Folder address' : 'Server address'}</span>
        <input
          bind:value={address}
          placeholder={serverKind === 'webdav' ? 'https://nas.local:5006/video' : 'http://192.168.1.20:8096'}
          autocomplete="url"
          spellcheck="false"
          data-autofocus
        />
      </label>
      <label class="field">
        <span>{serverKind === 'webdav' ? 'Username (optional)' : 'Username'}</span>
        <input bind:value={username} autocomplete="username" spellcheck="false" />
      </label>
      <label class="field">
        <span>Password</span>
        <input type="password" bind:value={password} autocomplete="current-password" />
      </label>
      {#if serverError}<p class="err">{serverError}</p>{/if}
      <Button type="submit" variant="mode" full loading={signingIn} disabled={!canAdd}>
        {serverKind === 'webdav' ? 'Add shared folder' : 'Sign in'}
      </Button>
      <p class="foot">
        {serverKind === 'webdav'
          ? 'The password stays in the system keychain: the share needs it for every request.'
          : "The password is used once to sign in and isn't stored."}
      </p>
    {/if}
  </form>
</Sheet>

<style>
  .sheet {
    display: flex;
    flex-direction: column;
    gap: 12px;
  }
  .field {
    display: flex;
    flex-direction: column;
    gap: 5px;
    font-size: 12.5px;
    font-weight: 600;
    color: var(--color-text-2);
  }
  .field input {
    height: 36px;
    padding: 0 12px;
    border: none;
    border-radius: var(--radius-sm);
    background: var(--color-fill);
    color: var(--color-text);
    font-size: 14px;
    font-weight: 400;
  }
  .err {
    color: #ff3b30;
    font-size: 13px;
  }
  .ok {
    color: var(--color-success);
    font-size: 13px;
    font-weight: 600;
  }
  .buttons {
    display: flex;
    gap: 8px;
  }
  .guide {
    padding: 0;
    border: none;
    background: none;
    color: var(--mode-accent);
    font: inherit;
    font-weight: 600;
    cursor: pointer;
  }
  .guide:hover {
    text-decoration: underline;
  }
  .foot {
    font-size: 12px;
    color: var(--color-text-2);
    padding: 0 6px;
  }
</style>
