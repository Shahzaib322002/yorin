<script lang="ts">
  import Button from '$lib/ds/components/Button.svelte';
  import EmptyState from '$lib/ds/components/EmptyState.svelte';
  import Icon from '$lib/ds/components/Icon.svelte';
  import Sheet from '$lib/ds/components/Sheet.svelte';
  import { goto } from '$app/navigation';
  import { ui } from '$lib/stores/ui.svelte';
  import Avatar from './Avatar.svelte';
  import { accountApi } from './index';
  import { account } from './store.svelte';
  import type { TitleOwner } from './types';

  /** "Recommend to a friend…" on a title page: pick friends, add a note if you like, send. */
  let {
    open = $bindable(false),
    owner,
    id,
    title,
  }: { open?: boolean; owner: TitleOwner; id: number; title: string } = $props();
  const NOTE_MAX = 280;
  let picked = $state<string[]>([]);
  let note = $state('');
  let sending = $state(false);

  $effect(() => {
    if (!open) return;
    picked = [];
    note = '';
    void account.refreshSocial();
  });

  const friends = $derived(account.acceptedFriends);

  function toggle(userId: string) {
    picked = picked.includes(userId) ? picked.filter((x) => x !== userId) : [...picked, userId];
  }

  async function send() {
    sending = true;
    const n = await account.run(() => accountApi.recommend(picked, owner, id, note), "Couldn't send it");
    sending = false;
    if (n == null) return;
    open = false;
    const who =
      n === 1 ? (friends.find((f) => f.userId === picked[0])?.displayName ?? 'your friend') : `${n} friends`;
    ui.toast({ title: `Sent to ${who}`, detail: title, tone: 'success', icon: 'send' });
  }
</script>

<Sheet bind:open label="Recommend to a friend" width={460}>
  <div class="rec">
    <h2 class="t-title3">Recommend to a friend</h2>
    <p class="t-2 what">{title}</p>
    {#if friends.length}
      <ul class="friends" aria-label="Friends">
        {#each friends as f (f.userId)}
          {@const on = picked.includes(f.userId)}
          <li>
            <button type="button" class:on aria-pressed={on} onclick={() => toggle(f.userId)}>
              <Avatar name={f.displayName} url={f.avatarUrl} size={32} />
              <span class="n">{f.displayName || 'A friend'}</span>
              <span class="check" aria-hidden="true">
                {#if on}<Icon name="check" size={14} stroke={2.6} />{/if}
              </span>
            </button>
          </li>
        {/each}
      </ul>
      <label class="note">
        <span class="lbl">Note <span class="t-3">(optional)</span></span>
        <textarea rows="3" maxlength={NOTE_MAX} placeholder="Why they'd like it" bind:value={note}></textarea>
        <span class="count t-3 tabular">{note.length}/{NOTE_MAX}</span>
      </label>
      <div class="row">
        <Button variant="ghost" onclick={() => (open = false)}>Cancel</Button>
        <Button variant="primary" icon="send" disabled={!picked.length} loading={sending} onclick={send}>
          Send
        </Button>
      </div>
    {:else if account.socialLoading}
      <p class="t-2">Loading your friends…</p>
    {:else}
      <EmptyState icon="users" title="No friends yet" message="Add a friend with their friend code first.">
        {#snippet actions()}
          <Button variant="primary" onclick={() => ((open = false), void goto('/friends'))}>
            Add a friend
          </Button>
        {/snippet}
      </EmptyState>
    {/if}
  </div>
</Sheet>

<style>
  .rec {
    display: flex;
    flex-direction: column;
    gap: 12px;
  }
  .what {
    margin-top: -6px;
    font-weight: 600;
    color: var(--color-text);
  }
  .friends {
    list-style: none;
    margin: 0;
    padding: 4px;
    display: flex;
    flex-direction: column;
    gap: 2px;
    max-height: 260px;
    overflow-y: auto;
    border-radius: var(--radius-lg);
    background: var(--color-fill);
  }
  .friends button {
    width: 100%;
    display: flex;
    align-items: center;
    gap: 10px;
    padding: 6px 10px;
    border: none;
    border-radius: var(--radius-sm);
    background: transparent;
    color: var(--color-text);
    font: inherit;
    text-align: left;
    cursor: pointer;
    transition: background var(--dur-fast);
  }
  .friends button:hover {
    background: var(--color-hover);
  }
  .n {
    flex: 1;
    font-weight: 500;
  }
  .check {
    width: 22px;
    height: 22px;
    display: grid;
    place-items: center;
    border-radius: 50%;
    box-shadow: inset 0 0 0 1.5px var(--color-separator);
    color: var(--color-on-primary);
    transition: background var(--dur-fast);
  }
  .on .check {
    background: var(--color-primary);
    box-shadow: none;
  }
  .note {
    position: relative;
    display: flex;
    flex-direction: column;
    gap: 6px;
  }
  .lbl {
    font-size: 13px;
    font-weight: 600;
    color: var(--color-text-2);
  }
  textarea {
    resize: none;
    padding: 9px 12px;
    border: none;
    border-radius: var(--radius-sm);
    background: var(--color-fill);
    color: var(--color-text);
    font: inherit;
  }
  textarea:focus {
    outline: none;
    background: var(--color-card);
    box-shadow: inset 0 0 0 1px var(--color-primary);
  }
  .count {
    align-self: flex-end;
    font-size: 11px;
  }
  .row {
    display: flex;
    justify-content: flex-end;
    gap: 8px;
  }
</style>
