<script lang="ts">
  import ArrowLeft from '@lucide/svelte/icons/arrow-left';
  import ArrowRight from '@lucide/svelte/icons/arrow-right';
  import TriangleAlert from '@lucide/svelte/icons/triangle-alert';
  import { chapterLabel, missingChapters } from './navigation';
  import type { ReaderChapterInfo } from './types';

  /**
   * The page between two chapters (plan §4.1): what was finished, what comes next with its scanlator, and J2K's
   * gap warning when whole chapter numbers are skipped. `compact` is the short card at the top of the strip.
   */
  let {
    dir,
    from,
    to,
    compact = false,
    onopen,
    onexit,
  }: {
    dir: 'prev' | 'next';
    from: ReaderChapterInfo;
    to: ReaderChapterInfo | null;
    compact?: boolean;
    onopen?: () => void;
    onexit?: () => void;
  } = $props();

  const missing = $derived(missingChapters(from, to));
</script>

<div
  class="card"
  class:compact
  role="group"
  aria-label={dir === 'next' ? 'Next chapter' : 'Previous chapter'}
>
  {#if !compact}
    <p class="eyebrow">{dir === 'next' ? 'Finished' : 'Start of'}</p>
    <p class="current">{chapterLabel(from)}</p>
  {/if}
  {#if to}
    <div class="next">
      <span class="label">{dir === 'next' ? 'Next' : 'Previous'}</span>
      <strong>{chapterLabel(to)}</strong>
      {#if to.scanlator}<span class="meta">{to.scanlator}</span>{/if}
    </div>
    {#if missing > 0}
      <p class="gap">
        <TriangleAlert size={14} strokeWidth={2.4} />
        {missing === 1 ? '1 chapter' : `${missing} chapters`} missing between these
      </p>
    {/if}
    <button class="go" onclick={() => onopen?.()}>
      {#if dir === 'prev'}<ArrowLeft size={16} strokeWidth={2.4} />{/if}
      <span>{dir === 'next' ? 'Read next chapter' : 'Previous chapter'}</span>
      {#if dir === 'next'}<ArrowRight size={16} strokeWidth={2.4} />{/if}
    </button>
    {#if !compact}<p class="hint">
        {dir === 'next' ? 'Or keep turning · ]' : 'Or keep turning back · ['}
      </p>{/if}
  {:else}
    <div class="next">
      <strong>{dir === 'next' ? 'No next chapter' : 'This is the first chapter'}</strong>
      <span class="meta">{dir === 'next' ? "You're all caught up." : ''}</span>
    </div>
    {#if dir === 'next'}
      <button class="go" onclick={() => onexit?.()}><span>Back to the manga</span></button>
    {/if}
  {/if}
</div>

<style>
  .card {
    display: grid;
    justify-items: center;
    gap: 10px;
    width: min(420px, 90%);
    padding: 32px 28px;
    border-radius: 22px;
    background: rgb(20 20 24 / 0.9);
    border: 1px solid rgb(255 255 255 / 0.1);
    color: #fff;
    text-align: center;
    font-family: var(--font-sans);
    box-shadow: 0 20px 60px rgb(0 0 0 / 0.35);
  }
  .card.compact {
    grid-auto-flow: column;
    align-items: center;
    gap: 14px;
    padding: 14px 18px;
    width: auto;
    max-width: 90%;
  }
  .compact .next {
    justify-items: start;
    text-align: left;
  }
  p {
    margin: 0;
  }
  .eyebrow,
  .label {
    font: 600 11px/1 var(--font-sans);
    letter-spacing: 0.06em;
    text-transform: uppercase;
    color: rgb(255 255 255 / 0.5);
  }
  .current {
    font: 600 15px/1.3 var(--font-sans);
    color: rgb(255 255 255 / 0.75);
  }
  .next {
    display: grid;
    justify-items: center;
    gap: 5px;
    margin-top: 8px;
  }
  .compact .next {
    margin: 0;
  }
  strong {
    font: 700 19px/1.25 var(--font-sans);
  }
  .compact strong {
    font-size: 14px;
  }
  .meta {
    font: 500 12.5px/1.2 var(--font-sans);
    color: rgb(255 255 255 / 0.55);
  }
  .gap {
    display: inline-flex;
    align-items: center;
    gap: 6px;
    padding: 6px 10px;
    border-radius: 999px;
    background: color-mix(in srgb, var(--color-warning) 18%, transparent);
    color: var(--color-warning);
    font: 600 12px/1 var(--font-sans);
  }
  .go {
    display: inline-flex;
    align-items: center;
    gap: 8px;
    height: 38px;
    margin-top: 6px;
    padding: 0 16px;
    border: 0;
    border-radius: 999px;
    background: var(--mode-accent, var(--color-primary));
    color: var(--mode-on, #fff);
    font: 650 13.5px/1 var(--font-sans);
    cursor: pointer;
    transition: transform var(--dur-fast) var(--ease-spring);
  }
  .compact .go {
    margin: 0;
    height: 32px;
    background: rgb(255 255 255 / 0.12);
    color: #fff;
  }
  .go:hover {
    transform: translateY(-1px);
  }
  .go:active {
    transform: scale(0.97);
  }
  .hint {
    font: 500 11.5px/1 var(--font-sans);
    color: rgb(255 255 255 / 0.4);
  }
</style>
