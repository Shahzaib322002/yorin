<script lang="ts">
  import { errorText } from '$lib/api';
  import Button from '$lib/ds/components/Button.svelte';
  import Group from '$lib/ds/components/Group.svelte';
  import ListRow from '$lib/ds/components/ListRow.svelte';
  import Sheet from '$lib/ds/components/Sheet.svelte';
  import TextField from '$lib/ds/components/TextField.svelte';
  import Toggle from '$lib/ds/components/Toggle.svelte';
  import { commands } from '$lib/ipc/bindings';
  import ConfirmSheet from '$lib/manga/ConfirmSheet.svelte';
  import { isTauri } from '$lib/platform';
  import { ui } from '$lib/stores/ui.svelte';
  import Avatar from './Avatar.svelte';
  import { ago, platformIcon, platformLabel, prettyCode } from './format';
  import { accountApi } from './index';
  import QrLoginSheet from './QrLoginSheet.svelte';
  import { account } from './store.svelte';
  import type { Device, Provider } from './types';

  /** Settings › Yorin account: the beta switch, sign-in, the profile, sync, devices, and leaving. */
  const s = $derived(account.status);
  const p = $derived(s?.profile ?? null);
  let devices = $state<Device[]>([]);
  let qrOpen = $state(false);
  let deleteOpen = $state(false);
  let deleteText = $state('');
  let deleting = $state(false);
  let signOutOpen = $state(false);
  let pasted = $state('');
  let syncing = $state(false);
  let removing = $state<Device | null>(null);
  let removeOpen = $state(false);
  let invite = $state('');
  let redeeming = $state(false);
  let inviteError = $state('');
  /** The closed beta: waitlisted or blocked accounts don't sync (contract § Closed beta). */
  const held = $derived(s?.beta === 'waitlist' || s?.beta === 'blocked');
  /** Edited here, saved on blur or Enter. */
  let name = $derived(p?.displayName ?? '');

  $effect(() => {
    account.start();
  });

  $effect(() => {
    if (s?.enabled && s.signedIn) void loadDevices();
  });

  async function loadDevices() {
    devices = (await account.run(() => accountApi.devices(), "Couldn't load your devices")) ?? devices;
  }

  async function setEnabled(on: boolean) {
    account.status =
      (await account.run(() => accountApi.setEnabled(on), "Couldn't change that")) ?? account.status;
  }

  async function signIn(provider: Provider) {
    await account.run(() => accountApi.signIn(provider), "Couldn't open the browser");
    await account.refresh();
  }

  async function saveName() {
    const n = name.trim();
    if (!p || !n || n === p.displayName) {
      name = p?.displayName ?? '';
      return;
    }
    const st = await account.run(() => accountApi.updateProfile(n, null), "Couldn't change your name");
    if (st) {
      account.status = st;
      ui.toast({ title: 'Name changed', tone: 'success' });
    }
  }

  async function setShare(on: boolean) {
    const st = await account.run(() => accountApi.updateProfile(null, on), "Couldn't change that");
    if (st) account.status = st;
  }

  async function copyCode() {
    if (!p?.friendCode) return;
    await navigator.clipboard?.writeText(p.friendCode);
    ui.toast({ title: 'Friend code copied', detail: prettyCode(p.friendCode) });
  }

  async function syncNow() {
    syncing = true;
    const st = await account.run(() => accountApi.syncNow(), "Couldn't sync");
    if (st) account.status = st;
    syncing = false;
  }

  const redeemText: Record<string, string> = {
    invalid: "That code doesn't exist. Check it and try again.",
    expired: 'That code has expired.',
    used_up: 'That code has been used up.',
    blocked: "Sync isn't available for this account.",
  };

  async function redeem() {
    const code = invite.trim();
    if (!code) return;
    redeeming = true;
    inviteError = '';
    try {
      const r = await accountApi.redeemInvite(code);
      if (r === 'approved') {
        invite = '';
        ui.toast({ title: "You're in", detail: 'Your library starts syncing now.', tone: 'success' });
      } else {
        inviteError = redeemText[r] ?? "That code didn't work.";
      }
      await account.refresh();
    } catch (e) {
      inviteError = errorText(e);
    } finally {
      redeeming = false;
    }
  }

  async function exportData() {
    if (!isTauri) return ui.toast({ title: 'Export runs in the app' });
    const path = await commands.dialogSaveFile('Save your Yorin account data', 'yorin-account.json');
    if (!path) return;
    const ok = await account.run(
      () => accountApi.exportTo(path).then(() => true),
      "Couldn't export your data",
    );
    if (ok) ui.toast({ title: 'Your data was saved', detail: path, tone: 'success' });
  }

  async function signOut() {
    const st = await account.run(() => accountApi.signOut(), "Couldn't sign out");
    if (st) {
      account.status = st;
      ui.toast({ title: 'Signed out', detail: 'Your library stays on this computer.' });
    }
  }

  async function deleteAccount() {
    deleting = true;
    try {
      account.status = await accountApi.deleteAccount(deleteText);
      deleteOpen = false;
      ui.toast({ title: 'Your account was deleted', detail: 'Your library stays on this computer.' });
    } catch (e) {
      ui.toast({ title: "Couldn't delete your account", detail: errorText(e), tone: 'danger' });
    } finally {
      deleting = false;
    }
  }

  async function removeDevice() {
    const d = removing;
    if (!d) return;
    devices =
      (await account.run(() => accountApi.removeDevice(d.id), "Couldn't remove the device")) ?? devices;
  }

  const syncLine = $derived.by(() => {
    if (!s) return '';
    if (s.sync.running || syncing) return 'Syncing…';
    const last = s.sync.lastSync ? `Last sync ${ago(s.sync.lastSync)}` : 'Not synced yet';
    return `${last} · ${s.sync.library} in library · ${s.sync.progress} progress marks`;
  });
  const lastLine = $derived(
    s?.sync.lastSync
      ? `Last time: ${s.sync.lastPushed} sent, ${s.sync.lastPulled} received, ${s.sync.lastApplied} applied here`
      : '',
  );
  const thisDevice = (d: Device) => d.id.toLowerCase() === s?.deviceId.toLowerCase();
