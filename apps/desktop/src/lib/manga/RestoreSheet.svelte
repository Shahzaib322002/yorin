<script lang="ts">
  import Sheet from '$lib/ds/components/Sheet.svelte';
  import RestoreFlow from './RestoreFlow.svelte';
  import { backupUi, library } from './stores.svelte';

  /** The window-level restore sheet: opened from Settings, the palette, or by dropping a backup. */
  const close = () => (backupUi.restoreOpen = false);
</script>

<Sheet bind:open={backupUi.restoreOpen} label="Restore from backup" width={540}>
  {#if backupUi.restorePath}
    {#key backupUi.restorePath}
      <RestoreFlow
        path={backupUi.restorePath}
        oncancel={close}
        onpick={() => void backupUi.openRestore()}
        ondone={() => {
          close();
          void library.load();
        }}
      />
    {/key}
  {/if}
</Sheet>
