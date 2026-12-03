<script lang="ts">
  import Kbd from '$lib/ds/components/Kbd.svelte';
  import Sheet from '$lib/ds/components/Sheet.svelte';
  import { ui } from '$lib/stores/ui.svelte';

  /** The keyboard map (plan §1.4), the parts M0 implements. */
  const groups = [
    {
      name: 'Anywhere',
      items: [
        ['Mod+K', 'Search or jump to'],
        ['Mod+1', 'Home … Mod+6 Downloads'],
        ['Alt+1', 'Manga · Alt+2 Anime · Alt+3 Movies & TV'],
        ['Mod+[', 'Back'],
        ['Mod+]', 'Forward'],
        ['Mod+,', 'Settings'],
        ['Mod+\\', 'Toggle sidebar'],
        ['Shift+Mod+L', 'Light / dark'],
        ['Mod+F', 'Search'],
      ],
    },
    {
      name: 'Lists and grids',
      items: [
        ['ArrowRight', 'Move between titles'],
        ['Enter', 'Open'],
        ['Shift+F10', 'Context menu'],
        ['Escape', 'Close a sheet or menu'],
      ],
    },
  ];
</script>

<Sheet bind:open={ui.shortcutsOpen} label="Keyboard shortcuts" width={560}>
  <h2 class="t-title3">Keyboard shortcuts</h2>
  <div class="cols">
    {#each groups as g (g.name)}
      <section>
        <h3 class="t-overline">{g.name}</h3>
        {#each g.items as [combo, label] (label)}
          <div class="row"><span>{label}</span><Kbd combo={combo!} /></div>
        {/each}
      </section>
    {/each}
  </div>
</Sheet>

<style>
  .cols {
    display: grid;
    gap: 20px;
    margin-top: 16px;
  }
  section {
    display: flex;
    flex-direction: column;
    gap: 2px;
  }
  h3 {
    margin-bottom: 6px;
  }
  .row {
    display: flex;
    justify-content: space-between;
    align-items: center;
    height: 32px;
    font-size: 14px;
    border-bottom: 0.5px solid var(--color-separator);
  }
</style>