</script>

<Group
  header="Yorin account (beta)"
  footer={s && !s.available
    ? 'This build has no account server set up. Builds made from the source can point at their own (see the desktop README, "Yorin account backend").'
    : 'Optional. Sign in to keep your library, chapters read, episodes watched and categories safe in the cloud and the same on every device, and to recommend titles to friends. Tracker logins, add-on links and settings stay on this computer. Signing out keeps everything here.'}
>
  <ListRow title="Yorin account (beta)" subtitle="Cloud sync and friends" icon="cloud" color="blue">
    {#snippet trailing()}
      <Toggle
        label="Yorin account (beta)"
        checked={s?.enabled ?? false}
        disabled={s != null && !s.available}
        onchange={setEnabled}
      />
    {/snippet}
  </ListRow>
</Group>

{#if s?.enabled && !s.signedIn}
  <Group
    header="Sign in"
    footer="Your name and picture come from Google or Discord; you can change the name after."
  >
    <div class="signin">
      <Button variant="secondary" full loading={s.signingIn === 'google'} onclick={() => signIn('google')}>
        <span class="provider">
          <svg viewBox="0 0 24 24" aria-hidden="true" width="17" height="17">
            <path
              fill="#4285F4"
              d="M23.5 12.3c0-.8-.1-1.6-.2-2.3H12v4.5h6.5a5.6 5.6 0 0 1-2.4 3.6v3h3.9c2.3-2.1 3.5-5.2 3.5-8.8z"
            /><path
              fill="#34A853"
              d="M12 24c3.2 0 6-1.1 7.9-2.9l-3.9-3c-1.1.7-2.4 1.2-4 1.2-3.1 0-5.7-2.1-6.6-4.9h-4v3.1A12 12 0 0 0 12 24z"
            /><path fill="#FBBC05" d="M5.4 14.4a7.2 7.2 0 0 1 0-4.7V6.6h-4a12 12 0 0 0 0 10.9l4-3.1z" /><path
              fill="#EA4335"
              d="M12 4.8c1.8 0 3.3.6 4.6 1.8l3.4-3.4A12 12 0 0 0 1.4 6.6l4 3.1C6.3 6.9 8.9 4.8 12 4.8z"
            />
          </svg>Continue with Google
        </span>
      </Button>
      <Button variant="secondary" full loading={s.signingIn === 'discord'} onclick={() => signIn('discord')}>
        <span class="provider">
          <svg viewBox="0 0 24 24" aria-hidden="true" width="18" height="18">
            <path
              fill="#5865F2"
              d="M20.3 4.4A19.8 19.8 0 0 0 15.4 3l-.6 1.3a18.4 18.4 0 0 0-5.6 0L8.6 3a19.7 19.7 0 0 0-4.9 1.5A20.2 20.2 0 0 0 .2 18a19.9 19.9 0 0 0 6 3l1.3-2a12.9 12.9 0 0 1-2-1l.5-.4a14.2 14.2 0 0 0 12 0l.5.4c-.6.4-1.3.7-2 1l1.3 2a19.8 19.8 0 0 0 6-3A20.1 20.1 0 0 0 20.3 4.4zM8 15.3c-1.2 0-2.1-1.1-2.1-2.4S6.8 10.5 8 10.5s2.2 1.1 2.1 2.4c0 1.3-.9 2.4-2.1 2.4zm8 0c-1.2 0-2.1-1.1-2.1-2.4s.9-2.4 2.1-2.4 2.2 1.1 2.1 2.4c0 1.3-.9 2.4-2.1 2.4z"
            />
          </svg>Continue with Discord
        </span>
      </Button>
      <Button variant="ghost" full icon="qr" onclick={() => (qrOpen = true)}>Sign in with your phone</Button>
    </div>
    {#if s.signingIn}
      <ListRow
        title="Finish in your browser"
        subtitle="Yorin comes back by itself. If it doesn't, paste the address the browser ended on."
        icon="external"
        color="gray"
      >
        {#snippet trailing()}
          <Button
            size="sm"
            variant="ghost"
            onclick={() => accountApi.cancelSignIn().then(() => account.refresh())}
          >
            Cancel
          </Button>
        {/snippet}
      </ListRow>
      <div class="paste">
        <TextField label="Address" placeholder="yorin://auth-callback?code=…" bind:value={pasted} />
        <Button
          size="sm"
          variant="secondary"
          disabled={!pasted.trim()}
          onclick={() =>
            account.run(() => accountApi.completeLink(pasted), "Couldn't sign in").then(() => (pasted = ''))}
        >
          Sign in
        </Button>
      </div>
    {/if}
  </Group>
{/if}

{#if s?.enabled && s.signedIn && p}
  <section class="profile">
    <Avatar name={p.displayName} url={p.avatarUrl} size={64} />
    <div class="who">
      <input
        class="name"
        aria-label="Display name"
        maxlength="40"
        bind:value={name}
        onblur={saveName}
        onkeydown={(e) => e.key === 'Enter' && (e.currentTarget as HTMLInputElement).blur()}
      />
      {#if s.email}<span class="t-2 email">{s.email}</span>{/if}
    </div>
  </section>

  {#if s.beta === 'waitlist'}
    <Group
      header="Closed beta"
      footer="Yorin accounts are in a closed beta. Everything still works on this computer; your library syncs as soon as you're in. Got an invite code? Enter it here."
    >
      <ListRow
        title="You're on the waitlist"
        subtitle="Sync starts once your account is approved"
        icon="clock"
        color="orange"
      >
        {#snippet trailing()}
          <Button size="sm" variant="ghost" loading={syncing || s.sync.running} onclick={syncNow}>
            Check again
          </Button>
        {/snippet}
      </ListRow>
      <div class="paste">
        <TextField
          label="Invite code"
          placeholder="ABCD-2345"
          bind:value={invite}
          autocomplete="off"
          onkeydown={(e: KeyboardEvent) => e.key === 'Enter' && void redeem()}
        />
        <Button size="sm" variant="secondary" disabled={!invite.trim()} loading={redeeming} onclick={redeem}>
          Join
        </Button>
      </div>
      {#if inviteError}
        <p class="t-2 invite-error" role="alert">{inviteError}</p>
      {/if}
    </Group>
  {:else if s.beta === 'blocked'}
    <Group header="Closed beta" footer="Everything still works on this computer.">
      <ListRow title="Sync isn't available for this account" icon="alert" color="gray" />
    </Group>
  {/if}

  {#if !held}
    <Group
      header="Friends"
      footer="Friends add you with this code. Sharing activity shows them what you add and finish."
    >
      <ListRow
        title="Your friend code"
        subtitle={p.friendCode ? prettyCode(p.friendCode) : 'Loading…'}
        icon="user"
        color="purple"
      >
        {#snippet trailing()}
          <Button size="sm" variant="ghost" icon="copy" disabled={!p.friendCode} onclick={copyCode}>
            Copy
          </Button>
        {/snippet}
      </ListRow>
      <ListRow
        title="Share my activity with friends"
        subtitle="Added and finished titles"
        icon="sparkles"
        color="pink"
      >
        {#snippet trailing()}
          <Toggle label="Share my activity" checked={p.shareActivity} onchange={setShare} />
        {/snippet}
      </ListRow>
      <ListRow title="Friends and recommendations" icon="users" color="red" href="/friends" chevron />
    </Group>

    <Group header="Sync" footer={lastLine}>
      <ListRow title="Cloud sync" subtitle={syncLine} icon="refresh" color="teal">
        {#snippet trailing()}
          <Button size="sm" variant="secondary" loading={syncing || s.sync.running} onclick={syncNow}>
            Sync now
          </Button>
        {/snippet}
      </ListRow>
      {#if s.sync.lastError}
        <ListRow title="Last problem" subtitle={s.sync.lastError} icon="alert" color="red" />
      {/if}
    </Group>
  {/if}

  {#if devices.length}
    <Group
      header="Devices"
      footer="Removing a device takes it off this list; it stays signed in until it signs out."
    >
      {#each devices as d (d.id)}
        <ListRow
          title={d.name || platformLabel(d.platform)}
          subtitle="{platformLabel(d.platform)}{d.appVersion ? ` · Yorin ${d.appVersion}` : ''} · {thisDevice(
            d,
          )
            ? 'this computer'
            : `seen ${ago(d.lastSeen)}`}"
          icon={platformIcon(d.platform)}
          color={thisDevice(d) ? 'blue' : 'gray'}
        >
          {#snippet trailing()}
            {#if !thisDevice(d)}
              <Button size="sm" variant="ghost" onclick={() => ((removing = d), (removeOpen = true))}>
                Remove…
              </Button>
            {/if}
          {/snippet}
        </ListRow>
      {/each}
    </Group>
  {/if}

  <Group
    header="Account"
    footer="Deleting removes your account and everything in the cloud: library, progress, friends and recommendations. This computer keeps its library."
  >
    <ListRow title="Sign out" subtitle="Your library stays here" icon="log-out" color="gray">
      {#snippet trailing()}
        <Button size="sm" variant="secondary" onclick={() => (signOutOpen = true)}>Sign out</Button>
      {/snippet}
    </ListRow>
    <ListRow
      title="Export my data"
      subtitle="Everything the account holds, as a JSON file"
      icon="download"
      color="blue"
    >
      {#snippet trailing()}
        <Button size="sm" variant="secondary" onclick={exportData}>Export…</Button>
      {/snippet}
    </ListRow>
    <ListRow title="Delete account" icon="trash" color="red">
      {#snippet trailing()}
        <Button size="sm" variant="danger" onclick={() => ((deleteText = ''), (deleteOpen = true))}>
          Delete…
        </Button>
      {/snippet}
    </ListRow>
  </Group>
{/if}

<QrLoginSheet bind:open={qrOpen} />

<ConfirmSheet
  bind:open={signOutOpen}
  title="Sign out of Yorin?"
  message="Sync stops on this computer. Your library, progress and downloads stay here, and the cloud keeps your account."
  confirm="Sign out"
  danger={false}
  onconfirm={() => void signOut()}
/>

<ConfirmSheet
  bind:open={removeOpen}
  title="Remove {removing?.name || 'this device'}?"
  message="It leaves your device list. If it's still signed in, it comes back the next time it syncs."
  confirm="Remove"
  onconfirm={() => void removeDevice()}
/>

<Sheet bind:open={deleteOpen} label="Delete your Yorin account" width={440}>
  <div class="delete">
    <h2 class="t-title3">Delete your Yorin account?</h2>
    <p class="t-2">
      Your account, your cloud library and progress, your friends and recommendations are deleted for good.
      Every device is signed out. Libraries on your devices stay. Export your data first if you want a copy.
    </p>
    <TextField label="Type DELETE to confirm" bind:value={deleteText} autocomplete="off" data-autofocus />
    <div class="row">
      <Button variant="ghost" onclick={() => (deleteOpen = false)}>Cancel</Button>
      <Button
        variant="danger"
        disabled={deleteText.trim() !== 'DELETE'}
        loading={deleting}
        onclick={deleteAccount}
      >
        Delete account
      </Button>
    </div>
  </div>
</Sheet>

<style>
  .signin {
    display: flex;
    flex-direction: column;
    gap: 8px;
    padding: 14px 16px;
  }
  .provider {
    display: inline-flex;
    align-items: center;
    gap: 9px;
  }
  .paste {
    display: flex;
    align-items: flex-end;
    gap: 8px;
    padding: 4px 16px 14px;
  }
  .paste :global(.field) {
    flex: 1;
  }
  .invite-error {
    margin: 0;
    padding: 0 16px 14px;
    color: var(--color-danger);
    font-size: 13px;
  }
  .profile {
    display: flex;
    align-items: center;
    gap: 16px;
    padding: 4px 4px 0;
  }
  .who {
    display: flex;
    flex-direction: column;
    gap: 2px;
    min-width: 0;
  }
  .name {
    width: 320px;
    max-width: 100%;
    height: 36px;
    margin-left: -10px;
    padding: 0 10px;
    border: none;
    border-radius: var(--radius-sm);
    background: transparent;
    color: var(--color-text);
    font: inherit;
    font-size: 22px;
    font-weight: 700;
    transition: background var(--dur-fast);
  }
  .name:hover {
    background: var(--color-hover);
  }
  .name:focus {
    background: var(--color-fill);
    outline: none;
    box-shadow: inset 0 0 0 1px var(--color-primary);
  }
  .email {
    font-size: 13px;
  }
  .delete {
    display: flex;
    flex-direction: column;
    gap: 12px;
  }
  .row {
    display: flex;
    justify-content: flex-end;
    gap: 8px;
    margin-top: 4px;
  }
</style>
