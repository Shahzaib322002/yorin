import { describe, expect, it } from 'vitest';
import { initials, usableSrc } from '$lib/ds/components/poster';
import { clampProgress, dateMs, dateValue, orList, progressMain, statusIcon, stepProgress } from './display';
import type { TrackLink } from './types';

const link = (progress: number, total: number) => ({ entry: { progress, total } }) as unknown as TrackLink;

describe('poster placeholder', () => {
  it('takes initials from the meaningful words', () => {
    expect(initials('Sousou no Frieren')).toBe('SF');
    expect(initials('The Bear')).toBe('B');
    expect(initials('86')).toBe('86');
    expect(initials('葬送のフリーレン')).toBe('葬');
    expect(initials('  ')).toBe('');
    expect(initials('Re:Zero (Season 2)')).toBe('RZ');
  });
  it('treats empty and "null" URLs as missing', () => {
    expect(usableSrc('')).toBe(false);
    expect(usableSrc('null')).toBe(false);
    expect(usableSrc(undefined)).toBe(false);
    expect(usableSrc('yorin://localhost/img?u=x')).toBe(true);
  });
});

describe('tracking sheet', () => {
  it('steps progress inside the total, and TV codes inside the season', () => {
    expect(stepProgress('anime', link(3, 3), 1)).toBe(3);
    expect(stepProgress('anime', link(0, 3), -1)).toBe(0);
    expect(stepProgress('manga', link(5, 0), 1)).toBe(6);
    expect(stepProgress('tv', link(0, 0), 1)).toBe(1001);
    expect(stepProgress('tv', link(2001, 0), -1)).toBe(2001);
    expect(progressMain('tv', 2005)).toBe('S2 · E5');
    expect(clampProgress(link(0, 12), 99)).toBe(12);
    expect(clampProgress(link(0, 12), Number('x'))).toBe(0);
  });
  it('round-trips dates through the date input', () => {
    const ms = dateMs('2026-11-21');
    expect(dateValue(ms)).toBe('2026-11-21');
    expect(dateMs('')).toBe(0);
    expect(dateValue(0)).toBe('');
  });
  it('names statuses and lists', () => {
    expect(statusIcon('Rewatching')).toBe('retry');
    expect(statusIcon('Plan to read')).toBe('bookmark');
    expect(statusIcon('On hold')).toBe('pause-circle');
    expect(orList(['AniList', 'MyAnimeList', 'Kitsu'])).toBe('AniList, MyAnimeList or Kitsu');
  });
});
