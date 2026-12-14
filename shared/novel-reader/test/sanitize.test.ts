import { describe, expect, it } from 'vitest';
import { isBoilerplate, sanitize } from '../src/sanitize';
import { readFixture } from './helpers';

interface Case {
  file: string;
  baseUrl?: string;
  blocks: unknown[];
}
const expected = JSON.parse(readFixture('blocks/expected.json')) as { cases: Case[] };

describe('sanitize fixtures', () => {
  it('has at least ten cases', () => expect(expected.cases.length).toBeGreaterThanOrEqual(10));
  for (const c of expected.cases) {
    it(c.file, () => {
      const out = sanitize(readFixture(`blocks/${c.file}`), { baseUrl: c.baseUrl });
      expect(out).toEqual(c.blocks);
    });
  }
});

describe('sanitize rules', () => {
  it('indexes blocks densely after dropping', () => {
    const out = sanitize('<p></p><p>a</p><p>Next Chapter</p><p>b</p>');
    expect(out.map((b) => [b.index, b.text])).toEqual([[0, 'a'], [1, 'b']]);
  });
  it('is deterministic', () => {
    const html = readFixture('blocks/div-soup-br.html');
    expect(sanitize(html)).toEqual(sanitize(html));
  });
  it('never keeps event handlers, styles or ids', () => {
    for (const c of expected.cases) {
      for (const b of sanitize(readFixture(`blocks/${c.file}`), { baseUrl: c.baseUrl })) {
        expect(b.html).not.toMatch(/\son\w+=|style=|<script|<style|<iframe|<form|<svg|id=/i);
      }
    }
  });
  it('text equals the textContent of the block html, br as newline', () => {
    for (const c of expected.cases) {
      for (const b of sanitize(readFixture(`blocks/${c.file}`), { baseUrl: c.baseUrl })) {
        if (b.tag === 'img' || b.tag === 'hr') continue;
        const el = document.createElement('div');
        el.innerHTML = b.html.replace(/<br>/g, '\n');
        expect(el.textContent).toBe(b.text);
      }
    }
  });
  it('boilerplate only matches whole lines', () => {
    expect(isBoilerplate('Previous Chapter | Next Chapter')).toBe(true);
    expect(isBoilerplate('He read the Next Chapter aloud.')).toBe(false);
  });
});
