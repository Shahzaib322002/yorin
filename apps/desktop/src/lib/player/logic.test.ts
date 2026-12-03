import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { describe, expect, it } from 'vitest';
import {
  autoSkipAt,
  classify,
  isEnding,
  isWatched,
  nextEpisode,
  pillSegment,
  ProgressThrottle,
  resumePosition,
  sanitize,
  shouldPersist,
  skipLabel,
  type Segment,
  type SkipType,
} from './logic';

/* eslint-disable @typescript-eslint/no-explicit-any */
const cases = JSON.parse(
  readFileSync(resolve(process.cwd(), '../../contracts/fixtures/logic-cases.json'), 'utf8'),
) as Record<string, any[]>;

const segments: Segment[] = cases.skipSegments!.map((s) => ({
  type: s.type as SkipType,
  startMs: s.startMs,
  endMs: s.endMs,
}));
const call = (c: any, fn: typeof autoSkipAt) =>
  fn(c.posMs, segments, { op: c.op, ed: c.ed, recap: c.recap }, new Set(c.fired), c.resumePending)?.startMs ??
  null;

describe('logic-cases.json (shared with iOS, Android and the core)', () => {
  it('classifies skip types', () => {
    for (const [raw, want] of cases.skipClassify!) expect(classify(raw), raw).toBe(want);
  });
  it('labels skip types', () => {
    for (const c of cases.skipLabels!) {
      expect(skipLabel(c.type)).toBe(c.label);
      expect(isEnding(c.type)).toBe(c.isEnding);
    }
  });
  it('auto-skips', () => {
    for (const c of cases.autoSkip!) expect(call(c, autoSkipAt), JSON.stringify(c)).toBe(c.expectStart);
  });
  it('shows the pill', () => {
    for (const c of cases.pill!) expect(call(c, pillSegment), JSON.stringify(c)).toBe(c.expectStart);
  });
  it('applies the watched rule', () => {
    for (const c of cases.watched!)
      expect(isWatched(c.posMs, c.durMs, c.edStartMs, c.threshold ?? undefined), JSON.stringify(c)).toBe(
        c.expect,
      );
  });
  it('guards persisted positions', () => {
    for (const c of cases.persist!)
      expect(shouldPersist(c.posMs, c.lastGoodMs, c.elapsedMs, c.durMs, c.userSeek), JSON.stringify(c)).toBe(
        c.expect,
      );
  });
  it('picks the resume position', () => {
    for (const c of cases.resume!) expect(resumePosition(c.savedMs, c.durMs, c.edStartMs)).toBe(c.expect);
  });
  it('finds the next episode', () => {
    for (const group of cases.nextEpisode!)
      for (const c of group.cases)
        expect(nextEpisode(c.current, group.episodes, c.skipFiller)?.id ?? null, JSON.stringify(c)).toBe(
          c.expect,
        );
  });
});

describe('extras', () => {
  it('maps the core names', () => {
    expect(classify('mixed-outro')).toBe('mixed-ed');
    expect(classify('mixed-intro')).toBe('mixed-op');
  });
  it('sanitizes segments', () => {
    expect(
      sanitize(
        [
          { type: 'ed', startMs: 900, endMs: 2000 },
          { type: 'op', startMs: -5, endMs: 100 },
          { type: 'recap', startMs: 1500, endMs: 1600 },
        ],
        1000,
      ),
    ).toEqual([
      { type: 'op', startMs: 0, endMs: 100 },
      { type: 'ed', startMs: 900, endMs: 1000 },
    ]);
  });
  it('throttles writes to 10 s', () => {
    const t = new ProgressThrottle();
    expect(t.due(10_000)).toBe(true);
    expect(t.due(15_000)).toBe(false);
    expect(t.due(20_000)).toBe(true);
  });
});
