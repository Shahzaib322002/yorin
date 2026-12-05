<script lang="ts">
  import { errorText } from '$lib/api';
  import { commands } from '$lib/ipc/bindings';
  import Button from '$lib/ds/components/Button.svelte';
  import Sheet from '$lib/ds/components/Sheet.svelte';
  import Toggle from '$lib/ds/components/Toggle.svelte';
  import { ui } from '$lib/stores/ui.svelte';

  /**
   * An Aidoku source's settings, from the source's own definition (`settings.json` and `get_settings`, like iOS
   * AixSettings): choices, switches, steppers, segments and text. Each change is saved at once; the source reads
   * it on its next call. Buttons, links and logins aren't offered here.
   */
  type Option = { value: string | number; title: string };
  type Setting = {
    key: string;
    title: string;
    kind: 'select' | 'multi-select' | 'toggle' | 'stepper' | 'segment' | 'text' | 'list' | 'unsupported';
    value: unknown;
    options?: Option[];
    subtitle?: string | null;
    placeholder?: string | null;
    secure?: boolean;
    min?: number;
    max?: number;
    step?: number;
  };

  let {
    open = $bindable(false),
    sourceId,
    name,
  }: { open?: boolean; sourceId: string; name: string } = $props();

  let settings = $state<Setting[] | null>(null);
  let error = $state<string | null>(null);

  $effect(() => {
    if (!open) return;
    settings = null;
    error = null;
    commands
      .aidokuSettings(sourceId)
      .then((json) => (settings = JSON.parse(json) as Setting[]))
      .catch((e) => (error = errorText(e)));
  });

  const shown = $derived((settings ?? []).filter((s) => s.kind !== 'unsupported' && s.kind !== 'list'));

  async function save(s: Setting, value: unknown) {
    s.value = value;
    try {
      await commands.aidokuSettingSet(sourceId, s.key, JSON.stringify(value));
    } catch (e) {
      ui.toast({ title: `Couldn't save ${s.title}`, detail: errorText(e), tone: 'danger' });
    }
  }

  function toggleIn(list: unknown, value: string): string[] {
    const current = Array.isArray(list) ? (list as string[]) : [];
    return current.includes(value) ? current.filter((v) => v !== value) : [...current, value];
  }
</script>

<Sheet bind:open label="{name} settings" width={520}>
  <h2 class="t-title3">{name}</h2>
  <p class="t-footnote t-3 lead">Settings this source offers. Changes apply to its next page or search.</p>
  {#if error}
    <p class="err" role="alert">{error}</p>
  {:else if !settings}
    <p class="t-footnote t-3">Loading…</p>
  {:else if !shown.length}
    <p class="t-footnote t-3">This source has no settings Yorin can show.</p>
  {:else}
    <div class="list">
      {#each shown as s (s.key)}
        <div class="row" class:stack={s.kind === 'multi-select' || s.kind === 'text'}>
          <span class="main">
            <span class="name">{s.title}</span>
            {#if s.subtitle}<span class="sub">{s.subtitle}</span>{/if}
          </span>
          {#if s.kind === 'toggle'}
            <Toggle label={s.title} checked={s.value === true} onchange={(v) => save(s, v)} />
          {:else if s.kind === 'select' || s.kind === 'segment'}
            <select
              aria-label={s.title}
              value={String(s.value ?? '')}
              onchange={(e) => {
                const v = e.currentTarget.value;
                void save(s, s.kind === 'segment' ? Number(v) : v);
              }}
            >
              {#each s.options ?? [] as o (o.value)}<option value={String(o.value)}>{o.title}</option>{/each}
            </select>
          {:else if s.kind === 'stepper'}
            <input
              type="number"
              aria-label={s.title}
              min={s.min}
              max={s.max}
              step={s.step}
              value={Number(s.value ?? s.min ?? 0)}
              onchange={(e) => void save(s, Number(e.currentTarget.value))}
            />
          {:else if s.kind === 'multi-select'}
            <div class="chips">
              {#each s.options ?? [] as o (o.value)}
                {@const on = Array.isArray(s.value) && (s.value as string[]).includes(String(o.value))}
                <button
                  type="button"
                  class="chip"
                  class:on
                  aria-pressed={on}
                  onclick={() => void save(s, toggleIn(s.value, String(o.value)))}
                >
                  {o.title}
                </button>
              {/each}
            </div>
          {:else if s.kind === 'text'}
            <input
              type={s.secure ? 'password' : 'text'}
              aria-label={s.title}
              placeholder={s.placeholder ?? ''}
              value={typeof s.value === 'string' ? s.value : ''}
              onchange={(e) => void save(s, e.currentTarget.value)}
            />
          {/if}
        </div>
      {/each}
    </div>
  {/if}
  <div class="foot"><Button variant="primary" onclick={() => (open = false)}>Done</Button></div>
</Sheet>

<style>
  .lead {
    margin: 4px 0 14px;
  }
  .list {
    display: flex;
    flex-direction: column;
    background: var(--color-card);
    border-radius: var(--radius-lg);
    box-shadow: 0 0 0 0.5px var(--color-hairline);
    overflow: hidden;
  }
  .row {
    display: flex;
    align-items: center;
    gap: 12px;
    min-height: 48px;
    padding: 8px 14px;
    border-bottom: 0.5px solid var(--color-separator);
  }
  .row:last-child {
    border-bottom: none;
  }
  .row.stack {
    flex-direction: column;
    align-items: stretch;
  }
  .main {
    flex: 1;
    min-width: 0;
    display: flex;
    flex-direction: column;
  }
  .name {
    font-weight: 600;
  }
  .sub {
    font-size: 12.5px;
    color: var(--color-text-2);
  }
  select,
  input {
    height: 32px;
    padding: 0 10px;
    border: none;
    border-radius: 8px;
    background: var(--color-fill);
    color: var(--color-text);
    font: inherit;
  }
  input[type='number'] {
    width: 90px;
  }
  .chips {
    display: flex;
    flex-wrap: wrap;
    gap: 6px;
  }
  .chip {
    height: 28px;
    padding: 0 10px;
    border: none;
    border-radius: 14px;
    background: var(--color-fill);
    color: var(--color-text);
    font: inherit;
    font-size: 13px;
    cursor: pointer;
  }
  .chip.on {
    background: var(--mode-accent, var(--color-accent));
    color: white;
  }
  .err {
    color: var(--color-danger);
  }
  .foot {
    display: flex;
    justify-content: flex-end;
    margin-top: 16px;
  }
</style>
