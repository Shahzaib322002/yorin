<script lang="ts">
  let {
    checked = $bindable(false),
    label,
    disabled = false,
    onchange,
  }: { checked?: boolean; label: string; disabled?: boolean; onchange?: (v: boolean) => void } = $props();
</script>

<button
  type="button"
  role="switch"
  class="sw"
  aria-checked={checked}
  aria-label={label}
  {disabled}
  onclick={() => {
    checked = !checked;
    onchange?.(checked);
  }}
>
  <span class="knob"></span>
</button>

<style>
  .sw {
    position: relative;
    flex: none;
    width: 42px;
    height: 25px;
    border-radius: 13px;
    border: none;
    padding: 0;
    background: var(--color-fill-2);
    transition: background var(--dur-base) var(--ease-out);
  }
  .sw[aria-checked='true'] {
    background: var(--sw-on, var(--sys-green));
  }
  .sw:disabled {
    opacity: 0.4;
  }
  .knob {
    position: absolute;
    top: 2px;
    left: 2px;
    width: 21px;
    height: 21px;
    border-radius: 50%;
    background: #fff;
    box-shadow:
      0 2px 4px rgb(0 0 0 / 0.18),
      0 0 0 0.5px rgb(0 0 0 / 0.04);
    transition: transform var(--dur-slow) var(--ease-spring);
  }
  .sw[aria-checked='true'] .knob {
    transform: translateX(17px);
  }
  .sw:active:not(:disabled) .knob {
    width: 25px;
  }
  .sw[aria-checked='true']:active:not(:disabled) .knob {
    transform: translateX(13px);
  }
</style>
