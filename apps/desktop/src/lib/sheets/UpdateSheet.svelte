<script lang="ts">
  import Button from '$lib/ds/components/Button.svelte';
  import Icon from '$lib/ds/components/Icon.svelte';
  import ProgressBar from '$lib/ds/components/ProgressBar.svelte';
  import ProgressRing from '$lib/ds/components/ProgressRing.svelte';
  import Sheet from '$lib/ds/components/Sheet.svelte';
  import CrescentO from '$lib/ds/brand/CrescentO.svelte';
  import { ui } from '$lib/stores/ui.svelte';
  import { boldSegments, updater } from '$lib/updater/updater.svelte';

  /** Update available → downloading (progress) → restart. Also shows "checking", "up to date" and errors. */
  const s = $derived(updater.state);
  const mb = (n: number) => (n / 1_000_000).toFixed(1);
</script>

<Sheet bind:open={ui.updateOpen} label="Software update" width={460}>
  <div class="up">
    <div class="icon">
      <CrescentO size={76} glow />
      {#if s.kind === 'downloading'}
        <span class="ring">
          <ProgressRing
            value={s.total ? s.received / s.total : 0}
            size={34}
            stroke={3.5}
            color="var(--color-primary)"
          />
        </span>
      {:else if s.kind === 'ready' || s.kind === 'current'}
        <span class="badge ok"><Icon name="check" size={16} stroke={3} /></span>
      {:else if s.kind === 'available'}
        <span class="badge"><Icon name="download" size={15} stroke={2.6} /></span>
      {/if}
    </div>

    {#if s.kind === 'checking' || s.kind === 'idle'}
      <h2 class="t-title3">Checking for updates…</h2>
      <ProgressRing value={0} indeterminate size={22} stroke={2.5} />
    {:else if s.kind === 'current'}
      <h2 class="t-title3">Yorin is up to date</h2>
      <p class="t-2">You have the latest version. Yorin checks again every 6 hours.</p>
      <Button variant="secondary" full onclick={() => ((ui.updateOpen = false), updater.dismiss())}>
        OK
      </Button>
    {:else if s.kind === 'available'}
      <h2 class="t-title3">Yorin {s.version} is available</h2>
      <p class="t-2 meta">
        {s.date
          ? new Date(s.date).toLocaleDateString('en-GB', { day: 'numeric', month: 'long', year: 'numeric' })
          : ''}{s.size ? ` · ${s.size}` : ''}
      </p>
      {#if s.notes.length}
        <ul class="notes">
          {#each s.notes as n, i (i)}<li style:animation-delay="{50 * i}ms">
              {#each boldSegments(n) as seg, j (j)}{#if seg.bold}<b>
                    {seg.text}
                  </b>{:else}{seg.text}{/if}{/each}
            </li>{/each}
        </ul>
      {/if}
      <div class="actions">
        <Button variant="ghost" onclick={() => (ui.updateOpen = false)}>Later</Button>
        <Button variant="primary" icon="download" onclick={() => updater.install()}>Install update</Button>
      </div>
    {:else if s.kind === 'downloading'}
      <h2 class="t-title3">Downloading Yorin {s.version}</h2>
      <div class="dl">
        <ProgressBar
          value={s.total ? s.received / s.total : 0}
          height={6}
          color="var(--color-primary)"
          label="Download progress"
        />
        <span class="t-footnote t-2 tabular">{mb(s.received)} of {mb(s.total)} MB</span>
      </div>
      <p class="t-footnote t-3">You can keep using Yorin while it downloads.</p>
      <Button variant="ghost" onclick={() => (ui.updateOpen = false)}>Hide</Button>
    {:else if s.kind === 'ready'}
      <h2 class="t-title3">Ready to install</h2>
      <p class="t-2">Yorin {s.version} is downloaded. Restart to finish; your place is saved.</p>
      <div class="actions">
        <Button variant="ghost" onclick={() => (ui.updateOpen = false)}>Restart later</Button>
        <Button variant="primary" icon="refresh" onclick={() => updater.restart()}>Restart now</Button>
      </div>
    {:else if s.kind === 'error'}
      <h2 class="t-title3">Couldn't check for updates</h2>
      <p class="t-2 err">{s.message}</p>
      <div class="actions">
        <Button variant="ghost" onclick={() => ((ui.updateOpen = false), updater.dismiss())}>Close</Button>
        <Button variant="secondary" icon="retry" onclick={() => updater.check()}>Try again</Button>
      </div>
    {/if}
  </div>
</Sheet>

<style>
  .up {
    display: flex;
    flex-direction: column;
    align-items: center;
    text-align: center;
    gap: 12px;
  }
  .icon {
    position: relative;
    margin: 6px 0 8px;
  }
  .ring,
  .badge {
    position: absolute;
    right: -10px;
    bottom: -8px;
    border-radius: 50%;
    background: var(--color-bg);
    padding: 3px;
  }
  .badge {
    display: grid;
    place-items: center;
    width: 30px;
    height: 30px;
    padding: 0;
    color: var(--color-on-primary);
    background: var(--color-primary);
    box-shadow: 0 0 0 3px var(--color-bg);
    animation: yorin-fade-up var(--dur-page) var(--ease-spring);
  }
  .badge.ok {
    background: var(--color-success);
    color: #fff;
  }
  .meta {
    margin-top: -6px;
    font-size: 13px;
  }
  .notes {
    width: 100%;
    margin: 4px 0;
    padding: 14px 16px 14px 34px;
    border-radius: var(--radius-lg);
    background: var(--color-card);
    text-align: left;
    font-size: 13.5px;
    line-height: 1.5;
    display: flex;
    flex-direction: column;
    gap: 6px;
  }
  .notes li {
    animation: yorin-fade-up 0.45s var(--ease-spring) both;
  }
  .notes li::marker {
    color: var(--color-text-3);
  }
  .actions {
    display: flex;
    gap: 8px;
    justify-content: flex-end;
    width: 100%;
    margin-top: 6px;
  }
  .dl {
    width: 100%;
    display: flex;
    flex-direction: column;
    gap: 8px;
    align-items: center;
    padding: 6px 0;
  }
  .err {
    font-family: var(--font-mono);
    font-size: 12px;
    word-break: break-word;
  }
</style>
