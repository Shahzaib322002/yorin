<script lang="ts">
  import SubtitleCanvas from './SubtitleCanvas.svelte';
  import type { PlayerModel } from './model.svelte';
  import type { Cue, SubtitleStyle } from './subtitles';

  /**
   * Our subtitle renderer over the video (iOS `SubtitleOverlay`): the engine's active cues ten times a second, in the
   * chosen style, lifted over the controls while they show. Only engines that leave subtitles to us (hls.js) have
   * cues; mpv draws its own with the same style.
   */
  let { model, style, lifted }: { model: PlayerModel; style: SubtitleStyle; lifted: boolean } = $props();

  let cues = $state<Cue[]>([]);

  $effect(() => {
    const engine = model.engine;
    if (!engine?.cues) {
      cues = [];
      return;
    }
    const read = () => {
      const next = engine.cues!();
      // Same text as before: keep the array, nothing re-renders.
      if (JSON.stringify(next) !== JSON.stringify(cues)) cues = next;
    };
    read();
    const timer = setInterval(read, 100);
    return () => clearInterval(timer);
  });
</script>

{#if cues.length}
  <div class="overlay">
    <SubtitleCanvas {cues} {style} minBottom={lifted ? 120 : 20} topInset={lifted ? 76 : 24} />
  </div>
{/if}

<style>
  .overlay {
    position: absolute;
    inset: 0;
    pointer-events: none;
  }
</style>
