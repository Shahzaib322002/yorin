<script lang="ts">
  import { untrack } from 'svelte';
  import { errorText } from '$lib/api';
  import Button from '$lib/ds/components/Button.svelte';
  import Icon from '$lib/ds/components/Icon.svelte';
  import IconButton from '$lib/ds/components/IconButton.svelte';
  import Sheet from '$lib/ds/components/Sheet.svelte';
  import TextField from '$lib/ds/components/TextField.svelte';
  import { ui } from '$lib/stores/ui.svelte';
  import TrackerMark from './TrackerMark.svelte';
  import { trackingApi } from './index';
  import type { LoginStart, TrackerInfo } from './types';

  /**
   * The login sheet for one tracker (browser link, PIN, password or a pasted code), shared by Settings › Tracking
   * and the welcome flow. Set `tracker` to open it; `onclose` runs when it closes, `onloggedin` after a login.
   */
  let {
    tracker,
    onclose,
    onloggedin,
  }: { tracker: TrackerInfo | null; onclose: () => void; onloggedin?: (t: TrackerInfo) => void } = $props();

  let login = $state<TrackerInfo | null>(null);
  let start = $state<LoginStart | null>(null);
  let oob = $state(false);
  let paste = $state('');
  let username = $state('');
  let password = $state('');
  let working = $state(false);
  let loginError = $state<string | null>(null);
  let copied = $state(false);

  $effect(() => {
    const t = tracker;
    untrack(() => {
      if (t && t.tracker !== login?.tracker) void begin(t);
      else if (!t && login) login = null;
    });
  });

  $effect(() => {
    const off = trackingApi.onLogin((e) => {
      if (login?.tracker !== e.tracker) return;
      if (e.ok) loggedIn(login, e.username);
      else loginError = e.error;
    });
    return () => void off.then((f) => f());
  });

  const loggedIn = (t: TrackerInfo, name?: string | null) => {
    ui.toast({ title: `Logged in to ${t.name}`, detail: name ?? undefined, icon: 'user' });
    onloggedin?.(t);
    close(false);
  };

  async function begin(t: TrackerInfo, outOfBand = false) {
    login = t;
    ui.loginSheet = t.tracker;
    start = null;
    oob = outOfBand;
    paste = '';
    username = '';
    password = '';
    loginError = null;
    copied = false;
    if (t.loginKind === 'password') return;
    try {
      start = await trackingApi.loginStart(t.tracker, outOfBand || undefined);
    } catch (e) {
      loginError = errorText(e);
    }
  }

  function close(cancel = true) {
    login = null;
    ui.loginSheet = null;
    if (cancel) void trackingApi.loginCancel();
    onclose();
  }

  async function submit() {
    if (!login) return;
    const t = login;
    working = true;
    loginError = null;
    try {
      if (t.loginKind === 'password') await trackingApi.loginPassword(t.tracker, username, password);
      else await trackingApi.loginPaste(t.tracker, paste);
      if (login) loggedIn(t, t.loginKind === 'password' ? username : null);
    } catch (e) {
      loginError = errorText(e);
    } finally {
      working = false;
    }
  }

  async function copyCode() {
    if (!start?.userCode) return;
    await navigator.clipboard?.writeText(start.userCode).catch(() => {});
    copied = true;
  }

  const kindsLine = (t: TrackerInfo) =>
    [
      t.kinds.includes('manga') ? 'Manga' : null,
      t.kinds.includes('anime') ? 'Anime' : null,
      t.kinds.includes('tv') ? 'Movies & TV' : null,
    ]
      .filter(Boolean)
      .join(' · ');
  const host = (url: string | null | undefined) => {
    try {
      return url ? new URL(url).host.replace(/^www\./, '') : '';
    } catch {
      return '';
    }
  };
</script>

