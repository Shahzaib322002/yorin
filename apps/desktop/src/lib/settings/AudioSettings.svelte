<script lang="ts">
  import Group from '$lib/ds/components/Group.svelte';
  import Icon from '$lib/ds/components/Icon.svelte';
  import ListRow from '$lib/ds/components/ListRow.svelte';
  import Toggle from '$lib/ds/components/Toggle.svelte';
  import { LANGUAGES, langName, sameLanguage, systemLanguage } from '$lib/media/languages';
  import type { PlayerPrefs, PlayPress, PreferredQuality } from '$lib/player/prefs';
  import { langFlag, languagesChosen, wantedLanguages } from '$lib/player/subtitle-langs';
  import { settings } from './settings.svelte';
  import SubtitleLanguagesSheet from './SubtitleLanguagesSheet.svelte';

  /**
   * Settings › Anime, Movies & TV › Audio language: the preferred language, the "also OK" list; Play: the preferred
   * quality and the stream list.
   */
  const p = $derived(settings.value.player);
  const set = (change: Partial<PlayerPrefs>) =>
    settings.set('player', { ...settings.value.player, ...change });
  const system = systemLanguage();
  const preferred = $derived(p.audioLanguage === 'off' ? null : p.audioLanguage || system);
  const addable = $derived(
    LANGUAGES.filter((l) => !sameLanguage(l.code, preferred) && !p.alsoOkLanguages.includes(l.code)),
  );
  // Subtitle languages: empty means the system language + English (shown as such).
  const subLangs = $derived(wantedLanguages(p.subtitleLanguages, system));
  const subChosen = $derived(languagesChosen(p.subtitleLanguages));
  let subOpen = $state(false);
  const setSubLangs = (list: string[]) => set({ subtitleLanguages: list });
  // The same three on iOS and Android, in this order.
  const playPressOptions: { value: PlayPress; label: string; detail: string }[] = [
    {
      value: 'continue',
      label: 'Continue with last source',
      detail: 'Plays from the source you last watched this title on; asks when there is none',
    },
    { value: 'ask', label: 'Always ask', detail: 'Opens Where to watch every time' },
    {
      value: 'best',
      label: 'Play the best stream',
      detail: 'Starts the best stream from your sources and add-ons',
    },
  ];
  const qualityOptions: { value: PreferredQuality; label: string }[] = [
    { value: 'best', label: 'Best available' },
    { value: '2160', label: '2160p (4K)' },
    { value: '1080', label: '1080p' },
    { value: '720', label: '720p' },
    { value: '480', label: '480p' },
  ];
</script>

<Group
  header="Audio language"
  footer="Movies and TV: Play picks streams in your language first, then ones that are fine too, then multi-audio, then streams that don't say; never one clearly in another language while yours is there. Inside multi-audio files the player switches to your language. Anime uses Sub/Dub instead."
