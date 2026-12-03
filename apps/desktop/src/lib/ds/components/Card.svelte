<script lang="ts">
  import type { Snippet } from 'svelte';
  let {
    padding = 16,
    radius = 'lg',
    interactive = false,
    glass = false,
    class: className = '',
    children,
  }: {
    padding?: number;
    radius?: 'md' | 'lg' | 'xl';
    interactive?: boolean;
    glass?: boolean;
    class?: string;
    children: Snippet;
  } = $props();
</script>

<div
  class="card {className}"
  class:interactive
  class:glass
  style:padding="{padding}px"
  style:--r="var(--radius-{radius})"
>
  {@render children()}
</div>

<style>
  .card {
    background: var(--color-card);
    border-radius: var(--r);
    box-shadow: 0 0 0 0.5px var(--color-hairline);
  }
  .glass {
    background: color-mix(in srgb, var(--color-card) 72%, transparent);
    backdrop-filter: blur(24px) saturate(1.5);
    -webkit-backdrop-filter: blur(24px) saturate(1.5);
  }
  .interactive {
    transition:
      transform var(--dur-base) var(--ease-out),
      box-shadow var(--dur-base);
  }
  .interactive:hover {
    transform: translateY(-1px);
    box-shadow:
      var(--shadow-2),
      0 0 0 0.5px var(--color-hairline);
  }
</style>