{#if login}
  <Sheet open={true} label="Log in to {login.name}" width={460} onclose={() => close()}>
    <div class="login" style:--tk={login.color}>
      <div class="lh">
        <TrackerMark tracker={login.tracker} short={login.short} color={login.color} size={48} />
        <div>
          <h2 class="t-title3">Log in to {login.name}</h2>
          <p class="t-footnote t-2">{kindsLine(login)}</p>
        </div>
        <span class="x">
          <IconButton icon="close" label="Close" size="sm" variant="filled" onclick={() => close()} />
        </span>
      </div>

      {#if login.loginKind === 'password'}
        <TextField label="Username or email" bind:value={username} autocomplete="username" data-autofocus />
        <TextField label="Password" type="password" bind:value={password} autocomplete="current-password" />
        <Button variant="mode" disabled={working || !username || !password} onclick={submit}>
          {working ? 'Logging in…' : 'Log in'}
        </Button>
        <p class="t-footnote t-2 fine">
          Sent only to {login.name}. Yorin keeps the login token, not your password.
        </p>
      {:else if login.loginKind === 'pin'}
        {#if start?.userCode}
          <ol class="steps">
            <li>
              Open <a href={start.url ?? '#'} target="_blank" rel="noreferrer">
                {host(start.url) || start.url}
              </a>
            </li>
            <li>
              {start.url?.includes('user_code=')
                ? 'Check that it shows this code, then approve:'
                : 'Enter this code:'}
            </li>
          </ol>
          <button type="button" class="code tabular" onclick={copyCode} title="Copy">
            {start.userCode}
            <span class="copy"><Icon name={copied ? 'check' : 'copy'} size={16} /></span>
          </button>
          <p class="waiting t-footnote t-2">
            <span class="spin"></span>Waiting for {login.name}… this closes by itself.
          </p>
        {:else if !loginError}
          <p class="waiting t-2"><span class="spin"></span>Getting a code…</p>
        {/if}
      {:else}
        {#if oob}
          <ol class="steps">
            <li>Approve Yorin on the page that opened in your browser.</li>
            <li>{login.name} shows a code. Paste it here.</li>
          </ol>
        {:else}
          <p class="waiting t-2">
            <span class="spin"></span>
            <span>Approve Yorin in your browser. You'll come back here by yourself.</span>
          </p>
        {/if}
        {#if start?.url}
          <a class="again t-footnote" href={start.url} target="_blank" rel="noreferrer">
            <Icon name="external" size={13} /> Open the {login.name} page again
          </a>
        {/if}
        <div class="paste">
          <span class="t-footnote t-2">
            {oob ? 'Code' : "Didn't come back? Paste the code or the address you landed on"}
          </span>
          <div class="pr">
            <input
              placeholder={oob ? 'Code from ' + login.name : 'Code or address'}
              bind:value={paste}
              onkeydown={(e) => e.key === 'Enter' && paste.trim() && submit()}
              data-autofocus={oob || undefined}
            />
            <Button
              size="sm"
              variant={oob ? 'mode' : 'secondary'}
              disabled={working || !paste.trim()}
              onclick={submit}
            >
              {working ? 'Checking…' : 'Continue'}
            </Button>
          </div>
        </div>
        {#if login.tracker === 'trakt'}
          <button type="button" class="alt t-footnote" onclick={() => login && begin(login, !oob)}>
            {oob ? 'Come back to Yorin automatically instead' : 'Use a code instead'}
          </button>
        {/if}
      {/if}
      {#if loginError}
        <p class="err t-footnote"><Icon name="alert" size={14} /> {loginError}</p>
      {/if}
    </div>
  </Sheet>
{/if}

<style>
  .pr input {
    height: 32px;
    padding: 0 10px;
    border: none;
    border-radius: var(--radius-sm);
    background: var(--color-fill);
    color: var(--color-text);
    font: inherit;
    font-size: 13px;
  }
  .login {
    display: flex;
    flex-direction: column;
    gap: 14px;
  }
  .lh {
    display: flex;
    align-items: center;
    gap: 14px;
  }
  .lh > div {
    flex: 1;
    min-width: 0;
  }
  .lh h2,
  .lh p {
    margin: 0;
  }
  .x {
    align-self: flex-start;
  }
  .steps {
    margin: 0;
    padding-left: 20px;
    display: flex;
    flex-direction: column;
    gap: 4px;
    font-size: 14px;
  }
  .code {
    display: flex;
    align-items: center;
    justify-content: center;
    gap: 12px;
    height: 72px;
    border: none;
    border-radius: 16px;
    background: var(--color-fill);
    color: var(--color-text);
    font: inherit;
    font-size: 34px;
    font-weight: 800;
    letter-spacing: 0.18em;
    cursor: copy;
  }
  .copy {
    color: var(--color-text-3);
    display: inline-flex;
  }
  .waiting {
    display: flex;
    align-items: center;
    gap: 10px;
    margin: 0;
    padding: 12px 14px;
    border-radius: 14px;
    background: var(--color-fill);
  }
  .spin {
    flex: none;
    width: 16px;
    height: 16px;
    border-radius: 50%;
    border: 2px solid color-mix(in srgb, var(--mode-accent) 25%, transparent);
    border-top-color: var(--mode-accent);
    animation: spin 0.9s linear infinite;
  }
  @keyframes spin {
    to {
      transform: rotate(360deg);
    }
  }
  .again {
    display: inline-flex;
    align-items: center;
    gap: 6px;
    align-self: flex-start;
    color: var(--color-accent-text);
    text-decoration: none;
  }
  .paste {
    display: flex;
    flex-direction: column;
    gap: 6px;
  }
  .pr {
    display: flex;
    gap: 8px;
  }
  .pr input {
    flex: 1;
  }
  .alt {
    align-self: flex-start;
    padding: 0;
    border: none;
    background: none;
    color: var(--color-accent-text);
    font: inherit;
    cursor: pointer;
  }
  .alt:hover {
    text-decoration: underline;
  }
  .fine {
    margin: -4px 0 0;
  }
  .err {
    display: flex;
    align-items: flex-start;
    gap: 6px;
    color: var(--color-danger);
    margin: 0;
  }
  a {
    color: var(--color-accent-text);
  }
</style>
