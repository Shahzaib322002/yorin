import { describe, expect, it } from 'vitest';
import { charIndexOf, fromCharIndex, fromProgression, makeLocator, progressionOf, totalChars } from '../src/locator';
import { readFixture } from './helpers';

const c = JSON.parse(readFixture('locator/cases.json'));

describe('locator fixtures', () => {
  it('total', () => expect(totalChars(c.lengths)).toBe(c.total));
  for (const t of c.charIndex)
    it(`charIndex ${t.block}:${t.offset}`, () => expect(charIndexOf(c.lengths, t.block, t.offset)).toBe(t.index));
  for (const t of c.fromCharIndex)
    it(`fromCharIndex ${t.index}`, () =>
      expect(fromCharIndex(c.lengths, t.index)).toEqual({ block: t.block, offset: t.offset }));
  for (const t of c.progression)
    it(`progression ${t.block}:${t.offset}`, () =>
      expect(progressionOf(c.lengths, t.block, t.offset)).toBeCloseTo(t.progression, 6));
  for (const t of c.fromProgression)
    it(`fromProgression ${t.progression}`, () =>
      expect(fromProgression(c.lengths, t.progression)).toEqual({ block: t.block, offset: t.offset }));
  it('empty chapter', () => {
    expect(fromCharIndex(c.empty.lengths, c.empty.fromCharIndex.index)).toEqual({ block: 0, offset: 0 });
    expect(progressionOf(c.empty.lengths, 0, 0)).toBe(c.empty.progression);
  });
  for (const lengths of c.roundTrips as number[][])
    it(`round trip ${JSON.stringify(lengths)}`, () => {
      const total = totalChars(lengths);
      for (let i = 0; i <= total; i++) {
        const at = fromCharIndex(lengths, i);
        expect(charIndexOf(lengths, at.block, at.offset)).toBe(i);
        const loc = makeLocator(1, lengths, at.block, at.offset);
        expect(loc).toMatchObject({ chapter: 1, block: at.block, offset: at.offset });
        expect(loc.progression).toBeCloseTo(total ? i / total : 0, 6);
      }
    });
});
