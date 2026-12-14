import { describe, expect, it } from 'vitest';
import { fromRoman, numberWords, splitHeading } from '../src/opening';

describe('chapter headings', () => {
  it('splits Chapter N forms', () => {
    expect(splitHeading('Chapter 2: The Stair')).toMatchObject({ kicker: 'Chapter two', title: 'The Stair', numeral: false });
    expect(splitHeading('Ch. 12 - Low Tide')).toMatchObject({ kicker: 'Chapter twelve', title: 'Low Tide' });
    expect(splitHeading('Chapter Twenty-One. Salt')).toMatchObject({ kicker: 'Chapter twenty-one', title: 'Salt' });
    expect(splitHeading('Chapter IX')).toMatchObject({ numeral: true, title: '9', kicker: 'Chapter' });
  });
  it('gives the prefix length so the reader can hide it', () => {
    const t = 'Chapter 2: The Stair';
    expect(t.slice(splitHeading(t)!.prefix)).toBe('The Stair');
    const u = 'Chapter Two - Dusk';
    expect(u.slice(splitHeading(u)!.prefix)).toBe('Dusk');
  });
  it('splits bare numbers and Roman numerals only with punctuation', () => {
    expect(splitHeading('4. A Letter')).toMatchObject({ kicker: 'Chapter four', title: 'A Letter' });
    expect(splitHeading('IX. Dusk')).toMatchObject({ kicker: 'Chapter nine', title: 'Dusk' });
    expect(splitHeading('7')).toMatchObject({ numeral: true, title: '7' });
    expect(splitHeading('I Am Legend')).toBeNull();
    expect(splitHeading('1984')).toBeNull();
  });
  it('leaves ordinary headings alone', () => {
    expect(splitHeading('Prologue')).toBeNull();
    expect(splitHeading('The Stair')).toBeNull();
    expect(splitHeading('Chapters of the Sea')).toBeNull();
  });
  it('writes numbers in words up to 100', () => {
    expect([numberWords(1), numberWords(20), numberWords(42), numberWords(100), numberWords(101)]).toEqual(['one', 'twenty', 'forty-two', 'one hundred', '101']);
    expect(splitHeading('Chapter 101: Late')?.kicker).toBe('Chapter 101');
    expect(fromRoman('XIV')).toBe(14);
    expect(fromRoman('IIII')).toBeNull();
  });
});

import { smarten } from '../src/sanitize';
describe('smart typography', () => {
  it('curls quotes, dashes and ellipses', () => {
    expect(smarten('"Hi," she said -- it\'s late...')).toBe('“Hi,” she said — it’s late…');
    expect(smarten("'tis", '')).toBe('‘tis');
  });
});

import { tapAction } from '../src/reader';
import { DEFAULT_TAP_GRID, parseTapGrid } from '../src/settings';
describe('tap actions', () => {
  it('maps the presets', () => {
    expect(tapAction(0.1, 0.5, 'edges', DEFAULT_TAP_GRID, false)).toBe('prev');
    expect(tapAction(0.5, 0.5, 'edges', DEFAULT_TAP_GRID, false)).toBe('menu');
    expect(tapAction(0.9, 0.5, 'edges', DEFAULT_TAP_GRID, true)).toBe('prev');
    expect(tapAction(0.5, 0.8, 'bottom', DEFAULT_TAP_GRID, false)).toBe('next');
    expect(tapAction(0.1, 0.2, 'bottom', DEFAULT_TAP_GRID, false)).toBe('prev');
    expect(tapAction(0.5, 0.2, 'bottom', DEFAULT_TAP_GRID, false)).toBe('menu');
    expect(tapAction(0.5, 0.5, 'off', DEFAULT_TAP_GRID, false)).toBe('menu');
  });
  it('reads the nine grid cells', () => {
    const g = 'next,none,prev,bookmark,menu,bookmark,next,none,prev';
    expect(tapAction(0.1, 0.1, 'grid', g, false)).toBe('next');
    expect(tapAction(0.1, 0.5, 'grid', g, false)).toBe('bookmark');
    expect(tapAction(0.99, 0.99, 'grid', g, false)).toBe('prev');
    expect(parseTapGrid('a,b')).toBe(DEFAULT_TAP_GRID);
  });
});
