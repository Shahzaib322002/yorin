<script lang="ts">
  import { goto } from '$app/navigation';
  import { errorText } from '$lib/api';
  import Button from '$lib/ds/components/Button.svelte';
  import Icon from '$lib/ds/components/Icon.svelte';
  import IconButton from '$lib/ds/components/IconButton.svelte';
  import Poster from '$lib/ds/components/Poster.svelte';
  import SearchField from '$lib/ds/components/SearchField.svelte';
  import Sheet from '$lib/ds/components/Sheet.svelte';
  import { ui } from '$lib/stores/ui.svelte';
  import TrackerMark from './TrackerMark.svelte';
  import {
    clampProgress,
    dateMs,
    dateValue,
    keepsDates,
    kindNoun,
    orList,
    progressMain,
    statusIcon,
    stepProgress,
    unitFor,
  } from './display';
  import { trackingApi } from './index';
  import type {
    Owner,
    SearchHit,
    TitleTracking,
    TrackEntry,
    TrackerId,
    TrackerInfo,
    TrackLink,
  } from './types';

  /**
   * The tracking sheet, as simple as the iOS one: a card per tracker for this kind of title. Linked: a status picker,
   * a big progress stepper, the score and (where the tracker keeps them) dates; every change goes out at once. Not
   * linked: find the title. Logged out: log in right from here.
   */
  let {
    open = $bindable(false),
    owner,
    localId,
    tracking = $bindable(),
  }: { open?: boolean; owner: Owner; localId: number; tracking: TitleTracking | null } = $props();

  let searchFor = $state<TrackerId | null>(null);
  let query = $state('');
  let hits = $state<SearchHit[]>([]);
  let searching = $state(false);
  let busy = $state<TrackerId | null>(null);
  let removing = $state<TrackerId | null>(null);

  const kind = $derived(tracking?.kind ?? 'manga');
  const isMovie = $derived(kind === 'movie');
  const linkOf = (t: TrackerId) => tracking?.links.find((l) => l.tracker === t) ?? null;
  const anyLoggedIn = $derived(tracking?.trackers.some((t) => t.loggedIn) ?? false);

  async function run(t: TrackerId, f: () => Promise<TitleTracking>) {
    busy = t;
    try {
      tracking = await f();
    } catch (e) {
      ui.toast({
        title: `${nameOf(t)} didn't take the change`,
        detail: errorText(e),
        tone: 'danger',
        icon: 'alert',
      });
    } finally {
      busy = null;
    }
  }
  const nameOf = (t: TrackerId) => tracking?.trackers.find((x) => x.tracker === t)?.name ?? t;

  function change(l: TrackLink, patch: Partial<TrackEntry>) {
    const entry = { ...$state.snapshot(l.entry), ...patch } as TrackEntry;
    void run(l.tracker, () => trackingApi.update(owner, localId, entry));
  }

  async function find(t: TrackerId, q = query) {
    searchFor = t;
    query = q;
    searching = true;
    hits = [];
    try {
      hits = await trackingApi.search(t, kind, q);
    } catch (e) {
      ui.toast({ title: 'Search failed', detail: errorText(e), tone: 'danger', icon: 'alert' });
    } finally {
      searching = false;
    }
  }

  function bind(t: TrackerId, hit: SearchHit) {
    searchFor = null;
    void run(t, () => trackingApi.bind(owner, localId, t, $state.snapshot(hit) as SearchHit));
  }

  function remove(t: TrackerId, remote: boolean) {
    removing = null;
    void run(t, () => trackingApi.unbind(owner, localId, t, remote));
  }

  function logIn(t: TrackerInfo) {
    open = false;
    void goto(`/settings/tracking?login=${t.tracker}`);
  }

  /** Typed progress: committed on Enter or when the field loses focus. */
  function commitTyped(l: TrackLink, el: HTMLInputElement) {
    const n = clampProgress(l, Number(el.value));
    if (n !== l.entry.progress) change(l, { progress: n });
    else el.value = String(l.entry.progress);
  }

  const hitLine = (h: SearchHit) =>
    [h.format, h.year, h.total ? `${h.total} ${kind === 'manga' ? 'ch' : 'eps'}` : null]
      .filter(Boolean)
      .join(' · ');
