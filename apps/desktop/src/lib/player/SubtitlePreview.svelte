<script lang="ts">
  import SubtitleCanvas from './SubtitleCanvas.svelte';
  import { cueRuns, type SubtitleStyle } from './subtitles';

  /** A frame of "video" with sample lines in the current style (iOS `SubtitleStylePreview`); follows every change. */
  let { style }: { style: SubtitleStyle } = $props();

  const sample = [
    { runs: cueRuns("I'll keep walking until I reach the end."), top: false },
    { runs: cueRuns('<i>Even if it takes a thousand years.</i>'), top: false },
  ];
</script>

<div class="preview" role="img" aria-label="Subtitle preview">
  <!-- A sky, a sun and dark ground, so contrast against light and dark parts shows. -->
  <span class="sun"></span>
  <span class="ground"></span>
  <SubtitleCanvas cues={sample} {style} />
</div>

<style>
  .preview {
    position: relative;
    aspect-ratio: 16 / 9;
    width: 100%;
    overflow: hidden;
    border-radius: 14px;
    background: linear-gradient(to bottom, rgb(82 115 158), rgb(219 153 107));
    isolation: isolate;
  }
  .sun {
    position: absolute;
    left: 50%;
    top: 50%;
    width: 18%;
    aspect-ratio: 1;
    border-radius: 50%;
    background: rgb(255 224 158);
    transform: translate(calc(-50% + 122%), calc(-50% - 55%));
  }
  .ground {
    position: absolute;
    left: 0;
    right: 0;
    bottom: 0;
    height: 38%;
    background: rgb(41 56 51);
  }
</style>
