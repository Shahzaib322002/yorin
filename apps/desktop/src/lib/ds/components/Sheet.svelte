<script lang="ts">
  import type { Snippet } from 'svelte';
  import { keys } from '$lib/keys/scopes.svelte';
  import { fadeFast, pop } from './motion';
  import { portal } from './portal';

  /**
   * A centred modal sheet (the desktop form of the iOS form sheet): dims and blurs the window, traps focus,
   * closes on Escape or a click outside, and pushes a modal key scope so page shortcuts pause. It lives in
   * `<body>` (portal), so a clipping or isolated ancestor can never cut it off, and scrolls inside when tall.
   */
  let {
    open = $bindable(false),
    label,
    width = 520,
    dismissible = true,
    padded = true,
    onclose,
    children,
  }: {
    open?: boolean;
    label: string;
    width?: number;
    dismissible?: boolean;
    padded?: boolean;
    onclose?: () => void;
    children: Snippet;
  } = $props();

  let panel = $state<HTMLDivElement>();
  let returnFocus: HTMLElement | null = null;

  function close() {
    if (!dismissible) return;
    open = false;
    onclose?.();
  }

  $effect(() => {
    if (!open) return;
    returnFocus = document.activeElement as HTMLElement | null;
    const pop = keys.push('sheet', [{ combo: 'Escape', run: close, inInputs: true }], { modal: true });
    queueMicrotask(() => {
      // Focus the panel itself (no stray focus ring) unless something asks for it with [data-autofocus].
      (panel?.querySelector<HTMLElement>('[data-autofocus]') ?? panel)?.focus();
    });
    return () => {
      pop();
      returnFocus?.focus?.();
    };
  });

  function trap(e: KeyboardEvent) {
    if (e.key !== 'Tab' || !panel) return;
    const items = [
      ...panel.querySelectorAll<HTMLElement>(
        'button:not(:disabled), [href], input, select, textarea, [tabindex]:not([tabindex="-1"])',
      ),
    ].filter((el) => el.offsetParent !== null);
    if (!items.length) return;
    const first = items[0]!;
    const last = items[items.length - 1]!;
    if (e.shiftKey && document.activeElement === first) {
      e.preventDefault();
      last.focus();
    } else if (!e.shiftKey && document.activeElement === last) {
      e.preventDefault();
      first.focus();
    }
  }
</script>

{#if open}
  <div class="layer" use:portal>
    <div class="scrim" transition:fadeFast role="presentation" onclick={close}></div>
    <div class="wrap" role="presentation">
      <div
        bind:this={panel}
        class="sheet"
        class:padded
        role="dialog"
        aria-modal="true"
        aria-label={label}
        tabindex="-1"
        style:--w="{width}px"
        transition:pop
        onkeydown={trap}
      >
        {@render children()}
      </div>
    </div>
  </div>
{/if}

<style>
  .scrim {
    position: fixed;
    inset: 0;
    z-index: 200;
    background: var(--color-overlay);
    backdrop-filter: blur(6px) saturate(1.2);
    -webkit-backdrop-filter: blur(6px) saturate(1.2);
  }
  .wrap {
    position: fixed;
    inset: 0;
    z-index: 201;
    display: grid;
    place-items: center;
    padding: clamp(24px, 6vh, 48px) 16px 16px;
    pointer-events: none;
  }
  .sheet {
    pointer-events: auto;
    position: relative;
    width: min(var(--w), 100%);
    max-height: min(760px, calc(100vh - clamp(40px, 8vh, 64px)));
    display: flex;
    flex-direction: column;
    overflow: auto;
    overscroll-behavior: contain;
    border-radius: var(--radius-xl);
    background: var(--color-bg);
    box-shadow:
      var(--shadow-3),
      0 0 0 0.5px var(--color-separator);
  }
  .sheet:focus-visible {
    outline: none;
  }
  .sheet.padded {
    padding: clamp(18px, 3vh, 28px);
  }
  .layer {
    display: contents;
  }
</style>
