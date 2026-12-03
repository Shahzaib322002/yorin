<script lang="ts">
  import type { HTMLInputAttributes } from 'svelte/elements';
  type Props = HTMLInputAttributes & { label: string; hint?: string; value?: string };
  let { label, hint, value = $bindable(''), id, ...rest }: Props = $props();
  const uid = $props.id();
  const fieldId = $derived(id ?? `tf-${uid}`);
</script>

<label class="field" for={fieldId}>
  <span class="lbl">{label}</span>
  <input id={fieldId} bind:value {...rest} />
  {#if hint}<span class="hint">{hint}</span>{/if}
</label>

<style>
  .field {
    display: flex;
    flex-direction: column;
    gap: 6px;
  }
  .lbl {
    font-size: 13px;
    font-weight: 600;
    color: var(--color-text-2);
  }
  input {
    height: 36px;
    padding: 0 12px;
    border-radius: var(--radius-sm);
    border: none;
    background: var(--color-fill);
    box-shadow: inset 0 0 0 1px transparent;
    transition:
      box-shadow var(--dur-fast),
      background var(--dur-fast);
  }
  input::placeholder {
    color: var(--color-text-3);
  }
  input:focus {
    background: var(--color-card);
    box-shadow:
      inset 0 0 0 1px var(--color-primary),
      0 0 0 3px var(--color-primary-soft);
  }
  .hint {
    font-size: 12px;
    color: var(--color-text-3);
  }
</style>
