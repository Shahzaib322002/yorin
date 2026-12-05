<script lang="ts">
  import Check from '@lucide/svelte/icons/check';
  import ChevronDown from '@lucide/svelte/icons/chevron-down';
  import ChevronLeft from '@lucide/svelte/icons/chevron-left';
  import ChevronRight from '@lucide/svelte/icons/chevron-right';
  import FileUp from '@lucide/svelte/icons/file-up';
  import Globe from '@lucide/svelte/icons/globe';
  import LoaderCircle from '@lucide/svelte/icons/loader-circle';
  import Minus from '@lucide/svelte/icons/minus';
  import Plus from '@lucide/svelte/icons/plus';
  import RotateCcw from '@lucide/svelte/icons/rotate-ccw';
  import Search from '@lucide/svelte/icons/search';
  import X from '@lucide/svelte/icons/x';
  import type { Snippet } from 'svelte';
  import { fly } from 'svelte/transition';
  import { keys } from '$lib/keys/scopes.svelte';
  import { systemLanguage } from '$lib/media/languages';
  import type { SubtitleCatFile } from '$lib/media/types';
  import { settings } from '$lib/settings/settings.svelte';
  import { outputIcons } from './output-icons';
  import { audioOutputs } from './output.svelte';
  import SubtitlePreview from './SubtitlePreview.svelte';
  import SubtitleStyleControls from './SubtitleStyleControls.svelte';
  import { trackLabel, type PlayerModel } from './model.svelte';
  import type { SubtitleStyle } from './subtitles';
  import {
    filterTracks,
    inLanguages,
    langFlag,
    languagesChosen,
    sectionOf,
    sectionTitles,
    subtitleLangName,
    wantedLanguages,
    type SubtitleSection,
  } from './subtitle-langs';
  import type { SubtitleTools } from './subtitle-tools';
  import type { Track } from './types';

  /**
   * "Audio & Subtitles", the iOS panel as a right-side glass panel (plan §3.3). Audio tracks and the sound output,
   * then subtitles in sections — Embedded, From the stream, Online (OpenSubtitles, SubtitleCat), Custom — each
   * track as its language's flag and name, the selected one marked with the accent. Online searches and "Load
   * file…" are buttons in their sections. The "Subtitle languages" filter online results, and once the user chose a
   * list also the embedded and stream tracks (no language: under "Other"); "Show all languages" lists the rest;
   * the style sits under Appearance and the delay under Timing. Esc goes back from the style, then closes.
   */
  let {
    model,
    open = $bindable(false),
    extra,
    tools,
  }: { model: PlayerModel; open?: boolean; extra?: Snippet; tools?: SubtitleTools } = $props();

  let styling = $state(false);
  let allLanguages = $state(false);
  let openRelease = $state<string | null>(null);
  $effect(() => {
    if (!open) styling = false;
  });

  $effect(() => {
    if (!open) return;
    return keys.push(
      'player-panel',
      [{ combo: 'Escape', run: () => (styling ? (styling = false) : (open = false)), inInputs: true }],
      { modal: true },
    );
  });

  const style = $derived(settings.value.player.subtitles);
  function setStyle(next: SubtitleStyle) {
    settings.set('player', { ...settings.value.player, subtitles: next });
  }

  const noSubtitle = $derived(!model.subtitleTracks.some((t) => t.selected));
  const added = $derived(tools?.addedSubs ?? []);
  const sections = $derived.by(() => {
    const by: Record<SubtitleSection, Track[]> = { embedded: [], stream: [], online: [], custom: [] };
    for (const t of model.subtitleTracks) by[sectionOf(t, added)].push(t);
    return by;
  });

  const wanted = $derived(wantedLanguages(settings.value.player.subtitleLanguages, systemLanguage()));
  const chosen = $derived(languagesChosen(settings.value.player.subtitleLanguages));
  const filtered = $derived({
    embedded: filterTracks(
      sections.embedded,
      (t) => t.lang,
      wanted,
      chosen && !allLanguages,
      (t) => t.selected,
    ),
    stream: filterTracks(
      sections.stream,
      (t) => t.lang,
      wanted,
      chosen && !allLanguages,
      (t) => t.selected,
    ),
  });
  const hiddenTracks = $derived(
    chosen
      ? filterTracks(
          [...sections.embedded, ...sections.stream],
          (t) => t.lang,
          wanted,
          true,
          (t) => t.selected,
        ).hidden.length
      : 0,
  );
  const openSubs = $derived(tools?.moreSubs ?? null);
  const shownOpenSubs = $derived(
    openSubs ? (allLanguages ? openSubs : inLanguages(openSubs, (s) => s.lang, wanted)) : null,
  );
  const catFiles = (url: string) => {
    const f = tools?.catFiles[url];
    return Array.isArray(f) ? (allLanguages ? f : inLanguages(f, (x) => x.lang, wanted)) : f;
  };
  const hiddenCount = $derived.by(() => {
    let n = hiddenTracks;
    if (openSubs && shownOpenSubs) n += openSubs.length - shownOpenSubs.length;
    for (const f of Object.values(tools?.catFiles ?? {}))
      if (Array.isArray(f)) n += f.length - inLanguages(f, (x) => x.lang, wanted).length;
    return n;
  });

  // Sound output: the same choice as Settings › Audio output and the speaker button (mpv only).
  const outputs = $derived(model.engine?.kind === 'mpv');
  $effect(() => {
    if (open && outputs) void audioOutputs.refresh();
  });

  function trackName(t: Track) {
    const name = subtitleLangName(t.lang);
    const title = (t.title ?? '').replace(/^(Custom|SubtitleCat) · /, '');
    if (!name) return { main: title || `Track ${t.id}`, detail: null };
    return {
      main: name,
      detail: title && !title.toLowerCase().includes(name.toLowerCase()) ? title : null,
    };
  }

  const pickCat = (f: SubtitleCatFile) => void tools?.loadSubtitleCat(f);
