<script lang="ts">
  import { formatCombo } from '$lib/keys/combo';
  import { isMac } from '$lib/platform';
  let { combo }: { combo: string } = $props();
</script>

<kbd>{formatCombo(combo, isMac)}</kbd>

<style>
  kbd {
    display: inline-flex;
    align-items: center;
    height: 20px;
    padding: 0 6px;
    border-radius: 5px;
    background: var(--color-fill);
    box-shadow: inset 0 -1px 0 var(--color-separator);
    color: var(--color-text-2);
    font-family: inherit;
    font-size: 11px;
    font-weight: 600;
    letter-spacing: 0.02em;
    white-space: nowrap;
  }
</style>
