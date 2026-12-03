<script lang="ts">
  import '../app.css';
  import { afterNavigate } from '$app/navigation';
  import Footer from '$lib/components/Footer.svelte';
  import Header from '$lib/components/Header.svelte';
  import { observeReveals } from '$lib/reveal.ts';

  let { children } = $props();

  let stop: (() => void) | undefined;
  afterNavigate(() => {
    stop?.();
    stop = observeReveals();
  });
</script>

<div class="backdrop" aria-hidden="true"></div>
<Header />
<main id="main">
  {@render children()}
</main>
<Footer />

<style>
  /* The night sky behind every page: radial glows (not blur filters, which WebKit tiles) and a faint star field. */
  .backdrop {
    position: absolute;
    inset: 0 0 auto 0;
    height: min(1100px, 140vh);
    z-index: -1;
    pointer-events: none;
    background:
      radial-gradient(60% 50% at 18% 8%, var(--glow-a), transparent 70%),
      radial-gradient(40% 36% at 84% 14%, var(--glow-b), transparent 70%),
      radial-gradient(50% 40% at 60% 60%, var(--glow-c), transparent 70%);
    -webkit-mask-image: linear-gradient(#000 55%, transparent);
    mask-image: linear-gradient(#000 55%, transparent);
  }
  .backdrop::before {
    content: '';
    position: absolute;
    inset: 0;
    background-image:
      radial-gradient(1px 1px at 12% 22%, var(--star-dot), transparent 60%),
      radial-gradient(1px 1px at 28% 64%, var(--star-dot), transparent 60%),
      radial-gradient(1.5px 1.5px at 44% 12%, var(--star-dot), transparent 60%),
      radial-gradient(1px 1px at 63% 38%, var(--star-dot), transparent 60%),
      radial-gradient(1px 1px at 78% 8%, var(--star-dot), transparent 60%),
      radial-gradient(1.5px 1.5px at 88% 52%, var(--star-dot), transparent 60%),
      radial-gradient(1px 1px at 6% 48%, var(--star-dot), transparent 60%),
      radial-gradient(1px 1px at 52% 80%, var(--star-dot), transparent 60%),
      radial-gradient(1px 1px at 94% 30%, var(--star-dot), transparent 60%),
      radial-gradient(1px 1px at 36% 36%, var(--star-dot), transparent 60%);
    opacity: 0.8;
  }
  main {
    display: block;
    min-height: 60vh;
  }
</style>
