<script lang="ts">
  import { page } from '$app/state';
  import { errorText } from '$lib/api';
  import Button from '$lib/ds/components/Button.svelte';
  import Group from '$lib/ds/components/Group.svelte';
  import ListRow from '$lib/ds/components/ListRow.svelte';
  import { ui } from '$lib/stores/ui.svelte';
  import TrackerLogin from './TrackerLogin.svelte';
  import TrackerImport from './TrackerImport.svelte';
  import TrackerMark from './TrackerMark.svelte';
  import { trackingApi } from './index';
  import type { TrackerInfo } from './types';

  /**
   * Settings › Tracking: accounts by what they track (log in right here, no setup), "Track your library", and the
   * optional TMDB key for Discover. `?login=<tracker>` opens that login straight away (from a title's sheet).
   */
  let accounts = $state<TrackerInfo[]>([]);
  let login = $state<TrackerInfo | null>(null);
  let tmdbSet = $state(false);
  let tmdbKey = $state('');
  let importing = $state<string | null>(null);
  let importOpen = $state(false);

  const load = async () => {
    accounts = await trackingApi.accounts();
    tmdbSet = await trackingApi.tmdbKeySet();
  };

  $effect(() => {
    void load();
    const offs = [trackingApi.onChanged(() => void load()), trackingApi.onLogin(() => void load())];
    return () => offs.forEach((o) => void o.then((f) => f()));
  });

  // Opened from a title's tracking sheet: start that login once the accounts are known.
  let autoStarted = false;
  $effect(() => {
    const want = page.url.searchParams.get('login');
    const t = accounts.find((a) => a.tracker === want);
    if (!t || autoStarted || t.loggedIn) return;
    autoStarted = true;
    void begin(t);
  });

  function begin(t: TrackerInfo) {
    login = t;
  }

  async function importLibrary(t: TrackerInfo) {
    importing = t.tracker;
    try {
      const r = await trackingApi.importLibrary(t.tracker);
      ui.toast({
        title: r.matched
          ? `Linked ${r.matched} titles to ${t.name}`
          : `No library titles matched on ${t.name}`,
        detail: r.unmatched.length ? `${r.unmatched.length} need a manual match from their page` : undefined,
        icon: 'list-checks',
      });
    } catch (e) {
      ui.toast({ title: "Couldn't read your list", detail: errorText(e), tone: 'danger', icon: 'alert' });
    } finally {
      importing = null;
    }
  }

  const kindsLine = (t: TrackerInfo) =>
    [
      t.kinds.includes('manga') ? 'Manga' : null,
      t.kinds.includes('anime') ? 'Anime' : null,
      t.kinds.includes('tv') ? 'Movies & TV' : null,
    ]
      .filter(Boolean)
      .join(' · ');
  const groups = $derived([
    {
      header: 'Manga & anime',
      footer:
        'Reading and watching move these forward, never back. Kitsu and MangaUpdates ask for your password once.',
      list: accounts.filter((a) => !a.kinds.includes('tv')),
    },
    {
      header: 'Movies & TV',
      footer: 'Episodes and movies you finish here are marked watched. Logins stay in the system keychain.',
      list: accounts.filter((a) => a.kinds.includes('tv')),
    },
  ]);
</script>

{#each groups as g (g.header)}
  {#if g.list.length}
    <Group header={g.header} footer={g.footer}>
      {#each g.list as t (t.tracker)}
        <ListRow
          title={t.name}
          subtitle={t.loggedIn
            ? undefined
            : t.configured
              ? kindsLine(t)
              : 'Needs a client id (see the README)'}
        >
          {#snippet leading()}<TrackerMark
              tracker={t.tracker}
              short={t.short}
              color={t.color}
              size={32}
            />{/snippet}
          {#snippet trailing()}
            {#if t.loggedIn}
              <span class="who"><span class="on"></span>{t.username ?? 'Logged in'}</span>
              <Button size="sm" variant="ghost" onclick={() => void trackingApi.logout(t.tracker)}>
                Log out
              </Button>
            {:else}
              <Button size="sm" variant="mode" disabled={!t.configured} onclick={() => begin(t)}>
                Log in
              </Button>
            {/if}
          {/snippet}
        </ListRow>
      {/each}
    </Group>
  {/if}
{/each}

{#if accounts.some((a) => a.loggedIn)}
  <Group
    header="Import from trackers"
    footer="Adds the titles on your lists that aren't in your library yet, into their status with your progress marked: manga from the first of your sources that has them. Titles already in your library are only linked; nothing is removed."
  >
    <ListRow title="Import from trackers" subtitle="Preview your lists, then pick what to add">
      {#snippet trailing()}
        <Button size="sm" variant="secondary" onclick={() => (importOpen = true)}>Import…</Button>
      {/snippet}
    </ListRow>
  </Group>

  <Group
    header="Track your library"
    footer="Links titles in your library to the matching entries on your list. Only confident matches link; the rest you can match from their page."
  >
    {#each accounts.filter((a) => a.loggedIn) as t (t.tracker)}
      <ListRow title="Match with {t.name}" subtitle={kindsLine(t)}>
        {#snippet leading()}<TrackerMark
            tracker={t.tracker}
            short={t.short}
            color={t.color}
            size={32}
          />{/snippet}
        {#snippet trailing()}
          <Button
            size="sm"
            variant="secondary"
            disabled={importing !== null}
            onclick={() => importLibrary(t)}
          >
            {importing === t.tracker ? 'Matching…' : 'Match'}
          </Button>
        {/snippet}
      </ListRow>
    {/each}
  </Group>
{/if}

<Group
  header="Discover"
  footer="Optional. Your own TMDB API key (v3) adds TMDB lists to Movies & TV Discover, and lets plugins (Sources › Plugins) find titles that have no TMDB id. Data from TMDB; this product uses the TMDB API but is not endorsed or certified by TMDB."
>
  <ListRow title="TMDB API key" subtitle={tmdbSet ? 'Saved in the keychain' : 'Not set'}>
    {#snippet trailing()}
      {#if tmdbSet}
        <Button size="sm" variant="ghost" onclick={() => void trackingApi.setTmdbKey(null).then(load)}>
          Remove
        </Button>
      {:else}
        <input class="key" placeholder="Paste key" bind:value={tmdbKey} />
        <Button
          size="sm"
          variant="secondary"
          disabled={!tmdbKey.trim()}
          onclick={() => void trackingApi.setTmdbKey(tmdbKey.trim()).then(() => ((tmdbKey = ''), load()))}
        >
          Save
        </Button>
      {/if}
    {/snippet}
  </ListRow>
</Group>

<TrackerImport bind:open={importOpen} />
<TrackerLogin tracker={login} onclose={() => (login = null)} onloggedin={() => void load()} />

<style>
  .key {
    height: 32px;
    width: 180px;
    padding: 0 10px;
    border: none;
    border-radius: var(--radius-sm);
    background: var(--color-fill);
    color: var(--color-text);
    font: inherit;
    font-size: 13px;
  }
  .who {
    display: inline-flex;
    align-items: center;
    gap: 6px;
    margin-right: 4px;
    font-size: 13px;
    color: var(--color-text-2);
  }
  .on {
    width: 7px;
    height: 7px;
    border-radius: 50%;
    background: var(--color-success);
  }
</style>
