<script lang="ts">
  import Button from '$lib/ds/components/Button.svelte';
  import Icon from '$lib/ds/components/Icon.svelte';
  import IconButton from '$lib/ds/components/IconButton.svelte';
  import SearchField from '$lib/ds/components/SearchField.svelte';
  import Sheet from '$lib/ds/components/Sheet.svelte';
  import { LANGUAGES, langCode, langName, sameLanguage } from '$lib/media/languages';
  import { langFlag } from '$lib/player/subtitle-langs';

  /**
   * The "Subtitle languages" editor (`docs/subtitle-languages.md`): the chosen languages first, in order (up/down),
   * then every other language to add, both filtered by the search. At least one language stays.
   */
  let {
    open = $bindable(false),
    chosen,
    usingDefault,
    onchange,
    onreset,
  }: {
    open?: boolean;
    /** The list in effect (the default one when nothing is saved). */
    chosen: string[];
    usingDefault: boolean;
    onchange: (list: string[]) => void;
    onreset: () => void;
  } = $props();

  let query = $state('');
  let field = $state<HTMLInputElement>();
  // The sheet focuses its panel on open; the search field takes it right after.
  $effect(() => {
    if (!open || !field) return;
    const t = setTimeout(() => field?.focus(), 30);
    return () => clearTimeout(t);
  });
  const q = $derived(query.trim().toLowerCase());
  const matches = (code: string) =>
    !q ||
    langName(code).toLowerCase().includes(q) ||
    code.toLowerCase().startsWith(q) ||
    langCode(q) === code;
  const shownChosen = $derived(chosen.filter(matches));
  const others = $derived(
    LANGUAGES.filter((l) => !chosen.some((c) => sameLanguage(c, l.code) && langCode(c) === l.code))
      .filter((l) => matches(l.code))
      .sort((a, b) => a.name.localeCompare(b.name)),
  );

  function move(code: string, by: number) {
    const i = chosen.indexOf(code);
    const j = i + by;
    if (i < 0 || j < 0 || j >= chosen.length) return;
    const next = [...chosen];
    [next[i], next[j]] = [next[j]!, next[i]!];
    onchange(next);
  }
</script>

<Sheet bind:open label="Subtitle languages" width={460}>
  <div class="sheet">
    <h2 class="t-title3">Subtitle languages</h2>
    <SearchField bind:value={query} bind:el={field} placeholder="Search languages" />
    <div class="list" role="list">
      {#each shownChosen as code (code)}
        {@const i = chosen.indexOf(code)}
        <div class="row on" role="listitem">
          <button
            type="button"
            class="pick"
            aria-label="Remove {langName(code)}"
            disabled={chosen.length === 1}
            title={chosen.length === 1 ? 'At least one language stays' : undefined}
            onclick={() => onchange(chosen.filter((c) => c !== code))}
          >
            <span class="flag" aria-hidden="true">{langFlag(code) || '💬'}</span>
            <span class="name">{langName(code)}</span>
            <span class="check"><Icon name="check" size={15} stroke={2.8} /></span>
          </button>
          <IconButton
            icon="arrow-up"
            label="Move up"
            size="sm"
            disabled={i === 0}
            onclick={() => move(code, -1)}
          />
          <IconButton
            icon="arrow-down"
            label="Move down"
            size="sm"
            disabled={i === chosen.length - 1}
            onclick={() => move(code, 1)}
          />
        </div>
      {/each}
      {#if shownChosen.length && others.length}<div class="sep"></div>{/if}
      {#each others as l (l.code)}
        <div class="row" role="listitem">
          <button type="button" class="pick" onclick={() => onchange([...chosen, l.code])}>
            <span class="flag" aria-hidden="true">{langFlag(l.code) || '💬'}</span>
            <span class="name">{l.name}</span>
            <span class="check"></span>
          </button>
        </div>
      {/each}
      {#if !shownChosen.length && !others.length}
        <p class="none">No language matches “{query}”</p>
      {/if}
    </div>
    <p class="foot">
      The player lists subtitles in these languages. Others stay one tap away under Show all languages.
      Subtitles without a language are always shown under Other.
    </p>
    <div class="actions">
      {#if !usingDefault}
        <Button variant="ghost" size="sm" onclick={onreset}>Use the default</Button>
      {/if}
      <Button variant="primary" size="sm" onclick={() => (open = false)}>Done</Button>
    </div>
  </div>
</Sheet>

<style>
  .sheet {
    display: flex;
    flex-direction: column;
    gap: 12px;
  }
  .list {
    max-height: 380px;
    overflow-y: auto;
    margin: 0 -8px;
    padding: 0 8px;
  }
  .row {
    display: flex;
    align-items: center;
    gap: 2px;
  }
  .pick {
    flex: 1;
    min-width: 0;
    display: flex;
    align-items: center;
    gap: 10px;
    height: 38px;
    padding: 0 10px;
    border: none;
    border-radius: var(--radius-sm);
    background: transparent;
    color: var(--color-text);
    font: inherit;
    font-size: 14px;
    text-align: left;
  }
  .pick:hover:not(:disabled) {
    background: var(--color-hover);
  }
  .pick:disabled {
    cursor: default;
  }
  .on .name {
    font-weight: 600;
  }
  .flag {
    width: 20px;
    text-align: center;
  }
  .name {
    flex: 1;
    min-width: 0;
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
  }
  .check {
    display: grid;
    place-items: center;
    width: 18px;
    color: var(--color-accent-text);
  }
  .sep {
    height: 1px;
    margin: 6px 10px;
    background: var(--color-hairline);
  }
  .none {
    margin: 12px 10px;
    color: var(--color-text-2);
  }
  .foot {
    margin: 0;
    font-size: 12.5px;
    color: var(--color-text-3);
  }
  .actions {
    display: flex;
    justify-content: flex-end;
    gap: 8px;
  }
</style>
