<script lang="ts">
  import SourcePicker from './SourcePicker.svelte';
  import { downloadFlow } from './download-flow.svelte';

  /** "Download from…": the stream picker in download mode, for whatever `downloadFlow` asks about. */
  let { category = null }: { category?: 'sub' | 'dub' | null } = $props();

  const ask = $derived(downloadFlow.ask);
  // Open while there is a question; closing the sheet drops the question.
  let open = $derived(!!ask);
  $effect(() => {
    if (!open && downloadFlow.ask) downloadFlow.ask = null;
  });
</script>

{#if ask}
  <SourcePicker
    bind:open
    mode="download"
    mediaId={ask.mediaId}
    episodeId={ask.episodeIds[0] ?? null}
    heading={ask.heading}
    {category}
    ondownload={(s, remember) => void downloadFlow.picked(s, remember)}
  />
{/if}
