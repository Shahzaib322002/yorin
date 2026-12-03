/**
 * Subtitle style, as iOS `SubtitleStyle` (PlayerSettingsTypes.swift): size, weight, colour, background box, edge and
 * position, plus "override styled (ASS) subtitles". One style drives our overlay renderer (hls.js: WebVTT and
 * converted SRT), the live preview, and mpv's own `sub-*` options (`yorin-player` `subtitle_options`).
 */

export type SubtitleWeight = 'regular' | 'medium' | 'semibold' | 'bold' | 'heavy';
export type SubtitleColor = 'white' | 'yellow' | 'cyan' | 'green' | 'pink' | 'gray';
export type SubtitleEdge = 'none' | 'soft' | 'outline' | 'shadow';

export type SubtitleStyle = {
  /** Text size in points at an 800 px wide video (iOS: points at a phone's landscape width), 12…40. */
  size: number;
  weight: SubtitleWeight;
  color: SubtitleColor;
  /** The box behind the lines: 0 (none) … 1 (solid black). */
  background: number;
  edge: SubtitleEdge;
  /** Distance of the bottom lines from the bottom edge, as a fraction of the height (0 … 0.4). */
  position: number;
  /** Styled (ASS/SSA) subtitles take this style too. Off keeps fansubs' own look. mpv only. */
  overrideAss: boolean;
};

export const subtitleDefaults: SubtitleStyle = {
  size: 20,
  weight: 'semibold',
  color: 'white',
  background: 0,
  edge: 'outline',
  position: 0.04,
  overrideAss: false,
};

export const SIZE_RANGE = [12, 40] as const;
export const POSITION_MAX = 0.4;

export const subtitleWeights: { value: SubtitleWeight; label: string; css: number }[] = [
  { value: 'regular', label: 'Regular', css: 400 },
  { value: 'medium', label: 'Medium', css: 500 },
  { value: 'semibold', label: 'Semibold', css: 600 },
  { value: 'bold', label: 'Bold', css: 700 },
  { value: 'heavy', label: 'Heavy', css: 800 },
];

/** The iOS swatches (`SubtitleColor.color`). */
export const subtitleColors: { value: SubtitleColor; label: string; hex: string }[] = [
  { value: 'white', label: 'White', hex: '#ffffff' },
  { value: 'yellow', label: 'Yellow', hex: '#ffeb4d' },
  { value: 'cyan', label: 'Cyan', hex: '#73ebff' },
  { value: 'green', label: 'Green', hex: '#8cff8c' },
  { value: 'pink', label: 'Pink', hex: '#ff99d9' },
  { value: 'gray', label: 'Gray', hex: '#cccccc' },
];

export const subtitleEdges: { value: SubtitleEdge; label: string }[] = [
  { value: 'none', label: 'None' },
  { value: 'soft', label: 'Soft' },
  { value: 'outline', label: 'Outline' },
  { value: 'shadow', label: 'Shadow' },
];

const clamp = (v: number, lo: number, hi: number) => Math.min(hi, Math.max(lo, v));
const num = (v: unknown): v is number => typeof v === 'number' && Number.isFinite(v);

/** Field by field: a stored value that validates is kept, the rest are defaults (new fields migrate in). */
export function sanitizeSubtitleStyle(raw: unknown): SubtitleStyle {
  const out = { ...subtitleDefaults };
  if (typeof raw !== 'object' || raw === null) return out;
  const r = raw as Record<string, unknown>;
  if (num(r.size)) out.size = Math.round(clamp(r.size, SIZE_RANGE[0], SIZE_RANGE[1]));
  if (subtitleWeights.some((w) => w.value === r.weight)) out.weight = r.weight as SubtitleWeight;
  if (subtitleColors.some((c) => c.value === r.color)) out.color = r.color as SubtitleColor;
  if (num(r.background)) out.background = clamp(r.background, 0, 1);
  if (subtitleEdges.some((e) => e.value === r.edge)) out.edge = r.edge as SubtitleEdge;
  if (num(r.position)) out.position = clamp(r.position, 0, POSITION_MAX);
  if (typeof r.overrideAss === 'boolean') out.overrideAss = r.overrideAss;
  return out;
}

/** The iOS canvas scale: the size is points at 800 px wide, 0.6× … 1.6×. */
export function subtitleScale(width: number): number {
  return clamp(width / 800, 0.6, 1.6);
}

export const colorHex = (c: SubtitleColor) => subtitleColors.find((x) => x.value === c)?.hex ?? '#ffffff';

