<script lang="ts">
  import Button from '$lib/ds/components/Button.svelte';
  import IconButton from '$lib/ds/components/IconButton.svelte';
  import type { Title } from '$lib/types/title';
  import { ui } from '$lib/stores/ui.svelte';

  /** One primary action per surface (plan §1.12 #8); the rest are quiet icons. */
  let { item, primary, glass = false }: { item: Title; primary: string; glass?: boolean } = $props();
  const video = $derived(item.kind !== 'manga');
  let inLibrary = $derived(item.inLibrary);
</script>

<div class="actions">
  <Button
    variant="mode"
    size="lg"
    icon={video ? 'play' : 'manga'}
    onclick={() =>
      ui.toast({
        title: video ? 'The player arrives in M2' : 'The reader arrives in M1',
        detail: item.title,
      })}
  >
    {primary}
  </Button>
  <Button
    variant={glass ? 'glass' : 'secondary'}
    size="lg"
    icon={inLibrary ? 'check' : 'plus'}
    onclick={() => {
      inLibrary = !inLibrary;
      ui.toast({
        title: inLibrary ? 'Added to library' : 'Removed from library',
        detail: item.title,
        action: { label: 'Undo', run: () => (inLibrary = !inLibrary) },
      });
    }}
  >
    {inLibrary ? 'In library' : 'Add to library'}
  </Button>
  <IconButton
    icon="refresh"
    label="Tracking"
    shortcut="T"
    size="lg"
    variant={glass ? 'glass' : 'filled'}
    onclick={() => ui.toast({ title: 'Trackers arrive in M3' })}
  />
  <IconButton
    icon="download"
    label="Download"
    size="lg"
    variant={glass ? 'glass' : 'filled'}
    onclick={() => ui.toast({ title: 'Downloads arrive in M4' })}
  />
  <IconButton icon="more" label="More" size="lg" variant={glass ? 'glass' : 'filled'} />
</div>

<style>
  .actions {
    display: flex;
    align-items: center;
    gap: 10px;
    flex-wrap: wrap;
  }
</style>
