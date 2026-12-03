<script lang="ts">
  import { page } from '$app/state';
  import { settingsPages, type SettingsPageId } from '$lib/commands';
  import SettingsView from '$lib/settings/SettingsView.svelte';

  const section = $derived(
    (settingsPages.find((p) => p.id === page.params.section)?.id ?? 'general') as SettingsPageId,
  );
</script>

<SettingsView {section} />
