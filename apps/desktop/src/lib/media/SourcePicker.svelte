<script lang="ts">
  import { goto } from '$app/navigation';
  import { api, errorText } from '$lib/api';
  import Button from '$lib/ds/components/Button.svelte';
  import Icon from '$lib/ds/components/Icon.svelte';
  import Sheet from '$lib/ds/components/Sheet.svelte';
  import Skeleton from '$lib/ds/components/Skeleton.svelte';
  import { settings } from '$lib/settings/settings.svelte';
  import StreamList from './StreamList.svelte';
  import { mediaApi } from './index';
  import { audioPreference } from './languages';
  import { streamMemory } from './stream-memory.svelte';
  import { bestOf } from './streams';
  import type { StreamList as Streams, StreamOption } from './types';

  /**
   * "Where to watch E5": every source's and add-on's streams in one list (StreamList), Stremio-style. Opened by
   * Sources (always) and by Play when there is a choice (`autoplay`: a single stream plays at once, nothing to
   * pick). The pick is remembered per title (provider and quality). Under the list: trailers and links, then the
   * quiet hidden-torrents line (with a link to the setting). Torrent streams (when turned on) carry a "P2P" chip,
   * come after HTTP/debrid streams of the same language fit, and are disabled with the reason ("Needs a VPN") when
   * they can't start.
   */
  let {
    open = $bindable(false),
    mediaId,
    episodeId,
    heading,
    category = null,
    autoplay = false,
    onchoose,
  }: {
    open?: boolean;
    mediaId: number;
    episodeId: number | null;
    /** "Where to watch E5", "Where to watch Sintel". */
    heading: string;
    category?: 'sub' | 'dub' | null;
    /** Opened by Play: one stream (or none to choose between) plays without showing the list. */
    autoplay?: boolean;
    /** `null`: play whatever Play picks (nothing listed, or the core decides). */
    /** `picked`: chosen from the list (not played at once because there was nothing to choose). */
    onchoose: (stream: StreamOption | null, picked: boolean) => void;
  } = $props();

  let list = $state<Streams | null>(null);
  let error = $state<string | null>(null);

  $effect(() => {
    if (!open || episodeId == null) return;
    const id = episodeId;
    const auto = autoplay;
    list = null;
    error = null;
    let gone = false;
    mediaApi
      .streams(id, category, audioPreference(settings.value.player))
      .then((l) => {
        if (gone) return;
        streamMemory.record(mediaId, id, l.streams);
        if (auto && l.streams.length <= 1) {
          open = false;
          onchoose(l.streams.find((s) => !s.blocked) ?? null, false);
          return;
        }
        list = l;
      })
      .catch((e) => !gone && (error = errorText(e)));
    return () => {
      gone = true;
    };
  });

  async function choose(s: StreamOption) {
    if (s.blocked) return;
    open = false;
    await mediaApi.rememberStream(mediaId, s.providerId, s.quality).catch(() => {});
    onchoose(s, true);
  }

  function openTorrentSettings() {
    open = false;
    void goto('/settings/player#torrents');
  }

  const best = $derived(list ? bestOf(list.streams) : null);
  const addons = $derived(list ? new Set(list.streams.map((s) => s.providerId)).size : 0);
</script>

<Sheet bind:open label={heading} width={680}>
  <div class="picker">
    <header>
      <div class="titles">
        <h2 class="t-title3">{heading}</h2>
        {#if list}
          <span class="t-2">
            {list.streams.length} stream{list.streams.length === 1 ? '' : 's'} from {addons} source{addons ===
            1
              ? ''
              : 's'}
          </span>
        {/if}
      </div>
      {#if best}
        <Button variant="mode" icon="play" onclick={() => void choose(best)}>Play best match</Button>
      {/if}
    </header>

    {#if error}
      <p class="err">{error}</p>
    {:else if !list}
      <div class="rows">
        {#each [0, 1, 2, 3] as i (i)}<Skeleton height="68px" radius="12px" />{/each}
      </div>
      <p class="hint">Asking your sources and add-ons…</p>
    {:else}
      {#if list.streams.length}
        <StreamList streams={list.streams} providers={list.providers} onchoose={(s) => void choose(s)} />
      {:else}
        <p class="hint">
          {list.providers.some((p) => p.error)
            ? list.providers
                .filter((p) => p.error)
                .map((p) => `${p.name}: ${p.error}`)
                .join(' · ')
            : 'Nothing can play this yet. Install a media source or a Stremio add-on in Sources.'}
        </p>
      {/if}
      {#if list.links.length}
        <h3 class="t-overline">Trailers and links</h3>
        <div class="rows">
          {#each list.links as l (l.url)}
            <button type="button" class="link" onclick={() => void api.openExternal(l.url)}>
              <Icon name="external" size={15} />
              <span class="name">{l.label}</span>
            </button>
          {/each}
        </div>
      {/if}
      {#if list.hiddenTorrents > 0}
        <p class="hint">
          {list.hiddenTorrents} torrent stream{list.hiddenTorrents === 1 ? '' : 's'} hidden ·
          <button type="button" class="hint-link" onclick={openTorrentSettings}>Torrent streaming</button>
        </p>
      {/if}
    {/if}
  </div>
</Sheet>

<style>
  .picker {
    display: flex;
    flex-direction: column;
    gap: 14px;
  }
  header {
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: 12px;
  }
  .titles {
    display: flex;
    flex-direction: column;
    min-width: 0;
  }
  .rows {
    display: flex;
    flex-direction: column;
    gap: 6px;
  }
  .link {
    display: flex;
    align-items: center;
    gap: 12px;
    min-height: 42px;
    padding: 8px 12px;
    border: none;
    border-radius: 12px;
    background: var(--color-card);
    box-shadow: 0 0 0 0.5px var(--color-hairline);
    text-align: left;
    color: var(--color-text);
  }
  .link:hover {
    background: var(--color-hover);
  }
  .name {
    font-weight: 600;
    font-size: 14px;
  }
  .hint-link {
    border: none;
    background: none;
    padding: 0;
    font: inherit;
    color: var(--mode-accent);
    cursor: pointer;
  }
  .hint-link:hover {
    text-decoration: underline;
  }
  .hint {
    font-size: 12.5px;
    color: var(--color-text-3);
    text-align: center;
  }
  .err {
    color: var(--color-danger, #ff3b30);
  }
</style>