</script>

{#snippet trackRow(t: Track)}
  {@const n = trackName(t)}
  <button class="row sub" class:on={t.selected} onclick={() => model.setSubtitle(t.id)}>
    <span class="flag" aria-hidden="true">{langFlag(t.lang) || '💬'}</span>
    <span class="label">
      <span class="main">{n.main}</span>
      {#if n.detail}<span class="detail">{n.detail}</span>{/if}
    </span>
    {#if t.codec}<span class="meta">{t.codec.toUpperCase()}</span>{/if}
    <span class="check">
      {#if t.selected}<Check size={16} strokeWidth={2.8} />{/if}
    </span>
  </button>
{/snippet}

{#if open}
  <button class="scrim" aria-label="Close panel" onclick={() => (open = false)}></button>
  <aside class="panel" aria-label="Audio and subtitles" transition:fly={{ x: 24, duration: 220 }}>
    {#if styling}
      <header>
        <button class="back" onclick={() => (styling = false)}>
          <ChevronLeft size={18} strokeWidth={2.4} /> Back
        </button>
        <h2>Subtitle style</h2>
        <button class="close" aria-label="Close" onclick={() => (open = false)}>
          <X size={16} strokeWidth={2.4} />
        </button>
      </header>
      <div class="style">
        <SubtitlePreview {style} />
        <SubtitleStyleControls {style} onchange={setStyle} tone="player" />
      </div>
    {:else}
      <header>
        <h2>Audio &amp; Subtitles</h2>
        <button class="close" aria-label="Close" onclick={() => (open = false)}>
          <X size={16} strokeWidth={2.4} />
        </button>
      </header>

      <section>
        <h3>Audio</h3>
        {#each model.audioTracks as t (t.id)}
          <button class="row" class:on={t.selected} onclick={() => model.setAudio(t.id)}>
            <span class="flag" aria-hidden="true">{langFlag(t.lang) || '🔊'}</span>
            <span class="label"><span class="main">{trackLabel(t)}</span></span>
            {#if t.codec}<span class="meta">{t.codec}</span>{/if}
            <span class="check">
              {#if t.selected}<Check size={16} strokeWidth={2.8} />{/if}
            </span>
          </button>
        {:else}
          <p class="empty">No audio tracks</p>
        {/each}
      </section>

      {#if outputs}
        <section>
          <h3>Sound output</h3>
          {#each audioOutputs.rows as r (r.key)}
            {@const Glyph = outputIcons[r.kind]}
            <button
              class="row wrap"
              class:on={r.selected}
              class:gone={r.missing}
              aria-disabled={r.missing}
              title={r.detail ?? undefined}
              onclick={() => audioOutputs.pick(r.key)}
            >
              <span class="glyph"><Glyph size={15} strokeWidth={2.2} /></span>
              <span class="label"><span class="main">{r.title}</span></span>
              {#if r.missing}<span class="meta">Not connected</span>{/if}
              <span class="check">
                {#if r.selected}<Check size={16} strokeWidth={2.8} />{/if}
              </span>
            </button>
          {/each}
        </section>
      {/if}

      <div class="subs-head">
        <h3>Subtitles</h3>
        {#if tools?.subBusy}
          <span class="busy"><LoaderCircle size={13} class="spin" /> Loading {tools.subBusy}…</span>
        {/if}
      </div>
      <button class="row" class:on={noSubtitle} onclick={() => model.setSubtitle(null)}>
        <span class="flag" aria-hidden="true">🚫</span>
        <span class="label"><span class="main">Off</span></span>
        <span class="check">
          {#if noSubtitle}<Check size={16} strokeWidth={2.8} />{/if}
        </span>
      </button>

      {#each ['embedded', 'stream'] as const as key (key)}
        {@const f = filtered[key]}
        {#if f.shown.length || f.other.length}
          <section class="group">
            <h4>{sectionTitles[key]}</h4>
            {#each f.shown as t (t.id)}{@render trackRow(t)}{/each}
            {#if f.other.length}
              <p class="source">Other</p>
              {#each f.other as t (t.id)}{@render trackRow(t)}{/each}
            {/if}
          </section>
        {/if}
      {/each}

      {#if tools}
        <section class="group">
          <h4>Online <span class="h4-sub">OpenSubtitles · SubtitleCat</span></h4>
          {#each sections.online as t (t.id)}{@render trackRow(t)}{/each}
          <div class="actions">
            <button class="act" disabled={tools.moreLoading} onclick={() => void tools.findMoreSubtitles()}>
              {#if tools.moreLoading}<LoaderCircle size={14} class="spin" />{:else}<Search size={14} />{/if}
              {openSubs === null ? 'OpenSubtitles' : 'Search again'}
            </button>
            <button class="act" disabled={tools.catLoading} onclick={() => void tools.searchSubtitleCat()}>
              {#if tools.catLoading}<LoaderCircle size={14} class="spin" />{:else}<Globe size={14} />{/if}
              SubtitleCat
            </button>
          </div>

          {#if shownOpenSubs}
            <p class="source">OpenSubtitles</p>
            {#each shownOpenSubs as s (s.id)}
              {@const on = added.some((x) => x.id === s.id)}
              <button class="row result" class:on onclick={() => void tools.addSubtitle(s)}>
                <span class="flag" aria-hidden="true">{langFlag(s.lang) || '💬'}</span>
                <span class="label">
                  <span class="main">{subtitleLangName(s.lang) ?? s.label}</span>
                  {#if subtitleLangName(s.lang)}<span class="detail">{s.label}</span>{/if}
                </span>
                <span class="check">
                  {#if on}<Check size={15} strokeWidth={2.8} />{/if}
                </span>
              </button>
            {:else}
              <p class="empty">
                {openSubs?.length ? 'None in your subtitle languages' : 'Nothing on OpenSubtitles for this'}
              </p>
            {/each}
          {/if}

          {#if tools.catError}
            <p class="empty">SubtitleCat: {tools.catError}</p>
          {:else if tools.catReleases}
            <p class="source">SubtitleCat</p>
            {#each tools.catReleases.slice(0, 12) as r (r.url)}
              {@const files = catFiles(r.url)}
              {@const expanded =
                openRelease === r.url || (openRelease === null && r === tools.catReleases[0])}
              <button
                class="row release"
                aria-expanded={expanded}
                onclick={() => {
                  openRelease = expanded ? '' : r.url;
                  if (!expanded) void tools.openCatRelease(r.url);
                }}
              >
                <span class="label">
                  <span class="main">{r.title}</span>
                  <span class="detail">
                    {[r.original && `from ${r.original}`, r.languages && `${r.languages} languages`, r.size]
                      .filter(Boolean)
                      .join(' · ')}
                  </span>
                </span>
                <span class="check" class:turned={expanded}><ChevronDown size={15} /></span>
              </button>
              {#if expanded}
                <div class="files">
                  {#if files === 'loading' || files === undefined}
                    <p class="empty"><LoaderCircle size={13} class="spin" /> Reading languages…</p>
                  {:else if !Array.isArray(files)}
                    <p class="empty">{files.error}</p>
                  {:else}
                    {#each files as f (f.url)}
                      <button class="chip" onclick={() => pickCat(f)}>
                        <span aria-hidden="true">{langFlag(f.lang)}</span>
                        {f.name}
                      </button>
                    {:else}
                      <p class="empty">No files in your subtitle languages</p>
                    {/each}
                  {/if}
                </div>
              {/if}
            {:else}
              <p class="empty">Nothing on SubtitleCat for this</p>
            {/each}
          {/if}
        </section>

        <section class="group">
          <h4>Custom</h4>
          {#each sections.custom as t (t.id)}{@render trackRow(t)}{/each}
          <button class="act wide" onclick={() => void tools.loadSubtitleFile()}>
            <FileUp size={15} /> Load subtitle file…
          </button>
          <p class="hint">.srt, .vtt, .ass, .ssa, .sub or a zipped .srt — or drop a file on the player.</p>
        </section>
      {:else if sections.online.length || sections.custom.length}
        <section class="group">
          <h4>Added</h4>
          {#each [...sections.online, ...sections.custom] as t (t.id)}{@render trackRow(t)}{/each}
        </section>
      {/if}

      {#if hiddenCount > 0 || allLanguages}
        <div class="langs-line">
          {#if allLanguages}
            <span>Showing all languages</span>
          {:else}
            <span>{hiddenCount} more in other languages</span>
          {/if}
          <button class="toggle" onclick={() => (allLanguages = !allLanguages)}>
            {allLanguages ? 'Only my subtitle languages' : 'Show all languages'}
          </button>
        </div>
      {/if}

      <section>
        <h3>Appearance</h3>
        <button class="row" onclick={() => (styling = true)}>
          <span class="label"><span class="main">Style…</span></span>
          <span class="meta">{style.size} pt</span>
          <span class="check"><ChevronRight size={16} strokeWidth={2.4} /></span>
        </button>
      </section>

      {#if model.engine}
        <section>
          <h3>Timing</h3>
          <div class="stepper">
            <button aria-label="Earlier" onclick={() => model.setSubDelay(model.subDelay - 0.1)}>
              <Minus size={16} />
            </button>
            <span>
              Delay {model.subDelay > 0 ? '+' : ''}{model.subDelay.toFixed(1)} s
            </span>
            <button aria-label="Later" onclick={() => model.setSubDelay(model.subDelay + 0.1)}>
              <Plus size={16} />
            </button>
            <button
              class="reset"
              aria-label="Reset delay"
              disabled={model.subDelay === 0}
              onclick={() => model.setSubDelay(0)}
            >
              <RotateCcw size={14} />
            </button>
          </div>
        </section>
      {/if}
      {@render extra?.()}
    {/if}
  </aside>
{/if}

<style>
  .scrim {
    position: absolute;
    inset: 0;
    background: transparent;
    border: 0;
    z-index: 4;
  }
  .panel {
    position: absolute;
    top: 12px;
    right: 12px;
    bottom: 12px;
    width: 360px;
    z-index: 5;
    padding: 18px 14px;
    overflow-y: auto;
    border-radius: 22px;
    /* Glass without backdrop-filter: the video is a native layer the page can't sample, and big backdrop blurs
       flicker in WebKit. A deep tint plus the hairline reads the same over moving video. */
    background: rgb(16 16 20 / 0.84);
    border: 1px solid rgb(255 255 255 / 0.12);
    box-shadow: 0 18px 50px rgb(0 0 0 / 0.5);
    color: #fff;
    --accent: var(--mode-accent, #0a84ff);
  }
  header {
    display: flex;
    align-items: center;
    justify-content: space-between;
    padding: 0 6px 10px;
  }
  h2 {
    margin: 0;
    font: 700 17px/1.2 var(--font-sans);
  }
  h3 {
    margin: 18px 8px 6px;
    font: 600 12px/1 var(--font-sans);
    letter-spacing: 0.04em;
    text-transform: uppercase;
    color: rgb(255 255 255 / 0.55);
  }
  .subs-head {
    display: flex;
    align-items: baseline;
    justify-content: space-between;
  }
  .busy {
    display: flex;
    align-items: center;
    gap: 5px;
    margin-right: 8px;
    font: 500 12px/1 var(--font-sans);
    color: rgb(255 255 255 / 0.7);
    max-width: 200px;
    white-space: nowrap;
    overflow: hidden;
    text-overflow: ellipsis;
  }
  .group {
    margin: 8px 0 0;
    padding: 6px 4px 4px;
    border-radius: 16px;
    background: rgb(255 255 255 / 0.045);
  }
  h4 {
    display: flex;
    align-items: baseline;
    gap: 8px;
    margin: 4px 8px 4px;
    font: 650 13px/1.2 var(--font-sans);
    color: rgb(255 255 255 / 0.85);
  }
  .h4-sub {
    font: 500 11.5px/1 var(--font-sans);
    color: rgb(255 255 255 / 0.45);
  }
  .source {
    margin: 10px 10px 2px;
    font: 600 11px/1 var(--font-sans);
    letter-spacing: 0.04em;
    text-transform: uppercase;
    color: rgb(255 255 255 / 0.45);
  }
  .back {
    display: flex;
    align-items: center;
    gap: 2px;
    padding: 4px 6px 4px 0;
    border: 0;
    background: transparent;
    color: #fff;
    font: 600 14px/1 var(--font-sans);
    cursor: pointer;
  }
  .style {
    display: grid;
    gap: 18px;
    padding: 4px 6px;
  }
  .close {
    display: grid;
    place-items: center;
    width: 30px;
    height: 30px;
    border-radius: 50%;
    border: 0;
    background: rgb(255 255 255 / 0.1);
    color: #fff;
    cursor: pointer;
  }
  .row {
    display: flex;
    align-items: center;
    gap: 10px;
    width: 100%;
    min-height: 42px;
    padding: 5px 10px;
    border: 0;
    border-radius: 12px;
    background: transparent;
    color: #fff;
    font: 500 14px/1.2 var(--font-sans);
    text-align: left;
    cursor: pointer;
    transition: background var(--dur-fast) var(--ease-out);
  }
  .row:hover {
    background: rgb(255 255 255 / 0.08);
  }
  .row.on {
    background: color-mix(in srgb, var(--accent) 24%, transparent);
    box-shadow: inset 0 0 0 1px color-mix(in srgb, var(--accent) 55%, transparent);
    font-weight: 650;
  }
  .row.on .check {
    color: var(--accent);
    filter: brightness(1.35);
  }
  .flag {
    flex: none;
    width: 22px;
    text-align: center;
    font-size: 16px;
    line-height: 1;
  }
  .label {
    flex: 1;
    min-width: 0;
    display: flex;
    flex-direction: column;
    gap: 2px;
  }
  .main,
  .detail {
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
  }
  .detail {
    font: 500 11.5px/1.2 var(--font-sans);
    color: rgb(255 255 255 / 0.55);
  }
  .meta {
    padding: 3px 7px;
    border-radius: 6px;
    background: rgb(255 255 255 / 0.1);
    font: 600 11px/1 var(--font-sans);
    color: rgb(255 255 255 / 0.7);
  }
  .check {
    display: grid;
    place-items: center;
    width: 18px;
    transition: transform var(--dur-fast);
  }
  .check.turned {
    transform: rotate(180deg);
  }
  .glyph {
    display: grid;
    place-items: center;
    flex: none;
    width: 24px;
    height: 24px;
    border-radius: 7px;
    background: rgb(255 255 255 / 0.1);
  }
  .row.gone {
    cursor: default;
    opacity: 0.55;
  }
  /* Output names are long ("LG TV SSCR2"): wrap them instead of cutting them off. */
  .row.wrap .main {
    white-space: normal;
    overflow-wrap: anywhere;
  }
  .row.release .main {
    font-size: 13px;
  }
  .actions {
    display: grid;
    grid-template-columns: 1fr 1fr;
    gap: 6px;
    margin: 6px 6px 2px;
  }
  .act {
    display: flex;
    align-items: center;
    justify-content: center;
    gap: 6px;
    height: 34px;
    padding: 0 10px;
    border: 0;
    border-radius: 10px;
    background: rgb(255 255 255 / 0.12);
    color: #fff;
    font: 600 13px/1 var(--font-sans);
    cursor: pointer;
  }
  .act:hover:not(:disabled) {
    background: rgb(255 255 255 / 0.18);
  }
  .act:disabled {
    opacity: 0.6;
    cursor: default;
  }
  .act.wide {
    width: calc(100% - 12px);
    margin: 6px 6px 2px;
    background: color-mix(in srgb, var(--accent) 30%, rgb(255 255 255 / 0.08));
  }
  .files {
    display: flex;
    flex-wrap: wrap;
    gap: 6px;
    padding: 4px 10px 8px 10px;
  }
  .chip {
    display: inline-flex;
    align-items: center;
    gap: 5px;
    height: 28px;
    padding: 0 10px;
    border: 0;
    border-radius: 999px;
    background: rgb(255 255 255 / 0.1);
    color: #fff;
    font: 550 12.5px/1 var(--font-sans);
    cursor: pointer;
  }
  .chip:hover {
    background: rgb(255 255 255 / 0.18);
  }
  .langs-line {
    display: flex;
    align-items: baseline;
    justify-content: space-between;
    gap: 10px;
    margin: 8px 10px 4px;
    font: 500 12.5px/1.3 var(--font-sans);
    color: rgb(255 255 255 / 0.5);
  }
  .toggle {
    flex: none;
    margin: 0;
    padding: 0;
    border: 0;
    background: none;
    color: var(--accent);
    filter: brightness(1.35);
    font: 600 12.5px/1.2 var(--font-sans);
    cursor: pointer;
  }
  .toggle:hover {
    text-decoration: underline;
  }
  .hint {
    margin: 6px 10px 4px;
    font: 500 11.5px/1.35 var(--font-sans);
    color: rgb(255 255 255 / 0.45);
  }
  .empty {
    display: flex;
    align-items: center;
    gap: 6px;
    margin: 6px 10px;
    color: rgb(255 255 255 / 0.5);
    font: 500 13px/1.3 var(--font-sans);
  }
  .stepper {
    display: flex;
    align-items: center;
    gap: 6px;
    margin: 0 6px;
    padding: 4px;
    border-radius: 14px;
    background: rgb(255 255 255 / 0.08);
    font: 600 14px/1 var(--font-sans);
    font-variant-numeric: tabular-nums;
  }
  .stepper span {
    flex: 1;
    text-align: center;
  }
  .stepper button {
    display: grid;
    place-items: center;
    width: 36px;
    height: 32px;
    border: 0;
    border-radius: 10px;
    background: rgb(255 255 255 / 0.1);
    color: #fff;
    cursor: pointer;
  }
  .stepper .reset:disabled {
    opacity: 0.35;
    cursor: default;
  }
  .panel :global(.spin) {
    animation: spin 0.9s linear infinite;
  }
  @keyframes spin {
    to {
      transform: rotate(360deg);
    }
  }
</style>
