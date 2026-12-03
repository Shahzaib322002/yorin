<script lang="ts">
  import { flip } from 'svelte/animate';
  import { ui } from '$lib/stores/ui.svelte';
  import Icon from './Icon.svelte';
  import { pop } from './motion';
</script>

<div class="toasts" role="region" aria-label="Notifications" aria-live="polite">
  {#each ui.toasts as t (t.id)}
    <div
      class="toast {t.tone ?? 'default'}"
      animate:flip={{ duration: 240 }}
      in:pop={{ y: 24 }}
      out:pop={{ y: 8, duration: 180 }}
    >
      {#if t.icon}
        <span class="ic soft" class:bad-soft={t.tone === 'danger'}>
          <Icon name={t.icon} size={15} stroke={2} />
        </span>
      {:else if t.tone === 'success'}
        <span class="ic ok"><Icon name="check" size={14} stroke={2.6} /></span>
      {:else if t.tone === 'danger'}
        <span class="ic bad"><Icon name="info" size={14} stroke={2.4} /></span>
      {/if}
      <div class="text">
        <strong>{t.title}</strong>
        {#if t.detail}<span>{t.detail}</span>{/if}
      </div>
      {#if t.action}
        <button type="button" class="act" onclick={() => (t.action!.run(), ui.dismiss(t.id))}>
          {t.action.label}
        </button>
      {/if}
      <button type="button" class="x" aria-label="Dismiss" onclick={() => ui.dismiss(t.id)}>
        <Icon name="close" size={13} stroke={2.2} />
      </button>
    </div>
  {/each}
</div>

<style>
  .toasts {
    position: fixed;
    z-index: 900;
    bottom: 20px;
    left: 50%;
    transform: translateX(-50%);
    display: flex;
    flex-direction: column-reverse;
    align-items: center;
    gap: 8px;
    pointer-events: none;
  }
  .toast {
    pointer-events: auto;
    display: flex;
    align-items: center;
    gap: 12px;
    min-width: min(300px, calc(100vw - 32px));
    max-width: min(460px, calc(100vw - 32px));
    padding: 10px 10px 10px 16px;
    border-radius: 14px;
    background: color-mix(in srgb, var(--color-elevated) 86%, transparent);
    backdrop-filter: blur(24px) saturate(1.6);
    -webkit-backdrop-filter: blur(24px) saturate(1.6);
    box-shadow:
      var(--shadow-3),
      0 0 0 0.5px var(--color-separator);
  }
  .text {
    flex: 1;
    min-width: 0;
    overflow-wrap: anywhere;
    display: flex;
    flex-direction: column;
    font-size: 13px;
    line-height: 1.35;
  }
  .text span {
    color: var(--color-text-2);
  }
  .ic {
    display: grid;
    place-items: center;
    width: 22px;
    height: 22px;
    border-radius: 50%;
    color: #fff;
  }
  .ok {
    background: var(--color-success);
  }
  .soft {
    width: 30px;
    height: 30px;
    border-radius: 9px;
    color: var(--mode-accent, var(--color-primary));
    background: color-mix(in srgb, var(--mode-accent, var(--color-primary)) 15%, transparent);
  }
  .soft.bad-soft {
    color: var(--color-danger);
    background: color-mix(in srgb, var(--color-danger) 14%, transparent);
  }
  .bad {
    background: var(--color-danger);
  }
  .act {
    border: none;
    background: none;
    color: var(--color-accent-text);
    font-weight: 700;
    font-size: 13px;
    padding: 6px 8px;
    border-radius: 8px;
  }
  .act:hover {
    background: var(--color-hover);
  }
  .x {
    display: grid;
    place-items: center;
    width: 24px;
    height: 24px;
    border: none;
    border-radius: 50%;
    background: none;
    color: var(--color-text-3);
  }
  .x:hover {
    background: var(--color-hover);
    color: var(--color-text);
  }
</style>
