<script lang="ts">
  import { errorText } from '$lib/api';
  import Button from '$lib/ds/components/Button.svelte';
  import Sheet from '$lib/ds/components/Sheet.svelte';
  import { ui } from '$lib/stores/ui.svelte';
  import { accountApi } from './index';
  import { account } from './store.svelte';
  import type { QrLogin } from './types';

  /**
   * "Sign in with your phone": a QR code of `yorin://login?code=…` and the pair code. The phone (signed in to Yorin)
   * scans it and approves; this computer polls and signs in by itself.
   */
  let { open = $bindable(false) }: { open?: boolean } = $props();
  let login = $state<QrLogin | null>(null);
  let error = $state<string | null>(null);
  let expired = $state(false);
  let loading = $state(false);
  let now = $state(Date.now());

  async function begin() {
    loading = true;
    error = null;
    expired = false;
    try {
      login = await accountApi.qrStart();
    } catch (e) {
      login = null;
      error = errorText(e);
    } finally {
      loading = false;
    }
  }

  $effect(() => {
    if (!open) return;
    void begin();
    const tick = setInterval(() => (now = Date.now()), 1000);
    let off = () => {};
    void accountApi.onQrExpired(() => (expired = true)).then((fn) => (off = fn));
    return () => {
      clearInterval(tick);
      off();
      login = null;
    };
  });

  // Signed in from the phone: done.
  $effect(() => {
    if (open && login && account.status?.signedIn) {
      open = false;
      ui.toast({
        title: `Signed in as ${account.status.profile?.displayName || 'you'}`,
        detail: 'Your library syncs now.',
        tone: 'success',
      });
    }
  });

  const left = $derived(login ? Math.max(0, Math.round((login.expiresAt - now) / 1000)) : 0);
  const clock = $derived(`${Math.floor(left / 60)}:${String(left % 60).padStart(2, '0')}`);
  const stale = $derived(expired || (login != null && left === 0));
</script>

<Sheet bind:open label="Sign in with your phone" width={460} onclose={() => void accountApi.cancelSignIn()}>
  <div class="qr-sheet">
    <h2 class="t-title3">Sign in with your phone</h2>
    <p class="t-2">
      On your phone, open Yorin › Settings › Yorin account and scan this code (or open it with the camera).
      Then check that the number matches and approve.
    </p>
    <div class="code" class:stale>
      {#if login}
        <!-- eslint-disable-next-line svelte/no-at-html-tags -- our own SVG from the core (qrcode), no user input -->
        <div class="svg" aria-label="QR code to sign in">{@html login.svg}</div>
      {:else if error}
        <p class="t-2 err">{error}</p>
      {:else}
        <span class="spinner" aria-label="Making a code"></span>
      {/if}
      {#if stale}
        <div class="over">
          <p>This code expired</p>
          <Button variant="primary" size="sm" onclick={begin} {loading}>Show a new code</Button>
        </div>
      {/if}
    </div>
    {#if login}
      <div class="pair">
        <span class="t-overline">Number to check</span>
        <span class="digits tabular" aria-label="Pair code {login.pairCode.split('').join(' ')}">
          {login.pairCode}
        </span>
        {#if !stale}<span class="t-2 small">Expires in {clock} · waiting for your phone…</span>{/if}
      </div>
    {/if}
    <div class="row">
      {#if error}<Button variant="secondary" onclick={begin} {loading}>Try again</Button>{/if}
      <Button variant="ghost" onclick={() => ((open = false), void accountApi.cancelSignIn())}>Cancel</Button>
    </div>
  </div>
</Sheet>

<style>
  .qr-sheet {
    display: flex;
    flex-direction: column;
    gap: 12px;
  }
  .code {
    position: relative;
    align-self: center;
    width: 232px;
    height: 232px;
    display: grid;
    place-items: center;
    margin: 6px 0;
    padding: 10px;
    border-radius: var(--radius-lg);
    background: #fff;
    box-shadow:
      0 0 0 0.5px var(--color-hairline),
      0 8px 28px rgb(0 0 0 / 0.14);
  }
  .svg,
  .svg :global(svg) {
    width: 212px;
    height: 212px;
    display: block;
  }
  .stale .svg {
    filter: blur(3px);
    opacity: 0.35;
  }
  .over {
    position: absolute;
    inset: 0;
    display: flex;
    flex-direction: column;
    align-items: center;
    justify-content: center;
    gap: 10px;
    color: #1c1c1e;
    font-weight: 600;
  }
  .err {
    color: #1c1c1e;
    padding: 12px;
    text-align: center;
  }
  .spinner {
    width: 26px;
    height: 26px;
    border-radius: 50%;
    border: 2.5px solid rgb(0 0 0 / 0.12);
    border-top-color: #1c1c1e;
    animation: spin 0.9s linear infinite;
  }
  @keyframes spin {
    to {
      transform: rotate(360deg);
    }
  }
  .pair {
    display: flex;
    flex-direction: column;
    align-items: center;
    gap: 4px;
  }
  .digits {
    font-size: 34px;
    font-weight: 700;
    letter-spacing: 0.32em;
    padding-left: 0.32em;
    color: var(--color-text);
  }
  .small {
    font-size: 12px;
  }
  .row {
    display: flex;
    justify-content: flex-end;
    gap: 8px;
    margin-top: 4px;
  }
</style>
