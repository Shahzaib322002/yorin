<script lang="ts">
  import { errorText } from '$lib/api';
  import Button from '$lib/ds/components/Button.svelte';
  import Icon from '$lib/ds/components/Icon.svelte';
  import Sheet from '$lib/ds/components/Sheet.svelte';
  import { platformLabel } from './format';
  import { accountApi } from './index';
  import { account } from './store.svelte';
  import type { Approved } from './types';

  /**
   * A `yorin://login?code=…` link opened while signed in: another device (a TV, a computer) asks to sign in to this
   * account. Nothing happens until the user approves; the server names the device and its number only then, so the
   * sheet asks to compare the number afterwards.
   */
  let open = $state(false);
  let busy = $state(false);
  let done = $state<Approved | null>(null);
  let error = $state<string | null>(null);

  $effect(() => {
    if (account.approveCode) {
      open = true;
      done = null;
      error = null;
    }
  });

  function close() {
    open = false;
    account.approveCode = null;
  }

  async function approve() {
    const code = account.approveCode;
    if (!code) return;
    busy = true;
    try {
      done = await accountApi.approve(code);
      account.approveCode = null;
    } catch (e) {
      error = errorText(e);
    } finally {
      busy = false;
    }
  }
</script>

<Sheet bind:open label="Sign in on another device" width={420} onclose={close}>
  <div class="approve">
    <span class="glyph"><Icon name={done ? 'check' : 'shield'} size={26} stroke={1.8} /></span>
    {#if done}
      <h2 class="t-title3">Signed in on {done.deviceName || 'the other device'}</h2>
      <p class="t-2">
        {platformLabel(done.platform)} · number <strong class="tabular">{done.pairCode}</strong>. If the
        number on that screen is different, remove the device in Settings › Yorin account.
      </p>
      <div class="row"><Button variant="primary" data-autofocus onclick={close}>Done</Button></div>
    {:else}
      <h2 class="t-title3">Sign in on another device?</h2>
      <p class="t-2">
        A device is asking to sign in to your Yorin account with a code you opened. Approve only if you
        started this yourself and that device is showing a sign-in code right now.
      </p>
      {#if error}<p class="t-2 err">{error}</p>{/if}
      <div class="row">
        <Button variant="ghost" onclick={close}>Not now</Button>
        <Button variant="primary" data-autofocus loading={busy} onclick={approve}>Approve</Button>
      </div>
    {/if}
  </div>
</Sheet>

<style>
  .approve {
    display: flex;
    flex-direction: column;
    gap: 10px;
  }
  .glyph {
    display: grid;
    place-items: center;
    width: 52px;
    height: 52px;
    border-radius: 50%;
    background: var(--color-primary-soft);
    color: var(--color-accent-text);
  }
  .err {
    color: var(--color-danger, #ff453a);
  }
  .row {
    display: flex;
    justify-content: flex-end;
    gap: 8px;
    margin-top: 8px;
  }
</style>
