<script lang="ts">
  import Button from '$lib/ds/components/Button.svelte';
  import IconButton from '$lib/ds/components/IconButton.svelte';
  import Segmented from '$lib/ds/components/Segmented.svelte';
  import Sheet from '$lib/ds/components/Sheet.svelte';
  import TextField from '$lib/ds/components/TextField.svelte';
  import Toggle from '$lib/ds/components/Toggle.svelte';
  import { libraryTitle } from '$lib/tracking/titles';
  import {
    matchesSmart,
    newSmartCategory,
    presetDescriptions,
    rule,
    ruleSourceId,
    ruleTitles,
    smartPresets,
    smartRuleKinds,
    sourceStatuses,
    trackStatuses,
    type SmartCategory,
    type SmartRule,
    type SmartRuleKind,
  } from './smart';
  import { library, smartContext } from './stores.svelte';

  /**
   * Creating or editing one smart category (iOS `SmartCategoryEditor`): presets for a new one, name, all/any, Show in
   * library, the rules, and a live count of the titles it would hold.
   */
  let {
    open = $bindable(false),
    category,
    isNew,
    onsave,
    ondelete,
  }: {
    open?: boolean;
    category: SmartCategory;
    isNew: boolean;
    onsave: (c: SmartCategory) => void;
    ondelete: (id: string) => void;
  } = $props();

  // Filled from `category` each time the sheet opens.
  let draft = $state<SmartCategory>(newSmartCategory());
  let confirmingDelete = $state(false);
  $effect(() => {
    if (open) {
      draft = structuredClone($state.snapshot(category));
      confirmingDelete = false;
    }
  });

  const genres = $derived.by(() => {
    const m: Record<string, string> = {};
    for (const e of library.entries)
      for (const g of e.genres ?? []) {
        const t = g.trim();
        if (t) m[t.toLowerCase()] ??= t;
      }
    return Object.values(m).sort((a, b) => a.localeCompare(b, undefined, { sensitivity: 'base' }));
  });
  const sources = $derived.by(() => {
    const m: Record<string, string> = {};
    for (const e of library.entries) m[e.sourceId] = e.sourceName || `Source ${e.sourceId}`;
    return Object.entries(m).sort((a, b) => a[1].localeCompare(b[1]));
  });
  const categoryNames = $derived(library.categories.filter((c) => c.id !== 0).map((c) => c.name));
  const matching = $derived.by(() => {
    const ctx = smartContext();
    return library.entries.filter((e) => matchesSmart(e, draft, ctx));
  });
  const canSave = $derived(draft.name.trim().length > 0 && draft.rules.length > 0);

  /** Keeps a value from elsewhere (another device, a removed genre) selectable. */
  const withCurrent = (values: string[], current: string) =>
    !current || values.includes(current) ? values : [current, ...values];

  /** A new rule, with the first genre, source or category picked where it needs one. */
  function newRule(kind: SmartRuleKind): SmartRule {
    switch (kind) {
      case 'genreIs':
      case 'genreIsNot':
        return rule(kind, 0, genres[0] ?? '');
      case 'sourceIs': {
        const id = sources[0]?.[0] ?? '0';
        return rule(kind, Number(id), id);
      }
      case 'inCategory':
        return rule(kind, 0, categoryNames[0] ?? '');
      default:
        return rule(kind);
    }
  }

  function addRule(select: HTMLSelectElement) {
    const kind = select.value as SmartRuleKind;
    select.value = '';
    if (kind) draft.rules = [...draft.rules, newRule(kind)];
  }

  const clampInt = (v: string, min: number, max: number) =>
    Math.min(max, Math.max(min, Math.round(Number(v) || min)));

  function save() {
    if (!canSave) return;
    onsave({ ...$state.snapshot(draft), name: draft.name.trim() });
    open = false;
  }
</script>

