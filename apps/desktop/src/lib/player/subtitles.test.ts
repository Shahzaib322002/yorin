import { describe, expect, it } from 'vitest';
import { defaults, sanitize } from '$lib/settings/schema';
import {
  activeCues,
  cueAtTop,
  cueRuns,
  edgeShadow,
  lineStyle,
  sanitizeSubtitleStyle,
  subtitleDefaults,
  subtitleScale,
} from './subtitles';

describe('subtitle style', () => {
  it('defaults like iOS and migrates settings saved before it existed', () => {
    expect(subtitleDefaults).toMatchObject({
      size: 20,
      weight: 'semibold',
      color: 'white',
      background: 0,
      edge: 'outline',
      position: 0.04,
      overrideAss: false,
    });
    // Settings from before: player flags only.
    const s = sanitize({ player: { autoplay: false, incognito: true } });
    expect(s.player.autoplay).toBe(false);
    expect(s.player.subtitles).toEqual(subtitleDefaults);
    expect(sanitize({}).player).toEqual(defaults.player);
  });

  it('keeps valid fields one by one and clamps ranges', () => {
    const s = sanitizeSubtitleStyle({
      size: 99,
      weight: 'heavy',
      color: 'magenta',
      background: 0.5,
      edge: 'shadow',
      position: -1,
      overrideAss: 'yes',
    });
    expect(s).toEqual({
      ...subtitleDefaults,
      size: 40,
      weight: 'heavy',
      background: 0.5,
      edge: 'shadow',
      position: 0,
    });
    expect(sanitizeSubtitleStyle({ size: Number.NaN }).size).toBe(20);
  });

  it('scales like the iOS canvas and draws each edge', () => {
    expect(subtitleScale(800)).toBe(1);
    expect(subtitleScale(200)).toBe(0.6);
    expect(subtitleScale(4000)).toBe(1.6);
    expect(edgeShadow('none')).toBe('none');
    expect(edgeShadow('outline').split(',').length).toBe(8);
    const css = lineStyle({ ...subtitleDefaults, size: 30, background: 0.65, color: 'yellow' }, 1600);
    expect(css).toContain('font-size: 48px');
    expect(css).toContain('color: #ffeb4d');
    expect(css).toContain('rgb(0 0 0 / 0.65)');
  });
});

describe('cue text', () => {
  it('keeps <i> and <b>, drops other tags and ASS overrides, decodes entities', () => {
    expect(cueRuns('<i>Even if</i> it <b>takes</b>')).toEqual([
      { text: 'Even if', italic: true, bold: false },
      { text: ' it ', italic: false, bold: false },
      { text: 'takes', italic: false, bold: true },
    ]);
    expect(cueRuns('<v Frieren>Tom &amp; <c.yellow>Jerry</c>')).toEqual([
      { text: 'Tom & Jerry', italic: false, bold: false },
    ]);
    expect(cueRuns('{\\an8}Sign\\Ntext')[0]!.text).toBe('Sign\ntext');
    // Never markup: a script tag is text that goes nowhere.
    expect(cueRuns('<script>x</script>')).toEqual([{ text: 'x', italic: false, bold: false }]);
  });

  it('places cues at the top from WebVTT line or {\\an8}', () => {
    expect(cueAtTop('auto', true)).toBe(false);
    expect(cueAtTop(0, true)).toBe(true);
    expect(cueAtTop(-1, true)).toBe(false);
    expect(cueAtTop(10, false)).toBe(true);
    expect(cueAtTop(90, false)).toBe(false);
    expect(cueAtTop('auto', true, '{\\an8}Top')).toBe(true);
  });

  it('finds the cues at a time (the delay is applied by asking for t − delay)', () => {
    const cues = [
      { startTime: 2, endTime: 6, text: 'One' },
      { startTime: 5, endTime: 8, text: 'Two', line: 0, snapToLines: true },
    ];
    expect(activeCues(cues, 1)).toEqual([]);
    expect(activeCues(cues, 5.5).map((c) => [c.runs[0]!.text, c.top])).toEqual([
      ['One', false],
      ['Two', true],
    ]);
    expect(activeCues(cues, 8)).toEqual([]);
    // +1.5 s delay: at 3.0 the overlay asks for 1.5 → nothing yet.
    expect(activeCues(cues, 3 - 1.5)).toEqual([]);
  });
});
