<script lang="ts">
  import Button from '$lib/ds/components/Button.svelte';
  import IconButton from '$lib/ds/components/IconButton.svelte';
  import Segmented from '$lib/ds/components/Segmented.svelte';
  import Sheet from '$lib/ds/components/Sheet.svelte';
  import TextField from '$lib/ds/components/TextField.svelte';
  import Toggle from '$lib/ds/components/Toggle.svelte';
  import { newSmartCategory, type SmartContext } from '$lib/manga/smart';
  import { libraryTitle } from '$lib/tracking/titles';
  import {
    matchesVideoSmart,
    videoRule,
    videoRuleKinds,
    videoRuleTitles,
    videoSmartPresets,
    videoTakesDays,
    type VideoRuleKind,
    type VideoSmartCategory,
  } from './library-view';
  import type { MediaLibraryEntry } from './types';

  /**
   * Creating or editing one Anime or Movies & TV smart category: presets for a new one, name, all/any, Show in
   * library, the video rules, and a live count of the titles it would hold (the manga editor's layout).
   */
  let {
    open = $bindable(false),
    category,
    isNew,
    entries,
    categoryNames,
    ctx,
    onsave,
    ondelete,
  }: {
    open?: boolean;
    category: VideoSmartCategory;
    isNew: boolean;
    entries: MediaLibraryEntry[];
    categoryNames: string[];
    ctx: SmartContext;
    onsave: (c: VideoSmartCategory) => void;
    ondelete: (id: string) => void;
  } = $props();

  let draft = $state<VideoSmartCategory>(newSmartCategory<VideoRuleKind>());
  let confirmingDelete = $state(false);
  $effect(() => {
    if (open) {
      draft = structuredClone($state.snapshot(category));
      confirmingDelete = false;
    }
  });

  const matching = $derived(entries.filter((e) => matchesVideoSmart(e, draft, ctx)));
  const canSave = $derived(draft.name.trim().length > 0 && draft.rules.length > 0);
  const withCurrent = (values: string[], current: string) =>
    !current || values.includes(current) ? values : [current, ...values];
  const clampInt = (v: string, min: number, max: number) =>
    Math.min(max, Math.max(min, Math.round(Number(v) || min)));

  function addRule(select: HTMLSelectElement) {
    const kind = select.value as VideoRuleKind;
    select.value = '';
    if (!kind) return;
    draft.rules = [
      ...draft.rules,
      videoRule(kind, undefined, kind === 'inCategory' ? (categoryNames[0] ?? '') : ''),
    ];
  }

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
          {#each videoSmartPresets() as p (p.category.name)}
            <button
              type="button"
              class="preset"
              onclick={() => {
                draft.name = p.category.name;
                draft.matchAll = p.category.matchAll;
                draft.rules = p.category.rules;
              }}
            >
              <span class="pn">{p.category.name}</span>
              <span class="pd">{p.description}</span>
            </button>
          {/each}
        </div>
      </section>
    {/if}

    <section class="basics">
      <TextField label="Name" bind:value={draft.name} placeholder="Ready to binge" data-autofocus />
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
            <span class="rt">{videoRuleTitles[r.kind]}</span>
            <span class="param">
              {#if r.kind === 'unwatchedAtLeast'}
                <input
                  class="num"
                  type="number"
                  min="1"
                  max="999"
                  aria-label="Episodes"
                  value={r.value}
                  onchange={(e) => (r.value = clampInt(e.currentTarget.value, 1, 999))}
                />
                <span class="unit">episodes</span>
              {:else if videoTakesDays(r.kind)}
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
            {#each videoRuleKinds as kind (kind)}<option value={kind}>{videoRuleTitles[kind]}</option>{/each}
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
              {libraryTitle(e.title, e.kind)}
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
  .num {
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