/** The `text-shadow` for an edge at `px` per point (iOS `SubtitleEdgeStyle`). */
export function edgeShadow(edge: SubtitleEdge, px = 1): string {
  const d = (n: number) => `${Math.round(n * px * 100) / 100}px`;
  switch (edge) {
    case 'none':
      return 'none';
    case 'soft':
      return `0 0 ${d(5)} rgb(0 0 0 / 0.85)`;
    case 'outline':
      return [
        [1, 1],
        [-1, -1],
        [1, -1],
        [-1, 1],
        [0, 1.2],
        [0, -1.2],
        [1.2, 0],
        [-1.2, 0],
      ]
        .map(([x, y]) => `${d(x!)} ${d(y!)} 0 #000`)
        .join(', ');
    case 'shadow':
      return `${d(2)} ${d(2)} ${d(6)} rgb(0 0 0 / 0.9)`;
  }
}

/** Inline styles for the lines block at a video `width` (the overlay and the preview draw alike). */
export function lineStyle(style: SubtitleStyle, width: number): string {
  const scale = subtitleScale(width);
  const box = style.background > 0;
  return [
    `font-size: ${Math.round(style.size * scale * 10) / 10}px`,
    `font-weight: ${subtitleWeights.find((w) => w.value === style.weight)?.css ?? 600}`,
    `color: ${colorHex(style.color)}`,
    `text-shadow: ${edgeShadow(style.edge, scale)}`,
    `background: ${box ? `rgb(0 0 0 / ${Math.round(style.background * 100) / 100})` : 'transparent'}`,
    `padding: ${box ? '3px 8px' : '0'}`,
  ].join('; ');
}

/** One run of cue text with its `<i>`/`<b>`. */
export type CueRun = { text: string; italic: boolean; bold: boolean };
/** A cue on screen: its lines' runs, and whether it sits at the top. */
export type Cue = { runs: CueRun[]; top: boolean };

/**
 * WebVTT/SRT cue markup as runs (iOS `SubtitleText.attributed`): `<i>` and `<b>` are kept, every other tag
 * (`<c.x>`, `<v Name>`, `<u>`, `<font>`, ASS `{\an8}` overrides) is dropped, entities are decoded. Never HTML.
 */
export function cueRuns(markup: string): CueRun[] {
  const runs: CueRun[] = [];
  let italic = false;
  let bold = false;
  const text = markup.replace(/\{\\[^}]*\}/g, '').replace(/\\N/g, '\n');
  const re = /<\s*(\/?)\s*([a-zA-Z]+)[^>]*>/g;
  let at = 0;
  const push = (s: string) => {
    if (!s) return;
    const t = decode(s);
    const last = runs[runs.length - 1];
    if (last && last.italic === italic && last.bold === bold) last.text += t;
    else runs.push({ text: t, italic, bold });
  };
  for (let m = re.exec(text); m; m = re.exec(text)) {
    push(text.slice(at, m.index));
    at = m.index + m[0].length;
    const name = m[2]!.toLowerCase();
    if (name === 'i') italic = !m[1];
    else if (name === 'b') bold = !m[1];
  }
  push(text.slice(at));
  return runs;
}

function decode(s: string): string {
  return s
    .replace(/&lt;/g, '<')
    .replace(/&gt;/g, '>')
    .replace(/&nbsp;/g, ' ')
    .replace(/&quot;/g, '"')
    .replace(/&#39;/g, "'")
    .replace(/&amp;/g, '&');
}

/** A cue sits at the top when WebVTT places it in the upper half (`line:0`, `line:10%`) or ASS says `{\an8}`. */
export function cueAtTop(line: number | 'auto' | null | undefined, snapToLines: boolean, text = ''): boolean {
  if (/\{\\an[789]\}/.test(text)) return true;
  if (typeof line !== 'number') return false;
  return snapToLines ? line >= 0 : line < 50;
}

/** The cues of `track` showing at `seconds` (the overlay applies the subtitle delay by asking for `t − delay`). */
export function activeCues(
  cues: ArrayLike<{
    startTime: number;
    endTime: number;
    text?: string;
    line?: unknown;
    snapToLines?: boolean;
  }>,
  seconds: number,
): Cue[] {
  const out: Cue[] = [];
  for (let i = 0; i < cues.length; i++) {
    const c = cues[i]!;
    if (seconds < c.startTime || seconds >= c.endTime) continue;
    const text = c.text ?? '';
    const line = typeof c.line === 'number' ? c.line : 'auto';
    out.push({ runs: cueRuns(text), top: cueAtTop(line, c.snapToLines ?? true, text) });
  }
  return out;
}