>
  <ListRow title="Preferred audio language" icon="globe" color="blue">
    {#snippet trailing()}
      <select
        class="sel"
        aria-label="Preferred audio language"
        value={p.audioLanguage}
        onchange={(e) => set({ audioLanguage: e.currentTarget.value })}
      >
        <option value="">System ({langName(system)})</option>
        {#each LANGUAGES as l (l.code)}<option value={l.code}>{l.name}</option>{/each}
        <option value="off">No preference</option>
      </select>
    {/snippet}
  </ListRow>
  <ListRow title="Also OK" icon="check-circle" color="green">
    {#snippet trailing()}
      <div class="ok">
        {#each p.alsoOkLanguages as code (code)}
          <button
            class="tag"
            aria-label="Remove {langName(code)}"
            onclick={() => set({ alsoOkLanguages: p.alsoOkLanguages.filter((c) => c !== code) })}
          >
            {langName(code)}
            <Icon name="close" size={12} />
          </button>
        {/each}
        <select
          class="sel add"
          aria-label="Add a language that is fine too"
          value=""
          disabled={preferred == null}
          onchange={(e) => {
            const v = e.currentTarget.value;
            e.currentTarget.value = '';
            if (v) set({ alsoOkLanguages: [...p.alsoOkLanguages, v] });
          }}
        >
          <option value="">Add…</option>
          {#each addable as l (l.code)}<option value={l.code}>{l.name}</option>{/each}
        </select>
      </div>
    {/snippet}
  </ListRow>
</Group>

<Group
  header="Subtitle languages"
  footer="The player lists subtitles in these languages: embedded ones, the stream's and online results. “Show all languages” in the panel lists the rest; subtitles without a language stay under Other. Until you choose, only online results are filtered, by your system language and English."
>
  <ListRow title="Subtitle languages" icon="language" color="indigo">
    {#snippet trailing()}
      <div class="ok">
        <span class="summary">
          {subLangs.map((c) => `${langFlag(c)} ${langName(c)}`.trim()).join(', ')}
          {#if !subChosen}<span class="dim"> · default</span>{/if}
        </span>
        <button class="tag" onclick={() => (subOpen = true)}>Edit…</button>
      </div>
    {/snippet}
  </ListRow>
</Group>

<SubtitleLanguagesSheet
  bind:open={subOpen}
  chosen={subLangs}
  usingDefault={!subChosen}
  onchange={setSubLangs}
  onreset={() => setSubLangs([])}
/>

<Group
  header="Play"
  footer="Play starts at once: the release you watched last (the next episode too), in your language, closest to the preferred quality, with your last subtitle, audio track and subtitle delay for that title. The stream list shows every source's streams (quality, size, languages); Sources opens it any time."
>
  <ListRow title="Preferred quality" icon="gauge" color="orange">
    {#snippet trailing()}
      <select
        class="sel"
        aria-label="Preferred quality"
        value={p.quality}
        onchange={(e) => set({ quality: e.currentTarget.value as PreferredQuality })}
      >
        {#each qualityOptions as o (o.value)}<option value={o.value}>{o.label}</option>{/each}
      </select>
    {/snippet}
  </ListRow>
  <ListRow title="Prefer smaller files" icon="storage" color="gray">
    {#snippet trailing()}<Toggle
        label="Prefer smaller files"
        checked={p.preferSmaller}
        onchange={(v) => set({ preferSmaller: v })}
      />{/snippet}
  </ListRow>
  <ListRow
    title="When I press Play"
    subtitle={playPressOptions.find((o) => o.value === p.playPress)?.detail}
    icon="layers"
    color="purple"
  >
    {#snippet trailing()}
      <select
        class="sel"
        aria-label="When I press Play"
        value={p.playPress}
        onchange={(e) => set({ playPress: e.currentTarget.value as PlayPress })}
      >
        {#each playPressOptions as o (o.value)}<option value={o.value}>{o.label}</option>{/each}
      </select>
    {/snippet}
  </ListRow>
</Group>

<style>
  .sel {
    height: 30px;
    max-width: 220px;
    padding: 0 10px;
    border: none;
    border-radius: var(--radius-sm);
    background: var(--color-fill);
    color: var(--color-text);
    font: inherit;
    font-size: 13px;
  }
  .ok {
    display: flex;
    flex-wrap: wrap;
    justify-content: flex-end;
    gap: 6px;
    max-width: 380px;
  }
  .tag {
    display: inline-flex;
    align-items: center;
    gap: 4px;
    height: 28px;
    padding: 0 8px 0 10px;
    border: none;
    border-radius: 999px;
    background: var(--color-fill);
    color: var(--color-text);
    font-size: 12.5px;
    font-weight: 550;
    cursor: pointer;
  }
  .tag:hover {
    background: var(--color-fill-2);
  }
  .add {
    width: 90px;
  }
  .summary {
    align-self: center;
    font-size: 13px;
    color: var(--color-text-2);
    text-align: right;
  }
  .dim {
    color: var(--color-text-3);
  }
</style>
