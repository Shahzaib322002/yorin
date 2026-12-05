import { describe, expect, it } from 'vitest';
import {
  SwipeSteps,
  clampCover,
  isCategoryLayout,
  setShown,
  stepKey,
  toggled,
  validKey,
  viewFor,
  visibleCategories,
  withView,
} from './layout';

const cats = ['all', '1', '2', 'smart:A'].map((key) => ({ key }));

describe('visible categories', () => {
  it('leaves out the hidden ones, keeping the order', () => {
    expect(visibleCategories(cats, ['1']).map((c) => c.key)).toEqual(['all', '2', 'smart:A']);
    expect(visibleCategories(cats, [])).toBe(cats);
  });
  it('keeps the first when every one is hidden, and nothing when there is nothing', () => {
    expect(visibleCategories(cats, ['all', '1', '2', 'smart:A']).map((c) => c.key)).toEqual(['all']);
    expect(visibleCategories([], ['x'])).toEqual([]);
  });
  it('switches one on and off', () => {
    expect(setShown([], '1', false)).toEqual(['1']);
    expect(setShown(['1', '2'], '1', true)).toEqual(['2']);
    expect(setShown(['1'], '1', false)).toEqual(['1']);
  });
});

describe('next and previous', () => {
  const keys = ['all', '1', '2'];
  it('steps and stops at the ends', () => {
    expect(stepKey(keys, 'all', 1)).toBe('1');
    expect(stepKey(keys, '2', 1)).toBe('2');
    expect(stepKey(keys, 'all', -1)).toBe('all');
    expect(stepKey(keys, '2', -1)).toBe('1');
  });
  it('goes to the first from an unknown one, and stays put with none', () => {
    expect(stepKey(keys, 'gone', 1)).toBe('all');
    expect(stepKey([], 'x', 1)).toBe('x');
  });
  it('keeps a valid key, else falls back to the first', () => {
    expect(validKey(keys, '1')).toBe('1');
    expect(validKey(keys, 'gone')).toBe('all');
    expect(validKey([], 'gone')).toBe('gone');
  });
});

describe('trackpad swipe', () => {
  it('fires once per gesture after enough horizontal travel', () => {
    const s = new SwipeSteps(90, 260);
    expect(s.push(40, 0, 0)).toBe(0);
    expect(s.push(60, 2, 16)).toBe(1);
    expect(s.push(200, 0, 32)).toBe(0); // the same gesture
    expect(s.push(-100, 0, 400)).toBe(-1); // a new one after a pause
  });
  it('ignores vertical scrolling', () => {
    const s = new SwipeSteps();
    expect(s.push(30, 200, 0)).toBe(0);
    expect(s.push(50, 300, 10)).toBe(0);
    expect(s.push(80, 0, 20)).toBe(0);
  });
});

describe('per-category sort and filters', () => {
  const base = { sort: 'title', reverse: false };
  it('uses the library view unless remembering per category', () => {
    expect(viewFor(base, false, { '1': { sort: 'added' } }, '1')).toBe(base);
    expect(viewFor(base, true, { '1': { sort: 'added' } }, '1')).toEqual({ sort: 'added', reverse: false });
    expect(viewFor(base, true, {}, '2')).toBe(base);
  });
  it('writes changes where they belong', () => {
    expect(withView(base, false, {}, '1', { sort: 'added' })).toEqual({
      base: { sort: 'added', reverse: false },
      views: {},
    });
    const r = withView(base, true, { '2': { reverse: true } }, '1', { sort: 'added' });
    expect(r.base).toBe(base);
    expect(r.views).toEqual({ '1': { sort: 'added', reverse: false }, '2': { reverse: true } });
  });
});

describe('small helpers', () => {
  it('toggles collapsed sections, validates layouts and clamps covers', () => {
    expect(toggled(['a'], 'b')).toEqual(['a', 'b']);
    expect(toggled(['a', 'b'], 'a')).toEqual(['b']);
    expect(isCategoryLayout('title')).toBe(true);
    expect(isCategoryLayout('grid')).toBe(false);
    expect(clampCover(10)).toBe(104);
    expect(clampCover(500)).toBe(220);
  });
});
