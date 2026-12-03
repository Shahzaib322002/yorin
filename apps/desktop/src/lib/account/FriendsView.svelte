<script lang="ts">
  import { goto } from '$app/navigation';
  import Button from '$lib/ds/components/Button.svelte';
  import EmptyState from '$lib/ds/components/EmptyState.svelte';
  import Group from '$lib/ds/components/Group.svelte';
  import IconButton from '$lib/ds/components/IconButton.svelte';
  import Poster from '$lib/ds/components/Poster.svelte';
  import Skeleton from '$lib/ds/components/Skeleton.svelte';
  import Page from '$lib/components/Page.svelte';
  import ConfirmSheet from '$lib/manga/ConfirmSheet.svelte';
  import { ui } from '$lib/stores/ui.svelte';
  import Avatar from './Avatar.svelte';
  import { activityVerb, ago, kindLabel, names, normaliseCode, posterKind, prettyCode } from './format';
  import { accountApi } from './index';
  import { account } from './store.svelte';
  import type { Activity, Friend, Recommendation } from './types';

  /** Friends: add by code, requests, recommendations you got, what friends added and finished, the list. */
  let code = $state('');
  let adding = $state(false);
  let removing = $state<Friend | null>(null);
  let removeOpen = $state(false);

  $effect(() => {
    account.start();
  });
  $effect(() => {
    if (account.active) void account.refreshSocial();
  });

  const me = $derived(account.status?.userId ?? null);
  const who = $derived(names(account.friends, me));
  const incoming = $derived(account.friends.filter((f) => f.status === 'pending' && f.incoming));
  const outgoing = $derived(account.friends.filter((f) => f.status === 'pending' && !f.incoming));
  const friends = $derived(account.acceptedFriends);
  const myCode = $derived(account.status?.profile?.friendCode ?? '');
  const loading = $derived(account.socialLoading && !account.friends.length && !account.inbox.length);

  async function add() {
    const c = normaliseCode(code);
    if (c.length !== 8) return;
    adding = true;
    const r = await account.run(() => accountApi.requestFriend(c), "Couldn't send the request");
    adding = false;
    if (!r) return;
    const msg = {
      requested: {
        title: 'Request sent',
        detail: 'You’re friends once they accept.',
        tone: 'success' as const,
      },
      accepted: {
        title: 'You’re friends now',
        detail: 'They had already asked you.',
        tone: 'success' as const,
      },
      not_found: {
        title: 'No one has that code',
        detail: 'Check the 8 letters and digits.',
        tone: 'danger' as const,
      },
      self: {
        title: 'That’s your own code',
        detail: 'Ask your friend for theirs.',
        tone: 'default' as const,
      },
    }[r];
    ui.toast(msg);
    if (r === 'requested' || r === 'accepted') {
      code = '';
      void account.refreshSocial();
    }
  }

  async function accept(f: Friend) {
    const list = await account.run(() => accountApi.acceptFriend(f.userId), "Couldn't accept");
    if (list) {
      account.friends = list;
      ui.toast({ title: `You and ${f.displayName || 'your friend'} are friends`, tone: 'success' });
      void account.refreshSocial();
    }
  }

  async function remove(f: Friend) {
    const list = await account.run(() => accountApi.removeFriend(f.userId), "Couldn't remove");
    if (list) account.friends = list;
  }

  async function openRec(r: Recommendation) {
    if (!r.seen) {
      account.inbox = account.inbox.map((x) => (x.id === r.id ? { ...x, seen: true } : x));
      void accountApi.markSeen(r.id).catch(() => {});
    }
    await account.open(r.kind, r.item);
  }

  function openActivity(a: Activity) {
    void account.open(a.itemKind ?? 'manga', a.item);
  }

  async function copyCode() {
    await navigator.clipboard?.writeText(myCode);
    ui.toast({ title: 'Friend code copied', detail: prettyCode(myCode) });
  }
</script>

