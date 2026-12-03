<script lang="ts">
  import { windowControls } from './window';
  /** Windows-style caption buttons for the frameless window (macOS keeps its native traffic lights). */
</script>

<div class="caption" role="group" aria-label="Window">
  <button type="button" aria-label="Minimize" onclick={windowControls.minimize}>
    <svg width="10" height="10" viewBox="0 0 10 10"><path d="M0 5h10" stroke="currentColor" /></svg>
  </button>
  <button type="button" aria-label="Maximize" onclick={windowControls.toggleMaximize}>
    <svg width="10" height="10" viewBox="0 0 10 10">
      <rect x=".5" y=".5" width="9" height="9" rx="1" fill="none" stroke="currentColor" />
    </svg>
  </button>
  <button type="button" class="close" aria-label="Close" onclick={windowControls.close}>
    <svg width="10" height="10" viewBox="0 0 10 10">
      <path d="M0 0l10 10M10 0L0 10" stroke="currentColor" />
    </svg>
  </button>
</div>

<style>
  .caption {
    display: flex;
    align-self: flex-start;
    height: 36px;
    margin-right: calc(var(--page-x-bar) * -1);
  }
  button {
    width: 46px;
    height: 36px;
    display: grid;
    place-items: center;
    border: none;
    background: none;
    color: var(--color-text);
    transition: background var(--dur-fast);
  }
  button:hover {
    background: var(--color-hover);
  }
  .close:hover {
    background: #c42b1c;
    color: #fff;
  }
</style>
