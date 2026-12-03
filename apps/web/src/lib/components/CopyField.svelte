<script lang="ts">
  import Icon from './Icon.svelte';

  /** A read-only value with a Copy button (the value stays selectable without JS). */
  let { value, label }: { value: string; label: string } = $props();
  let copied = $state(false);
  let timer: ReturnType<typeof setTimeout> | undefined;

  async function copy() {
    try {
      await navigator.clipboard.writeText(value);
      copied = true;
      clearTimeout(timer);
      timer = setTimeout(() => (copied = false), 1800);
    } catch {
      /* clipboard blocked: the text can still be selected by hand */
    }
  }
</script>

<div class="field">
  <code aria-label={label}>{value}</code>
  <button type="button" onclick={copy} aria-label="Copy {label}">
    <Icon name={copied ? 'check' : 'copy'} size={16} />
    <span aria-live="polite">{copied ? 'Copied' : 'Copy'}</span>
  </button>
</div>

<style>
  .field {
    display: flex;
    align-items: center;
    gap: var(--space-2);
    padding: 6px 6px 6px 12px;
    border-radius: var(--radius-md);
    background: var(--color-fill);
    border: 1px solid var(--color-hairline);
    min-width: 0;
  }
  code {
    flex: 1;
    min-width: 0;
    padding: 0;
    background: none;
    font-size: 13px;
    color: var(--color-text-2);
    white-space: nowrap;
    overflow: hidden;
    text-overflow: ellipsis;
    user-select: all;
  }
  button {
    display: inline-flex;
    align-items: center;
    gap: 6px;
    flex: none;
    height: 32px;
    padding: 0 12px;
    border: 0;
    border-radius: var(--radius-sm);
    background: var(--color-card-solid);
    font-size: 13px;
    font-weight: 600;
    cursor: pointer;
  }
  button:hover {
    background: var(--color-elevated);
  }
</style>
