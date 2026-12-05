<script lang="ts">
  import { goto } from '$app/navigation';
  import { api, errorText } from '$lib/api';
  import Button from '$lib/ds/components/Button.svelte';
  import Icon from '$lib/ds/components/Icon.svelte';
  import Sheet from '$lib/ds/components/Sheet.svelte';
  import Skeleton from '$lib/ds/components/Skeleton.svelte';
  import { settings } from '$lib/settings/settings.svelte';
  import Toggle from '$lib/ds/components/Toggle.svelte';
  import ChooseMatchSheet from './ChooseMatchSheet.svelte';
  import StreamList from './StreamList.svelte';
  import { downloadChoices } from './download-streams';
  import { mediaApi } from './index';
  import { audioPreference } from './languages';
  import { bestMatch, continueWith, emptySelection, isPlugin } from './picker';
  import { streamMemory } from './stream-memory.svelte';
  import type { SourceMatch, StreamList as Streams, StreamOption } from './types';

  /**
   * "Where to watch E5": every source's and add-on's streams in one list (StreamList), Stremio-style. Opened by
   * Sources (always) and by Play (Settings › When I press Play: Ask; `autoplay`: a single add-on or source stream
   * plays at once, nothing to pick). On top, one tap away: "Continue with <the source picked last for this title>"
   * and "Play best match" (never a plugin stream while another can play). The pick is remembered per title (provider and quality). Under the list: trailers and links, then the
   * quiet hidden-torrents line (with a link to the setting). Torrent streams (when turned on) carry a "P2P" chip,
   * come after HTTP/debrid streams of the same language fit, and are disabled with the reason ("Needs a VPN") when
   * they can't start.
   *
   * `mode: 'download'` ("Download from…"): the same live list, but only streams a download can fetch (web and
   * debrid, never torrents); picking one calls `ondownload` instead of playing, and "Use for later episodes"
   * remembers its source.
   */
  let {
    open = $bindable(false),
    mediaId,
    episodeId,
    heading,
    category = null,
    autoplay = false,
    onchoose,
    mode = 'play',
    ondownload,
    note = null,
    ondismiss,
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
    onchoose?: (stream: StreamOption | null, picked: boolean) => void;
    mode?: 'play' | 'download';
    /** Download mode: the picked stream, and whether to use its source for the title's later downloads. */
    ondownload?: (stream: StreamOption, remember: boolean) => void;
    /** On top: why the list is here ("Seeder doesn't have this episode", "… couldn't play it"). */
    note?: string | null;
    /** Closed without a pick. */
    ondismiss?: () => void;
  } = $props();

  /** A pick was made since the sheet opened (closing then is not a dismissal). */
  let picked = false;
  let wasOpen = false;
  $effect(() => {
    if (open) {
      wasOpen = true;
      picked = false;
    } else if (wasOpen) {
      wasOpen = false;
      if (!picked) ondismiss?.();
    }
  });

  const downloading = $derived(mode === 'download');
  let rememberSource = $state(true);

  let list = $state<Streams | null>(null);
  let error = $state<string | null>(null);
  /** "Not right? Choose another": the source being re-matched. */
  let rematch = $state<SourceMatch | null>(null);
  let rematchOpen = $state(false);
  /** Bumped after a re-match so the list loads again with the new pick. */
  let reload = $state(0);
  /** Bumped by Retry: the lookup runs again (answers the core remembers come back at once). */
  let attempt = $state(0);
  $effect(() => {
    if (!open) attempt = 0;
  });

  // The list opens at once and fills as each provider answers (`streamsLive`); a provider that times out offers
  // Retry. Opened by Play (`autoplay`), the decision to skip the list waits for every provider.
  $effect(() => {
    if (!open || episodeId == null) return;
    void reload;
    const id = episodeId;
    const auto = autoplay && mode === 'play' && reload === 0;
    const retry = attempt > 0;
    if (!retry) list = null;
    error = null;
    let gone = false;
    mediaApi
      .streamsLive(id, category, audioPreference(settings.value.player), (l) => {
        if (gone) return;
        // A retry keeps what is shown until the new lookup has something.
        if (retry && list && !l.complete && l.streams.length < list.streams.length) return;
        if (l.complete) {
          streamMemory.record(mediaId, id, l.streams);
          // A lone plugin stream is still shown: plugins search by title and can find the wrong video.
          if (auto && !retry && l.streams.length <= 1 && !l.streams.some(isPlugin)) {
            picked = true;
            open = false;
            onchoose?.(l.streams.find((s) => !s.blocked) ?? null, false);
            return;
          }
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
    picked = true;
    open = false;
    if (downloading) {
      ondownload?.(s, rememberSource);
      return;
    }
    await mediaApi.rememberStream(mediaId, s.providerId, s.quality).catch(() => {});
    onchoose?.(s, true);
  }

  function openTorrentSettings() {
    open = false;
    void goto('/settings/player#torrents');
  }

  function chooseAnother(m: SourceMatch) {
    rematch = m;
    rematchOpen = true;
  }

  const forDownload = $derived(list && downloading ? downloadChoices(list) : null);
  const streams = $derived(forDownload?.streams ?? list?.streams ?? []);
  const providers = $derived(forDownload?.providers ?? list?.providers ?? []);
  const remembered = $derived(providers.find((p) => p.remembered)?.id ?? null);
  const best = $derived(list ? bestMatch(streams, emptySelection(), remembered) : null);
  /** "Continue with Seeder": the title's last picked source, when it has a stream here. */
  const again = $derived(list && !downloading ? continueWith(streams, providers) : null);
  const addons = $derived(new Set(streams.map((s) => s.providerId)).size);
</script>

<Sheet bind:open label={heading} width={680}>
  <div class="picker">
    <header>
      <div class="titles">
        <h2 class="t-title3">{heading}</h2>
        {#if list && streams.length}
          <span class="t-2">
            {streams.length}{downloading ? ' downloadable' : ''} stream{streams.length === 1 ? '' : 's'} from {addons}
            source{addons === 1 ? '' : 's'}
          </span>
        {/if}
      </div>
      {#if best && downloading}
        <Button variant="mode" icon="download" onclick={() => void choose(best)}>Download best match</Button>
      {/if}
    </header>

    {#if note}
      <p class="note" role="status"><Icon name="alert" size={15} /><span>{note}</span></p>
    {/if}

    {#if !downloading && (again || best)}
      <div class="quick">
        {#if again}
          <Button variant="mode" size="lg" icon="play" onclick={() => void choose(again)}>
            Continue with {again.providerName}
          </Button>
        {/if}
        {#if best && best.id !== again?.id}
          <Button
            variant={again ? 'secondary' : 'mode'}
            size="lg"
            icon="play"
            onclick={() => void choose(best)}
          >
            Play best match
          </Button>
        {/if}
      </div>
    {/if}

    {#if error}
      <p class="err">{error}</p>
    {:else if !list}
      <div class="rows">
        {#each [0, 1, 2, 3] as i (i)}<Skeleton height="68px" radius="12px" />{/each}
      </div>
      <p class="hint">Asking your sources and add-ons…</p>
    {:else}
      {#if list.matches.length}
        <div class="matches" aria-label="Where AniList's title was found">
          {#each list.matches as m (m.providerId)}
            <p class="match" class:warn={m.fallback || !m.title}>
              <Icon name={m.title ? 'check' : 'search'} size={13} />
              <span class="mtext">
                {#if m.title}<span class="mname">Matched: {m.title} · {m.sourceName}</span>{/if}
                <span class="mnote">{m.note}</span>
              </span>
              <button type="button" class="hint-link" onclick={() => chooseAnother(m)}>
                {m.title ? 'Not right? Choose another' : 'Choose manually'}
              </button>
            </p>
          {/each}
        </div>
      {/if}
      {#if forDownload}
        {#if streams.length || !list.complete}
          {#if streams.length}
            <label class="remember">
              <span>
                <strong>Use for later episodes</strong>
                <span class="t-2">Downloads of this title use the same source without asking.</span>
              </span>
              <Toggle bind:checked={rememberSource} label="Use for later episodes" />
            </label>
          {/if}
          <StreamList
            {streams}
            {providers}
            pending={list.pending}
            onchoose={(s) => void choose(s)}
            onretry={() => attempt++}
          />
        {:else}
          <div class="why">
            <Icon name="alert" size={18} />
            <p>
              {forDownload.reason}
              {#if list.providers.some((p) => p.timedOut)}
                · <button type="button" class="hint-link" onclick={() => attempt++}>Retry</button>
              {/if}
            </p>
          </div>
        {/if}
        {#if streams.length && forDownload.torrents > 0}
          <p class="hint">
            {forDownload.torrents} torrent stream{forDownload.torrents === 1 ? '' : 's'} left out · torrents can't
            be downloaded
          </p>
        {/if}
      {:else if list.streams.length || !list.complete}
        <StreamList
          streams={list.streams}
          providers={list.providers}
          pending={list.pending}
          onchoose={(s) => void choose(s)}
          onretry={() => attempt++}
        />
      {:else}
        <p class="hint">
          {list.providers.some((p) => p.error)
            ? list.providers
                .filter((p) => p.error)
                .map((p) => `${p.name}: ${p.error}`)
                .join(' · ')
            : 'Nothing can play this yet. Install a media source or a Stremio add-on in Sources.'}
          {#if list.providers.some((p) => p.timedOut)}
            · <button type="button" class="hint-link" onclick={() => attempt++}>Retry</button>
          {/if}
        </p>
      {/if}
      {#if list.links.length && !downloading}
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
      {#if list.hiddenTorrents > 0 && !downloading}
        <p class="hint">
          {list.hiddenTorrents} torrent stream{list.hiddenTorrents === 1 ? '' : 's'} hidden ·
          <button type="button" class="hint-link" onclick={openTorrentSettings}>Torrent streaming</button>
        </p>
      {/if}
    {/if}
  </div>
</Sheet>

<ChooseMatchSheet bind:open={rematchOpen} {mediaId} match={rematch} onchosen={() => reload++} />

<style>
  .matches {
    display: flex;
    flex-direction: column;
    gap: 4px;
  }
  .match {
    display: flex;
    align-items: center;
    gap: 8px;
    margin: 0;
    font-size: 12.5px;
    color: var(--color-text-2);
  }
  .match.warn {
    color: var(--color-warning, #d97706);
  }
  .mtext {
    display: flex;
    flex-wrap: wrap;
    gap: 0 8px;
    flex: 1;
    min-width: 0;
  }
  .mname {
    font-weight: 600;
    color: var(--color-text);
  }
  .mnote {
    color: inherit;
  }
  .picker {
    display: flex;
    flex-direction: column;
    gap: 14px;
  }
  .quick {
    display: flex;
    flex-wrap: wrap;
    gap: 10px;
  }
  .quick > :global(*) {
    flex: 1 1 220px;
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
  .note {
    display: flex;
    align-items: center;
    gap: 8px;
    margin: 0;
    padding: 9px 12px;
    border-radius: 12px;
    background: var(--color-fill);
    font-size: 13.5px;
    color: var(--color-text-2);
  }
  .remember {
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: 16px;
    padding: 10px 14px;
    border-radius: 12px;
    background: var(--color-fill);
    font-size: 13px;
  }
  .remember > span {
    display: flex;
    flex-direction: column;
    gap: 2px;
  }
  .why {
    display: flex;
    gap: 12px;
    align-items: flex-start;
    padding: 14px 16px;
    border-radius: 12px;
    background: color-mix(in srgb, var(--color-warning, #ff9f0a) 12%, transparent);
    color: var(--color-text);
    font-size: 13.5px;
    line-height: 1.45;
  }
  .why :global(svg) {
    flex: none;
    margin-top: 1px;
    color: var(--color-warning, #ff9f0a);
  }
  .why p {
    margin: 0;
  }
</style>
