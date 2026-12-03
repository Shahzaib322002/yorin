<script lang="ts">
  import type { Snippet } from 'svelte';
  /** A small count or status label ("3 new", "Airing"). Always carries readable text for screen readers. */
  let {
    tone = 'primary',
    children,
  }: { tone?: 'primary' | 'neutral' | 'mode' | 'success' | 'danger' | 'glass'; children: Snippet } = $props();
</script>

<span class="badge {tone}">{@render children()}</span>

<style>
  .badge {
    display: inline-flex;
    align-items: center;
    gap: 4px;
    height: 20px;
    padding: 0 7px;
    border-radius: var(--radius-pill);
    font-size: 11px;
    font-weight: 700;
    letter-spacing: 0.01em;
    font-variant-numeric: tabular-nums;
    white-space: nowrap;
  }
  .primary {
    background: var(--color-primary);
    color: var(--color-on-primary);
  }
  .mode {
    background: var(--mode-accent, var(--color-primary));
    color: #fff;
  }
  .neutral {
    background: var(--color-fill-2);
    color: var(--color-text-2);
  }
  .success {
    background: color-mix(in srgb, var(--color-success) 18%, transparent);
    color: var(--color-success);
  }
  .danger {
    background: color-mix(in srgb, var(--color-danger) 16%, transparent);
    color: var(--color-danger);
  }
  .glass {
    background: rgb(0 0 0 / 0.42);
    color: #fff;
    backdrop-filter: blur(12px);
    -webkit-backdrop-filter: blur(12px);
  }
</style>
