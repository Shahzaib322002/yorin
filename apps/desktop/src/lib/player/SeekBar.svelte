<script lang="ts">
  import { formatTime, type PlayerModel } from './model.svelte';

  /**
   * The iOS seek bar on desktop: elapsed · track · remaining. The fill follows `livePosition` every frame;
   * hovering shows a time bubble (the thumbnail preview arrives with the M2 player); dragging scrubs and seeks on
   * release; the wheel steps 5 s.
   */
  let {
    model,
    live = true,
    marks = [],
  }: {
    model: PlayerModel;
    live?: boolean;
    marks?: { start: number; end: number; label: string }[];
  } = $props();

  let track = $state<HTMLDivElement>();
  let now = $state(0);
  let hover = $state<number | null>(null);
  let drag = $state<number | null>(null);

  // Animate only while time moves and the bar is on screen; otherwise it costs nothing.
  $effect(() => {
    if (!live || model.paused || model.buffering || model.phase !== 'ready') return;
    let raf = 0;
    const loop = (t: number) => {
      now = t;
      raf = requestAnimationFrame(loop);
    };
    raf = requestAnimationFrame(loop);
    return () => cancelAnimationFrame(raf);
  });

  const position = $derived(drag ?? model.livePosition(now));
  const fraction = $derived(model.duration > 0 ? Math.min(1, position / model.duration) : 0);
  const bufferedFraction = $derived(model.duration > 0 ? Math.min(1, model.buffered / model.duration) : 0);

  function at(e: PointerEvent | WheelEvent): number {
    const r = track!.getBoundingClientRect();
    return Math.max(0, Math.min(1, (e.clientX - r.left) / r.width)) * model.duration;
  }

  function down(e: PointerEvent) {
    if (!model.duration) return;
    track!.setPointerCapture(e.pointerId);
    drag = at(e);
  }

  function move(e: PointerEvent) {
    hover = model.duration ? at(e) : null;
    if (drag != null) drag = at(e);
  }

  function up() {
    if (drag == null) return;
    void model.seek(drag);
    drag = null;
  }

  function wheel(e: WheelEvent) {
    e.preventDefault();
    void model.seek(Math.sign(e.deltaY || e.deltaX) * -5, true);
  }
</script>

<div class="seek">
  <span class="time">{formatTime(position)}</span>
  <div
    class="track"
    class:active={drag != null}
    bind:this={track}
    role="slider"
    tabindex="-1"
    aria-label="Seek"
    aria-valuemin={0}
    aria-valuemax={Math.round(model.duration)}
    aria-valuenow={Math.round(position)}
    aria-valuetext={formatTime(position)}
    onpointerdown={down}
    onpointermove={move}
    onpointerup={up}
    onpointerleave={() => (hover = null)}
    onwheel={wheel}
  >
    <div class="rail">
      <div class="buffered" style:transform="scaleX({bufferedFraction})"></div>
      <div class="fill" style:transform="scaleX({fraction})"></div>
    </div>
    {#if model.duration > 0}
      {#each marks as m (m.start)}
        <div
          class="mark"
          title={m.label}
          style:left="{(m.start / model.duration) * 100}%"
          style:width="{(Math.max(0, Math.min(m.end, model.duration) - m.start) / model.duration) * 100}%"
        ></div>
      {/each}
    {/if}
    <div class="knob" style:left="{fraction * 100}%"></div>
    {#if hover != null && drag == null}
      <div class="bubble" style:left="{(hover / model.duration) * 100}%">{formatTime(hover)}</div>
    {/if}
  </div>
  <span class="time end">
    {model.duration > 0 ? '−' + formatTime(model.duration - position) : '--:--'}
  </span>
</div>

<style>
  .seek {
    display: flex;
    align-items: center;
    gap: 14px;
  }
  .time {
    min-width: 52px;
    font: 600 12px/1 var(--font-sans);
    font-variant-numeric: tabular-nums;
    color: #fff;
  }
  .end {
    text-align: right;
  }
  .track {
    position: relative;
    flex: 1;
    height: 22px;
    display: flex;
    align-items: center;
    cursor: pointer;
    touch-action: none;
  }
  .rail {
    position: relative;
    width: 100%;
    height: 4px;
    border-radius: 2px;
    background: rgb(255 255 255 / 0.22);
    overflow: hidden;
    transition: height var(--dur-fast) var(--ease-out);
  }
  .track:hover .rail,
  .track.active .rail {
    height: 6px;
  }
  .buffered,
  .fill {
    position: absolute;
    inset: 0;
    transform-origin: left;
  }
  .buffered {
    background: rgb(255 255 255 / 0.28);
  }
  .fill {
    background: #fff;
  }
  .mark {
    position: absolute;
    top: 50%;
    height: 4px;
    margin-top: -2px;
    border-left: 2px solid rgb(255 255 255 / 0.9);
    background: rgb(255 214 10 / 0.45);
    pointer-events: none;
  }
  .knob {
    position: absolute;
    top: 50%;
    width: 14px;
    height: 14px;
    margin: -7px 0 0 -7px;
    border-radius: 50%;
    background: #fff;
    box-shadow: 0 1px 6px rgb(0 0 0 / 0.45);
    transform: scale(0.6);
    opacity: 0;
    transition:
      transform var(--dur-fast) var(--ease-out),
      opacity var(--dur-fast) var(--ease-out);
  }
  .track:hover .knob,
  .track.active .knob {
    transform: scale(1);
    opacity: 1;
  }
  .bubble {
    position: absolute;
    bottom: 26px;
    transform: translateX(-50%);
    padding: 5px 9px;
    border-radius: 8px;
    background: rgb(18 18 22 / 0.86);
    border: 1px solid rgb(255 255 255 / 0.12);
    font: 600 12px/1 var(--font-sans);
    font-variant-numeric: tabular-nums;
    color: #fff;
    pointer-events: none;
    white-space: nowrap;
  }
</style>
