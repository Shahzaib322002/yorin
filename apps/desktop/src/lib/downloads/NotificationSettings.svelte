<script lang="ts">
  import Button from '$lib/ds/components/Button.svelte';
  import Group from '$lib/ds/components/Group.svelte';
  import ListRow from '$lib/ds/components/ListRow.svelte';
  import Segmented from '$lib/ds/components/Segmented.svelte';
  import Toggle from '$lib/ds/components/Toggle.svelte';
  import { commands } from '$lib/ipc/bindings';
  import { isTauri } from '$lib/platform';
  import { downloads } from './store.svelte';

  /** Settings › Notifications (plan §1.7) and the tray icon. */
  const n = $derived(downloads.prefs.notifications);
  $effect(() => downloads.start());

  const rows = [
    ['newChapters', 'New chapters', 'Grouped: "3 new chapters in 2 series"', 'manga', 'orange'],
    ['newEpisodes', 'New episodes', 'Anime and TV in your library', 'anime', 'pink'],
    ['airing', 'Airing reminders', 'For titles you asked to be reminded of', 'calendar', 'purple'],
    ['downloads', 'Downloads', 'Finished or failed, while Yorin is in the background', 'downloads', 'green'],
  ] as const;
</script>

<Group
  header="Notify me about"
  footer="Checks run while Yorin or its tray icon is open; there is no background service."
>
  {#each rows as [key, title, subtitle, icon, color] (key)}
    <ListRow {title} {subtitle} {icon} {color}>
      {#snippet trailing()}<Toggle
          label={title}
          checked={n[key]}
          onchange={(v) => downloads.setPrefs((x) => (x.notifications[key] = v))}
        />{/snippet}
    </ListRow>
  {/each}
  <ListRow title="Check for new chapters and episodes" icon="refresh" color="teal">
    {#snippet trailing()}
      <Segmented
        label="Check interval"
        size="sm"
        value={String(n.checkHours)}
        onchange={(v) => downloads.setPrefs((x) => (x.notifications.checkHours = Number(v)))}
        options={[
          { value: '0', label: 'Off' },
          { value: '3', label: '3 h' },
          { value: '6', label: '6 h' },
          { value: '12', label: '12 h' },
          { value: '24', label: 'Daily' },
        ]}
      />
    {/snippet}
  </ListRow>
  <ListRow title="Send a test notification" icon="sparkles" color="blue">
    {#snippet trailing()}
      <Button size="sm" variant="secondary" onclick={() => isTauri && void commands.notificationsTest()}>
        Send
      </Button>
    {/snippet}
  </ListRow>
</Group>

<Group
  header="Menu bar"
  footer="Continue, Downloads, Check for updates and Quit, from the menu bar or the tray."
>
  <ListRow title="Show the Yorin icon" icon="moon" color="indigo">
    {#snippet trailing()}<Toggle
        label="Tray icon"
        checked={downloads.prefs.tray}
        onchange={(v) => downloads.setPrefs((x) => (x.tray = v))}
      />{/snippet}
  </ListRow>
</Group>
