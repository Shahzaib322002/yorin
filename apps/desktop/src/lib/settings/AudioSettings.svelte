<script lang="ts">
  import Group from '$lib/ds/components/Group.svelte';
  import Icon from '$lib/ds/components/Icon.svelte';
  import ListRow from '$lib/ds/components/ListRow.svelte';
  import Segmented from '$lib/ds/components/Segmented.svelte';
  import Toggle from '$lib/ds/components/Toggle.svelte';
  import { LANGUAGES, langName, sameLanguage, systemLanguage } from '$lib/media/languages';
  import type { PlayerPrefs, PreferredQuality } from '$lib/player/prefs';
  import { settings } from './settings.svelte';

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
  const pickOptions = [
    { value: 'always', label: 'When there’s a choice' },
    { value: 'first', label: 'First time per title' },
    { value: 'never', label: 'Never' },
  ] as { value: PlayerPrefs['pickStream']; label: string }[];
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
  <ListRow title="Show the stream list on Play" icon="layers" color="purple">
    {#snippet trailing()}
      <Segmented
        label="Show the stream list on Play"
        size="sm"
        options={pickOptions}
        value={p.pickStream}
        onchange={(v) => set({ pickStream: v })}
      />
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
</style>