</script>

<Sheet bind:open label="Tracking" width={600}>
  <header class="head">
    <div>
      <h2 class="t-title3">Tracking</h2>
      {#if tracking}<p class="t-footnote t-2 clamp-1">{tracking.title}</p>{/if}
    </div>
    <IconButton icon="close" label="Close" size="sm" variant="filled" onclick={() => (open = false)} />
  </header>

  {#if tracking && !anyLoggedIn}
    <section class="empty">
      <div class="stack" aria-hidden="true">
        {#each tracking.trackers as t (t.tracker)}<TrackerMark
            tracker={t.tracker}
            short={t.short}
            color={t.color}
            size={40}
          />{/each}
      </div>
      <h3>Track this {kindNoun(kind)}</h3>
      <p class="t-2">
        Log in to {orList(tracking.trackers.map((t) => t.name))} and your progress here moves your list forward
        by itself.
      </p>
      <div class="logins">
        {#each tracking.trackers as t (t.tracker)}
          <Button variant="secondary" onclick={() => logIn(t)} disabled={!t.configured}>
            Log in to {t.name}
          </Button>
        {/each}
      </div>
    </section>
  {:else if tracking}
    <div class="cards">
      {#each tracking.trackers as t (t.tracker)}
        {@const l = linkOf(t.tracker)}
        <section class="card" class:busy={busy === t.tracker} style:--tk={t.color}>
          <div class="top">
            <TrackerMark tracker={t.tracker} short={t.short} color={t.color} size={30} />
            <div class="who">
              <strong>{t.name}</strong>
              {#if l?.entry.title}
                <a class="t-footnote t-2 clamp-1" href={l.entry.remoteUrl} target="_blank" rel="noreferrer">
                  {l.entry.title}<Icon name="external" size={11} />
                </a>
              {:else}
                <span class="t-footnote t-2">
                  {#if !t.loggedIn}Not logged in{:else}Not tracked yet{/if}
                </span>
              {/if}
            </div>
            {#if l}
              {#if l.state === 'queued'}
                <span class="pill wait" title={l.error ?? 'Waiting to sync'}>
                  <Icon name="clock" size={12} /> Waiting
                </span>
              {:else if l.state === 'failed'}
                <span class="pill bad"><Icon name="alert" size={12} /> Not synced</span>
              {:else}
                <span class="pill ok"><Icon name="check" size={12} stroke={2.6} /> Synced</span>
              {/if}
            {/if}
          </div>

          {#if !t.loggedIn}
            <div class="row">
              <Button
                size="sm"
                variant="secondary"
                icon="user"
                onclick={() => logIn(t)}
                disabled={!t.configured}
              >
                Log in to {t.name}
              </Button>
            </div>
          {:else if l}
            {#if l.state === 'failed'}
              <div class="banner">
                <Icon name="alert" size={15} />
                <span>{l.error ?? 'The last change did not reach ' + t.name}</span>
                {#if l.failure === 'login'}
                  <Button size="sm" onclick={() => logIn(t)}>Log in again</Button>
                {:else}
                  <Button
                    size="sm"
                    icon="retry"
                    onclick={() => run(t.tracker, () => trackingApi.retry(owner, localId, t.tracker))}
                  >
                    Retry
                  </Button>
                {/if}
              </div>
            {/if}

            <div class="label">Status</div>
            <div class="statuses" role="radiogroup" aria-label="Status on {t.name}">
              {#each l.statuses as s (s.value)}
                <button
                  type="button"
                  role="radio"
                  aria-checked={l.entry.status === s.value}
                  class="status"
                  class:on={l.entry.status === s.value}
                  onclick={() => l.entry.status !== s.value && change(l, { status: s.value })}
                >
                  <Icon name={statusIcon(s.label)} size={14} stroke={2} />
                  {s.label}
                </button>
              {/each}
            </div>

            <div class="grid">
              <div>
                <div class="label">{isMovie ? 'Watched' : 'Progress'}</div>
                {#if isMovie}
                  <button
                    type="button"
                    class="watched"
                    class:on={l.entry.progress >= 1}
                    onclick={() =>
                      change(
                        l,
                        l.entry.progress >= 1
                          ? { progress: 0, status: 5, finishDate: 0 }
                          : { progress: 1, total: 1, status: 2, finishDate: Date.now() },
                      )}
                  >
                    <Icon name={l.entry.progress >= 1 ? 'check-circle' : 'eye'} size={18} stroke={2} />
                    {l.entry.progress >= 1 ? 'Watched' : 'Mark as watched'}
                  </button>
                {:else}
                  <div class="stepper">
                    <button
                      type="button"
                      class="step"
                      aria-label="One less"
                      disabled={l.entry.progress <= 0}
                      onclick={() => change(l, { progress: stepProgress(kind, l, -1) })}
                    >
                      <Icon name="minus" size={18} stroke={2.2} />
                    </button>
                    <div class="count">
                      {#if kind === 'tv'}
                        <span class="big tabular">{progressMain(kind, l.entry.progress)}</span>
                      {:else}
                        <span class="big tabular">
                          <input
                            class="num tabular"
                            type="number"
                            min="0"
                            max={l.entry.total || undefined}
                            value={l.entry.progress}
                            aria-label="{unitFor(kind)} on {t.name}"
                            onkeydown={(e) => e.key === 'Enter' && e.currentTarget.blur()}
                            onblur={(e) => commitTyped(l, e.currentTarget)}
                          />{#if l.entry.total > 0}<span class="of">/ {l.entry.total}</span>{/if}
                        </span>
                      {/if}
                      <span class="unit">{kind === 'tv' ? 'season · episode' : unitFor(kind)}</span>
                    </div>
                    <button
                      type="button"
                      class="step"
                      aria-label="One more"
                      disabled={l.entry.total > 0 && kind !== 'tv' && l.entry.progress >= l.entry.total}
                      onclick={() => change(l, { progress: stepProgress(kind, l, 1) })}
                    >
                      <Icon name="plus" size={18} stroke={2.2} />
                    </button>
                  </div>
                {/if}
              </div>
              <div>
                <div class="label">Score</div>
                {#if l.scores.length <= 11}
                  <div class="scores" role="radiogroup" aria-label="Score on {t.name}">
                    {#each l.scores as s (s.value)}
                      <button
                        type="button"
                        role="radio"
                        aria-checked={l.entry.score === s.value}
                        class="score tabular"
                        class:on={l.entry.score === s.value}
                        class:none={s.value === 0}
                        title={s.value === 0 ? 'No score' : s.label}
                        onclick={() => l.entry.score !== s.value && change(l, { score: s.value })}
                      >
                        {s.value === 0 ? '–' : s.label}
                      </button>
                    {/each}
                  </div>
                {:else}
                  <label class="select">
                    <Icon name="star" size={15} />
                    <select
                      value={l.entry.score}
                      aria-label="Score on {t.name}"
                      onchange={(e) => change(l, { score: Number(e.currentTarget.value) })}
                    >
                      {#each l.scores as s (s.value)}<option value={s.value}>
                          {s.value === 0 ? 'No score' : s.label}
                        </option>{/each}
                    </select>
                    <Icon name="chevron-down" size={14} />
                  </label>
                {/if}
              </div>
            </div>

            {#if keepsDates(t.tracker) && !isMovie}
              <div class="dates">
                {#each [{ key: 'startDate', label: 'Started' }, { key: 'finishDate', label: 'Finished' }] as const as d (d.key)}
                  <label class="date">
                    <span>{d.label}</span>
                    <input
                      type="date"
                      value={dateValue(l.entry[d.key])}
                      onchange={(e) => change(l, { [d.key]: dateMs(e.currentTarget.value) })}
                    />
                  </label>
                {/each}
              </div>
            {/if}

            <div class="foot">
              {#if removing === t.tracker}
                <span class="t-footnote t-2 grow">Stop tracking on {t.name}?</span>
                <Button size="sm" variant="ghost" onclick={() => (removing = null)}>Cancel</Button>
                <Button size="sm" variant="secondary" onclick={() => remove(t.tracker, false)}>
                  Here only
                </Button>
                <Button size="sm" variant="danger" onclick={() => remove(t.tracker, true)}>
                  Also on {t.name}
                </Button>
              {:else}
                {#if l.entry.remoteUrl}
                  <a class="t-footnote open" href={l.entry.remoteUrl} target="_blank" rel="noreferrer">
                    Open on {t.name}
                    <Icon name="external" size={12} />
                  </a>
                {/if}
                <span class="grow"></span>
                <Button size="sm" variant="ghost" onclick={() => (removing = t.tracker)}>
                  Stop tracking
                </Button>
              {/if}
            </div>
          {:else if searchFor === t.tracker}
            <div class="search">
              <SearchField
                bind:value={query}
                placeholder="Search {t.name}"
                onkeydown={(e: KeyboardEvent) => e.key === 'Enter' && find(t.tracker)}
              />
              <Button size="sm" variant="ghost" onclick={() => (searchFor = null)}>Cancel</Button>
            </div>
            <div class="hits">
              {#if searching}
                {#each [0, 1, 2] as i (i)}<div class="hit ghost">
                    <span class="hc"></span><span class="hl"></span>
                  </div>{/each}
              {:else}
                {#each hits.slice(0, 8) as h (h.remoteId)}
                  <button type="button" class="hit" onclick={() => bind(t.tracker, h)}>
                    <span class="hc"><Poster src={h.coverUrl} title={h.title} {kind} rounded={false} /></span>
                    <span class="ht">
                      <strong class="clamp-1">{h.title}</strong>
                      <span class="t-footnote t-2">{hitLine(h)}</span>
                    </span>
                    <span class="add"><Icon name="plus" size={16} stroke={2.2} /></span>
                  </button>
                {:else}
                  <p class="t-footnote t-2 nothing">Nothing found on {t.name}. Try another title.</p>
                {/each}
              {/if}
            </div>
          {:else}
            <div class="row">
              <Button
                size="sm"
                variant="secondary"
                icon="search"
                onclick={() => find(t.tracker, tracking?.title ?? '')}
              >
                Find on {t.name}
              </Button>
            </div>
          {/if}
        </section>
      {/each}
    </div>
  {/if}
</Sheet>

<style>
  .head {
    display: flex;
    align-items: flex-start;
    justify-content: space-between;
    gap: 12px;
    margin-bottom: 16px;
  }
  .head h2 {
    margin: 0;
  }
  .head p {
    margin: 2px 0 0;
  }
  .cards {
    display: flex;
    flex-direction: column;
    gap: 12px;
  }
  .card {
    display: flex;
    flex-direction: column;
    gap: 10px;
    padding: 14px 16px 12px;
    border-radius: 16px;
    background: var(--color-card);
    box-shadow: 0 0 0 0.5px var(--color-separator);
    transition: opacity 160ms;
  }
  .card.busy {
    opacity: 0.6;
    pointer-events: none;
  }
  .top {
    display: flex;
    align-items: center;
    gap: 12px;
  }
  .who {
    display: flex;
    flex-direction: column;
    flex: 1;
    min-width: 0;
  }
  .who strong {
    font-size: 15px;
  }
  .who a {
    display: inline-flex;
    align-items: center;
    gap: 4px;
    color: var(--color-text-2);
    text-decoration: none;
  }
  .who a:hover {
    color: var(--color-text);
  }
  .pill {
    display: inline-flex;
    align-items: center;
    gap: 4px;
    height: 22px;
    padding: 0 8px;
    border-radius: 11px;
    font-size: 11.5px;
    font-weight: 600;
    white-space: nowrap;
  }
  .pill.ok {
    color: var(--color-success);
    background: color-mix(in srgb, var(--color-success) 13%, transparent);
  }
  .pill.wait {
    color: var(--color-warning);
    background: color-mix(in srgb, var(--color-warning) 14%, transparent);
  }
  .pill.bad {
    color: var(--color-danger);
    background: color-mix(in srgb, var(--color-danger) 13%, transparent);
  }
  .banner {
    display: flex;
    align-items: center;
    gap: 10px;
    padding: 8px 8px 8px 12px;
    border-radius: 12px;
    color: var(--color-danger);
    background: color-mix(in srgb, var(--color-danger) 10%, transparent);
    font-size: 13px;
  }
  .banner span {
    flex: 1;
    min-width: 0;
    color: var(--color-text);
  }
  .label {
    margin: 2px 0 6px;
    font-size: 11.5px;
    font-weight: 700;
    letter-spacing: 0.04em;
    text-transform: uppercase;
    color: var(--color-text-3);
  }
  .statuses {
    display: flex;
    flex-wrap: wrap;
    gap: 6px;
  }
  .status {
    display: inline-flex;
    align-items: center;
    gap: 6px;
    height: 32px;
    padding: 0 12px;
    border: none;
    border-radius: 16px;
    background: var(--color-fill);
    color: var(--color-text);
    font: inherit;
    font-size: 13px;
    font-weight: 600;
    cursor: pointer;
    transition:
      background 140ms,
      color 140ms;
  }
  .status:hover {
    background: var(--color-fill-2);
  }
  .status.on {
    background: var(--mode-accent);
    color: var(--mode-on, #fff);
  }
  .grid {
    display: grid;
    grid-template-columns: minmax(0, 1fr) minmax(0, 1fr);
    gap: 16px;
    margin-top: 4px;
  }
  .stepper {
    display: flex;
    align-items: center;
    gap: 8px;
    height: 64px;
    padding: 0 8px;
    border-radius: 14px;
    background: var(--color-fill);
  }
  .step {
    display: grid;
    place-items: center;
    flex: none;
    width: 44px;
    height: 44px;
    border: none;
    border-radius: 12px;
    background: var(--color-card);
    color: var(--color-text);
    box-shadow: 0 0 0 0.5px var(--color-separator);
    cursor: pointer;
    transition: transform 120ms var(--ease-spring);
  }
  .step:hover:not(:disabled) {
    background: var(--mode-accent);
    color: var(--mode-on, #fff);
  }
  .step:active:not(:disabled) {
    transform: scale(0.94);
  }
  .step:disabled {
    opacity: 0.35;
    cursor: default;
  }
  .count {
    flex: 1;
    min-width: 0;
    display: flex;
    flex-direction: column;
    align-items: center;
    line-height: 1.1;
  }
  .big {
    display: inline-flex;
    align-items: baseline;
    gap: 4px;
    font-size: 26px;
    font-weight: 800;
    letter-spacing: -0.02em;
  }
  .num {
    width: 3.2ch;
    min-width: 2ch;
    border: none;
    border-radius: 6px;
    background: none;
    color: inherit;
    font: inherit;
    text-align: right;
    field-sizing: content;
    -moz-appearance: textfield;
    appearance: textfield;
  }
  .num::-webkit-inner-spin-button,
  .num::-webkit-outer-spin-button {
    -webkit-appearance: none;
    margin: 0;
  }
  .num:focus {
    outline: 2px solid var(--mode-accent);
    outline-offset: 2px;
  }
  .of {
    font-size: 16px;
    font-weight: 600;
    color: var(--color-text-2);
  }
  .unit {
    font-size: 11.5px;
    color: var(--color-text-2);
  }
  .watched {
    display: flex;
    align-items: center;
    justify-content: center;
    gap: 8px;
    width: 100%;
    height: 64px;
    border: none;
    border-radius: 14px;
    background: var(--color-fill);
    color: var(--color-text);
    font: inherit;
    font-size: 15px;
    font-weight: 700;
    cursor: pointer;
  }
  .watched.on {
    background: var(--mode-accent);
    color: var(--mode-on, #fff);
  }
  .scores {
    display: grid;
    grid-template-columns: repeat(6, minmax(0, 1fr));
    gap: 4px;
  }
  .score {
    height: 30px;
    border: none;
    border-radius: 9px;
    background: var(--color-fill);
    color: var(--color-text);
    font: inherit;
    font-size: 13px;
    font-weight: 700;
    cursor: pointer;
  }
  .score:hover {
    background: var(--color-fill-2);
  }
  .score.none {
    color: var(--color-text-3);
  }
  .score.on {
    background: var(--mode-accent);
    color: var(--mode-on, #fff);
  }
  .select {
    position: relative;
    display: flex;
    align-items: center;
    gap: 8px;
    height: 64px;
    padding: 0 14px;
    border-radius: 14px;
    background: var(--color-fill);
    color: var(--color-text-2);
  }
  .select select {
    flex: 1;
    min-width: 0;
    height: 100%;
    border: none;
    background: none;
    color: var(--color-text);
    font: inherit;
    font-size: 18px;
    font-weight: 700;
    appearance: none;
    cursor: pointer;
  }
  .dates {
    display: grid;
    grid-template-columns: 1fr 1fr;
    gap: 16px;
  }
  .date {
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: 8px;
    height: 38px;
    padding: 0 6px 0 12px;
    border-radius: 11px;
    background: var(--color-fill);
    font-size: 13px;
    font-weight: 600;
    color: var(--color-text-2);
  }
  .date input {
    border: none;
    background: none;
    color: var(--color-text);
    font: inherit;
    font-weight: 600;
    min-width: 0;
  }
  .foot {
    display: flex;
    align-items: center;
    flex-wrap: wrap;
    gap: 8px;
    margin-top: 2px;
    padding-top: 10px;
    border-top: 0.5px solid var(--color-separator);
  }
  .open {
    display: inline-flex;
    align-items: center;
    gap: 4px;
    color: var(--color-text-2);
    text-decoration: none;
  }
  .open:hover {
    color: var(--color-text);
  }
  .grow {
    flex: 1;
  }
  .row {
    display: flex;
    gap: 8px;
  }
  .search {
    display: flex;
    gap: 8px;
    align-items: center;
  }
  .search :global(:first-child) {
    flex: 1;
  }
  .hits {
    display: flex;
    flex-direction: column;
    gap: 2px;
  }
  .hit {
    display: flex;
    align-items: center;
    gap: 12px;
    padding: 6px;
    border: none;
    border-radius: 10px;
    background: none;
    color: inherit;
    text-align: left;
    cursor: pointer;
  }
  .hit:hover {
    background: var(--color-hover);
  }
  .hc {
    width: 36px;
    flex: none;
    border-radius: 6px;
    overflow: hidden;
    aspect-ratio: 2 / 3;
    background: var(--color-fill);
  }
  .hl {
    height: 12px;
    width: 50%;
    border-radius: 6px;
    background: var(--color-fill);
  }
  .ht {
    flex: 1;
    display: flex;
    flex-direction: column;
    min-width: 0;
  }
  .add {
    color: var(--color-text-3);
  }
  .hit:hover .add {
    color: var(--mode-accent);
  }
  .nothing {
    margin: 4px 6px;
  }
  .empty {
    display: flex;
    flex-direction: column;
    align-items: center;
    gap: 10px;
    padding: 12px 8px 4px;
    text-align: center;
  }
  .empty h3 {
    margin: 4px 0 0;
    font-size: 18px;
  }
  .empty p {
    margin: 0;
    max-width: 400px;
    font-size: 13.5px;
  }
  .stack {
    display: flex;
  }
  .stack :global(.mark) {
    margin-left: -8px;
    box-shadow: 0 0 0 3px var(--color-bg);
  }
  .stack :global(.mark:first-child) {
    margin-left: 0;
  }
  .logins {
    display: flex;
    flex-wrap: wrap;
    justify-content: center;
    gap: 8px;
    margin-top: 6px;
  }
  @media (max-width: 640px) {
    .grid,
    .dates {
      grid-template-columns: 1fr;
    }
  }
</style>