<Page title="Friends" subtitle="Recommend titles to each other and see what friends add and finish.">
  {#snippet actions()}
    <IconButton icon="refresh" label="Refresh" onclick={() => account.refreshSocial()} />
  {/snippet}

  {#if !account.active}
    <EmptyState
      icon="users"
      title="Sign in to see your friends"
      message="Friends come with a Yorin account. Turn it on in Settings › Yorin account."
    >
      {#snippet actions()}<Button variant="primary" onclick={() => goto('/settings/account')}>
          Open Settings
        </Button>{/snippet}
    </EmptyState>
  {:else}
    {#if account.socialError}
      <p class="t-2 problem">{account.socialError}</p>
    {/if}
    <div class="cols">
      <div class="main">
        <section>
          <h2 class="t-title3">Recommended to you</h2>
          {#if loading}
            <div class="recs">
              {#each [0, 1] as i (i)}<Skeleton height="112px" />{/each}
            </div>
          {:else if account.inbox.length}
            <ul class="recs">
              {#each account.inbox as r (r.id)}
                <li>
                  <button type="button" class="rec" class:unseen={!r.seen} onclick={() => openRec(r)}>
                    <span class="cover">
                      <Poster
                        src={account.img(r.item.cover)}
                        title={r.item.title}
                        kind={posterKind(r.kind)}
                      />
                    </span>
                    <span class="body">
                      <span class="meta t-2">
                        {#if !r.seen}<span class="dot" aria-label="New"></span>{/if}
                        {who.get(r.sender) ?? 'A friend'} · {kindLabel(r.kind)} · {ago(r.createdAt)}
                      </span>
                      <span class="title">{r.item.title || 'Untitled'}</span>
                      {#if r.note}<span class="quote">“{r.note}”</span>{/if}
                    </span>
                  </button>
                </li>
              {/each}
            </ul>
          {:else}
            <p class="t-2 quiet">
              Nothing yet. When a friend recommends a title, it shows up here; open it to read or watch.
            </p>
          {/if}
        </section>

        <section>
          <h2 class="t-title3">Activity</h2>
          {#if account.feed.length}
            <ul class="feed">
              {#each account.feed as a (a.id)}
                <li>
                  <button type="button" class="act" onclick={() => openActivity(a)}>
                    <span class="thumb">
                      <Poster
                        src={account.img(a.item.cover)}
                        title={a.item.title}
                        kind={posterKind(a.itemKind)}
                      />
                    </span>
                    <span class="line">
                      <strong>{who.get(a.userId) ?? 'A friend'}</strong>
                      {activityVerb(a)}
                      <strong>{a.item.title || 'a title'}</strong>
                    </span>
                    <span class="t-3 when">{ago(a.createdAt)}</span>
                  </button>
                </li>
              {/each}
            </ul>
          {:else if !loading}
            <p class="t-2 quiet">
              What friends add and finish appears here when they share their activity. You can share yours in
              Settings › Yorin account.
            </p>
          {/if}
        </section>
      </div>

      <aside class="side">
        <Group
          header="Add a friend"
          footer="Friends can recommend titles to you and see your activity if you share it."
        >
          <form
            class="add"
            onsubmit={(e) => {
              e.preventDefault();
              void add();
            }}
          >
            <input
              class="code tabular"
              aria-label="Friend code"
              placeholder="Their friend code"
              autocomplete="off"
              spellcheck="false"
              value={code}
              oninput={(e) => (code = normaliseCode((e.currentTarget as HTMLInputElement).value))}
            />
            <Button type="submit" variant="primary" size="sm" loading={adding} disabled={code.length !== 8}>
              Add
            </Button>
          </form>
          {#if myCode}
            <div class="mine">
              <span class="t-2">Share yours</span>
              <Button size="sm" variant="ghost" icon="copy" onclick={copyCode}>{prettyCode(myCode)}</Button>
            </div>
          {/if}
        </Group>

        {#if incoming.length || outgoing.length}
          <Group header="Requests">
            {#each incoming as f (f.userId)}
              <div class="person">
                <Avatar name={f.displayName} url={f.avatarUrl} size={32} />
                <span class="who">
                  <span class="nm">{f.displayName || 'Someone'}</span><span class="t-3">
                    wants to be friends
                  </span>
                </span>
                <Button size="sm" variant="ghost" onclick={() => remove(f)}>Decline</Button>
                <Button size="sm" variant="primary" onclick={() => accept(f)}>Accept</Button>
              </div>
            {/each}
            {#each outgoing as f (f.userId)}
              <div class="person">
                <Avatar name={f.displayName} url={f.avatarUrl} size={32} />
                <span class="who">
                  <span class="nm">{f.displayName || 'Someone'}</span><span class="t-3">
                    Request sent {ago(f.createdAt)}
                  </span>
                </span>
                <Button size="sm" variant="ghost" onclick={() => remove(f)}>Withdraw</Button>
              </div>
            {/each}
          </Group>
        {/if}

        <Group header="Friends · {friends.length}">
          {#each friends as f (f.userId)}
            <div class="person">
              <Avatar name={f.displayName} url={f.avatarUrl} size={32} />
              <span class="who"><span class="nm">{f.displayName || 'A friend'}</span></span>
              <IconButton
                icon="close"
                label="Remove {f.displayName}"
                size="sm"
                onclick={() => ((removing = f), (removeOpen = true))}
              />
            </div>
          {:else}
            <p class="t-2 empty">Add someone with their code above.</p>
          {/each}
        </Group>
      </aside>
    </div>
  {/if}
</Page>

<ConfirmSheet
  bind:open={removeOpen}
  title="Remove {removing?.displayName || 'this friend'}?"
  message="You stop seeing each other's activity and can't recommend titles to each other. Recommendations you already got stay."
  confirm="Remove"
  onconfirm={() => removing && void remove(removing)}
/>

<style>
  .problem {
    color: var(--color-danger);
  }
  .cols {
    display: grid;
    grid-template-columns: minmax(0, 1fr) 340px;
    gap: 32px;
    align-items: start;
  }
  .main {
    display: flex;
    flex-direction: column;
    gap: 28px;
  }
  section {
    display: flex;
    flex-direction: column;
    gap: 12px;
  }
  .side {
    display: flex;
    flex-direction: column;
    gap: 24px;
    position: sticky;
    top: calc(var(--layout-titlebar) + 12px);
  }
  .quiet {
    max-width: 520px;
  }
  .recs {
    list-style: none;
    margin: 0;
    padding: 0;
    display: grid;
    grid-template-columns: repeat(auto-fill, minmax(300px, 1fr));
    gap: 12px;
  }
  .rec {
    width: 100%;
    height: 100%;
    display: flex;
    gap: 14px;
    padding: 12px;
    border: none;
    border-radius: var(--radius-lg);
    background: var(--color-card);
    box-shadow: 0 0 0 0.5px var(--color-hairline);
    color: var(--color-text);
    font: inherit;
    text-align: left;
    cursor: pointer;
    transition:
      transform var(--dur-fast) var(--ease-out),
      box-shadow var(--dur-fast);
  }
  .rec:hover {
    transform: translateY(-1px);
    box-shadow:
      0 0 0 0.5px var(--color-hairline),
      0 6px 18px rgb(0 0 0 / 0.12);
  }
  .cover {
    flex: none;
    width: 64px;
  }
  .body {
    display: flex;
    flex-direction: column;
    gap: 4px;
    min-width: 0;
  }
  .meta {
    display: flex;
    align-items: center;
    gap: 6px;
    font-size: 12px;
  }
  .dot {
    width: 7px;
    height: 7px;
    border-radius: 50%;
    background: var(--color-primary);
  }
  .title {
    font-weight: 650;
    font-size: 15px;
    line-height: 1.25;
    display: -webkit-box;
    -webkit-line-clamp: 2;
    line-clamp: 2;
    -webkit-box-orient: vertical;
    overflow: hidden;
  }
  .quote {
    font-size: 13px;
    color: var(--color-text-2);
    display: -webkit-box;
    -webkit-line-clamp: 3;
    line-clamp: 3;
    -webkit-box-orient: vertical;
    overflow: hidden;
  }
  .feed {
    list-style: none;
    margin: 0;
    padding: 4px;
    display: flex;
    flex-direction: column;
    border-radius: var(--radius-lg);
    background: var(--color-card);
    box-shadow: 0 0 0 0.5px var(--color-hairline);
  }
  .act {
    width: 100%;
    display: flex;
    align-items: center;
    gap: 12px;
    padding: 8px 10px;
    border: none;
    border-radius: var(--radius-sm);
    background: transparent;
    color: var(--color-text);
    font: inherit;
    text-align: left;
    cursor: pointer;
  }
  .act:hover {
    background: var(--color-hover);
  }
  .thumb {
    flex: none;
    width: 30px;
  }
  .line {
    flex: 1;
    min-width: 0;
    font-size: 14px;
  }
  .line strong {
    font-weight: 600;
  }
  .when {
    flex: none;
    font-size: 12px;
  }
  .add {
    display: flex;
    gap: 8px;
    padding: 12px 12px 8px 16px;
  }
  .code {
    flex: 1;
    min-width: 0;
    height: 32px;
    padding: 0 10px;
    border: none;
    border-radius: var(--radius-sm);
    background: var(--color-fill);
    color: var(--color-text);
    font: inherit;
    letter-spacing: 0.12em;
  }
  .code::placeholder {
    letter-spacing: normal;
  }
  .code:focus {
    outline: none;
    background: var(--color-card);
    box-shadow: inset 0 0 0 1px var(--color-primary);
  }
  .mine {
    display: flex;
    align-items: center;
    justify-content: space-between;
    padding: 0 8px 10px 16px;
  }
  .person {
    display: flex;
    align-items: center;
    gap: 10px;
    padding: 8px 12px 8px 16px;
  }
  .person + .person {
    border-top: 0.5px solid var(--color-separator);
  }
  .who {
    flex: 1;
    min-width: 0;
    display: flex;
    flex-direction: column;
  }
  .nm {
    font-weight: 550;
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
  }
  .who .t-3 {
    font-size: 12px;
  }
  .empty {
    padding: 12px 16px;
  }
  @media (max-width: 1100px) {
    .cols {
      grid-template-columns: 1fr;
    }
    .side {
      position: static;
    }
  }
</style>