<Sheet bind:open label={isNew ? 'New smart category' : 'Edit smart category'} width={560}>
  <div class="ed">
    <h2 class="t-title3">{isNew ? 'New smart category' : 'Edit smart category'}</h2>

    {#if isNew && !draft.rules.length}
      <section>
        <h3 class="t-overline">Start from a preset</h3>
        <div class="presets">
          {#each smartPresets() as p (p.name)}
            <button
              type="button"
              class="preset"
              onclick={() => {
                draft.name = p.name;
                draft.matchAll = p.matchAll;
                draft.rules = p.rules;
              }}
            >
              <span class="pn">{p.name}</span>
              <span class="pd">{presetDescriptions[p.name]}</span>
            </button>
          {/each}
        </div>
      </section>
    {/if}

    <section class="basics">
      <TextField label="Name" bind:value={draft.name} placeholder="Binge-ready" data-autofocus />
      <div class="line">
        <span>Titles must match</span>
        <Segmented
          label="Titles must match"
          size="sm"
          options={[
            { value: 'all', label: 'All rules' },
            { value: 'any', label: 'Any rule' },
          ]}
          value={draft.matchAll ? 'all' : 'any'}
          onchange={(v) => (draft.matchAll = v === 'all')}
        />
      </div>
      <div class="line">
        <span>Show in library</span>
        <Toggle label="Show in library" checked={!draft.hidden} onchange={(v) => (draft.hidden = !v)} />
      </div>
    </section>

    <section>
      <h3 class="t-overline">Rules</h3>
      <ul class="rules">
        {#each draft.rules as r, i (i)}
          <li class="rule">
            <span class="rt">{ruleTitles[r.kind]}</span>
            <span class="param">
              {#if r.kind === 'unreadAtLeast'}
                <input
                  class="num"
                  type="number"
                  min="1"
                  max="999"
                  aria-label="Chapters"
                  value={r.value}
                  onchange={(e) => (r.value = clampInt(e.currentTarget.value, 1, 999))}
                />
                <span class="unit">chapters</span>
              {:else if r.kind === 'updatedWithin' || r.kind === 'lastReadWithin' || r.kind === 'lastReadOlderThan'}
                <input
                  class="num"
                  type="number"
                  min="1"
                  max="365"
                  aria-label="Days"
                  value={r.value}
                  onchange={(e) => (r.value = clampInt(e.currentTarget.value, 1, 365))}
                />
                <span class="unit">{r.value === 1 ? 'day' : 'days'}</span>
              {:else if r.kind === 'genreIs' || r.kind === 'genreIsNot'}
                {#if genres.length}
                  <select class="sel" aria-label="Genre" bind:value={r.text}>
                    {#each withCurrent(genres, r.text) as g (g)}<option value={g}>{g}</option>{/each}
                  </select>
                {:else}
                  <input class="txt" aria-label="Genre" placeholder="Genre" bind:value={r.text} />
                {/if}
              {:else if r.kind === 'sourceIs'}
                {@const id = ruleSourceId(r)}
                <select
                  class="sel"
                  aria-label="Source"
                  value={id}
                  onchange={(e) => {
                    r.text = e.currentTarget.value;
                    r.value = Number(e.currentTarget.value);
                  }}
                >
                  {#if !sources.some(([s]) => s === id)}<option value={id}>Source {id}</option>{/if}
                  {#each sources as [s, name] (s)}<option value={s}>{name}</option>{/each}
                </select>
              {:else if r.kind === 'trackerStatus'}
                <select
                  class="sel"
                  aria-label="Tracker status"
                  value={String(r.value)}
                  onchange={(e) => (r.value = Number(e.currentTarget.value))}
                >
                  {#each trackStatuses as s (s.value)}<option value={String(s.value)}>
                      {s.title}
                    </option>{/each}
                </select>
              {:else if r.kind === 'sourceStatus'}
                <select
                  class="sel"
                  aria-label="Publishing status"
                  value={String(r.value)}
                  onchange={(e) => (r.value = Number(e.currentTarget.value))}
                >
                  {#each sourceStatuses as s (s.value)}<option value={String(s.value)}>
                      {s.title}
                    </option>{/each}
                </select>
              {:else if r.kind === 'inCategory'}
                {#if !categoryNames.length && !r.text}
                  <span class="unit">You have no categories yet.</span>
                {:else}
                  <select class="sel" aria-label="Category" bind:value={r.text}>
                    {#each withCurrent(categoryNames, r.text) as c (c)}<option value={c}>{c}</option>{/each}
                  </select>
                {/if}
              {/if}
            </span>
            <IconButton
              icon="close"
              label="Remove rule"
              size="sm"
              onclick={() => (draft.rules = draft.rules.filter((_, j) => j !== i))}
            />
          </li>
        {/each}
        <li class="addrow">
          <select class="add" aria-label="Add rule" value="" onchange={(e) => addRule(e.currentTarget)}>
            <option value="" disabled>+ Add rule…</option>
            {#each smartRuleKinds as kind (kind)}<option value={kind}>{ruleTitles[kind]}</option>{/each}
          </select>
        </li>
      </ul>
    </section>

    <section>
      <h3 class="t-overline">Matches now</h3>
      <div class="matches">
        {#if !draft.rules.length}
          <span class="t-2">Add a rule to see what it matches.</span>
        {:else if !matching.length}
          <span class="t-2">No titles match yet.</span>
        {:else}
          <strong>{matching.length === 1 ? '1 title' : `${matching.length} titles`}</strong>
          {#each matching.slice(0, 5) as e (e.id)}<span class="m">
              {libraryTitle(e.title, 'manga')}
            </span>{/each}
          {#if matching.length > 5}<span class="t-2">and {matching.length - 5} more</span>{/if}
        {/if}
      </div>
    </section>

    <div class="end">
      {#if !isNew}
        {#if confirmingDelete}
          <Button
            variant="danger"
            onclick={() => {
              ondelete(draft.id);
              open = false;
            }}
          >
            Delete {draft.name || 'it'}
          </Button>
          <span class="t-2 t-footnote">The titles in it stay in your library.</span>
        {:else}
          <Button variant="ghost" icon="trash" onclick={() => (confirmingDelete = true)}>
            Delete smart category
          </Button>
        {/if}
      {/if}
      <span class="spacer"></span>
      <Button variant="secondary" onclick={() => (open = false)}>Cancel</Button>
      <Button variant="primary" disabled={!canSave} onclick={save}>Save</Button>
    </div>
  </div>
</Sheet>

<style>
  .ed {
    display: flex;
    flex-direction: column;
    gap: 16px;
  }
  section {
    display: flex;
    flex-direction: column;
    gap: 8px;
  }
  h3 {
    padding-left: 4px;
  }
  .presets {
    display: grid;
    grid-template-columns: 1fr 1fr;
    gap: 8px;
  }
  .preset {
    display: flex;
    flex-direction: column;
    gap: 2px;
    padding: 10px 12px;
    border: none;
    border-radius: var(--radius-md);
    background: var(--color-fill);
    text-align: left;
    cursor: pointer;
  }
  .preset:hover {
    background: var(--color-fill-2);
  }
  .pn {
    font-weight: 600;
    font-size: 14px;
  }
  .pd {
    font-size: 12px;
    color: var(--color-text-2);
  }
  .basics {
    gap: 10px;
  }
  .line {
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: 12px;
    font-size: 14px;
  }
  .rules {
    list-style: none;
    margin: 0;
    padding: 0;
    border-radius: var(--radius-lg);
    background: var(--color-card);
    box-shadow: 0 0 0 0.5px var(--color-hairline);
  }
  .rules li {
    border-bottom: 0.5px solid var(--color-separator);
  }
  .rules li:last-child {
    border-bottom: none;
  }
  .rule {
    display: flex;
    align-items: center;
    gap: 10px;
    min-height: 46px;
    padding: 6px 8px 6px 14px;
  }
  .rt {
    flex: 1;
    font-size: 14px;
    font-weight: 600;
  }
  .param {
    display: flex;
    align-items: center;
    gap: 6px;
  }
  .unit {
    font-size: 13px;
    color: var(--color-text-2);
  }
  .sel,
  .num,
  .txt {
    height: 30px;
    padding: 0 10px;
    border: none;
    border-radius: var(--radius-sm);
    background: var(--color-fill);
    color: var(--color-text);
    font: inherit;
    font-size: 13px;
  }
  .sel {
    max-width: 220px;
  }
  .num {
    width: 72px;
  }
  .txt {
    width: 160px;
  }
  .add {
    width: 100%;
    height: 42px;
    padding: 0 12px;
    border: none;
    border-radius: 0 0 var(--radius-lg) var(--radius-lg);
    background: none;
    font: inherit;
    text-align: left;
    font-size: 14px;
    font-weight: 500;
    color: var(--mode-accent, var(--color-primary));
    cursor: pointer;
  }
  .add:hover {
    background: var(--color-hover);
  }
  .matches {
    display: flex;
    flex-direction: column;
    gap: 3px;
    padding: 12px 14px;
    border-radius: var(--radius-lg);
    background: var(--color-card);
    box-shadow: 0 0 0 0.5px var(--color-hairline);
    font-size: 13.5px;
  }
  .m {
    white-space: nowrap;
    overflow: hidden;
    text-overflow: ellipsis;
  }
  .end {
    display: flex;
    align-items: center;
    gap: 8px;
    flex-wrap: wrap;
  }
  .spacer {
    flex: 1;
  }
</style>
